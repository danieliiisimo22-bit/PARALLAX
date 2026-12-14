import MetalKit
import SwiftUI

public final class Engine {
  public let device: MTLDevice
  let queue: MTLCommandQueue
  let source, grade, blend, present: MTLComputePipelineState
  let dots: MTLRenderPipelineState
  let depthState: MTLDepthStencilState
  var pool = [MTLTexture]()
  private let decoder: Decoder
  private var roomData: Data?
  private var roomBuffer: MTLBuffer?
  public init() throws {
    guard let d = MTLCreateSystemDefaultDevice(), let q = d.makeCommandQueue(),
      let url = Bundle.module.url(
        forResource: "Studio", withExtension: "metal", subdirectory: "Shaders")
    else { throw Failure("Metal unavailable") }
    device = d
    decoder = Decoder(d)
    queue = q
    let lib = try d.makeLibrary(source: String(contentsOf: url), options: nil)
    func compute(_ name: String) throws -> MTLComputePipelineState {
      try d.makeComputePipelineState(function: lib.makeFunction(name: name)!)
    }
    source = try compute("source")
    blend = try compute("blendLayers")
    grade = try compute("grade")
    present = try compute("present")
    let desc = MTLRenderPipelineDescriptor()
    desc.vertexFunction = lib.makeFunction(name: "particles")
    desc.fragmentFunction = lib.makeFunction(name: "dots")
    desc.colorAttachments[0].pixelFormat = .rgba16Float
    desc.depthAttachmentPixelFormat = .depth32Float
    dots = try d.makeRenderPipelineState(descriptor: desc)
    let z = MTLDepthStencilDescriptor()
    z.isDepthWriteEnabled = true
    z.depthCompareFunction = .less
    depthState = d.makeDepthStencilState(descriptor: z)!
  }
  public func texture(_ w: Int, _ h: Int, _ format: MTLPixelFormat = .bgra8Unorm) -> MTLTexture {
    let t = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: format, width: w, height: h, mipmapped: false)
    t.usage =
      format == .depth32Float ? [.renderTarget] : [.shaderRead, .shaderWrite, .renderTarget]
    return device.makeTexture(descriptor: t)!
  }
  @discardableResult public func render(
    _ frame: Frame, graph: Graph, into output: MTLTexture, width: Int = 960,
    drawable: CAMetalDrawable? = nil, completed: ((Double) -> Void)? = nil
  ) throws -> MTLCommandBuffer {
    try frame.validate()
    try graph.validate()
    let height = frame.scene < 0 ? width * frame.height / frame.width : width * 9 / 16
    guard height > 0, height <= 2160, let cmd = queue.makeCommandBuffer() else {
      throw Failure("Unsupported dimensions")
    }
    if pool.first?.width != width || pool.first?.height != height {
      pool = (0...3).map { texture(width, height, $0 == 3 ? .depth32Float : .rgba16Float) }
    }
    let raw = pool[0]
    var lens = SIMD4<Float>(0.56, 1, 0.5, 0.5)
    if let k = frame.intrinsics, k.count == 4, k[0] > 0, k[1] > 0 { lens = SIMD4(k) }
    var params = [
      SIMD4<Float>(
        Float(frame.scene), 0, 0, Float(frame.time.truncatingRemainder(dividingBy: 3600))),
      SIMD4(Float(width), Float(height), Float(graph.palette), Float(graph.density)),
      lens, SIMD4<Float>.zero,
    ]
    params += (graph.stops ?? Graph.defaultStops).map { SIMD4<Float>($0, 1) }
    params += [SIMD4<Float>.zero, SIMD4<Float>.zero]
    func compute(
      _ pipeline: MTLComputePipelineState, _ textures: [MTLTexture], _ target: MTLTexture
    ) {
      let e = cmd.makeComputeCommandEncoder()!
      e.setComputePipelineState(pipeline)
      for (i, t) in textures.enumerated() { e.setTexture(t, index: i) }
      params.withUnsafeBytes { e.setBytes($0.baseAddress!, length: $0.count, index: 0) }
      e.dispatchThreads(
        .init(width: target.width, height: target.height, depth: 1),
        threadsPerThreadgroup: .init(width: 16, height: 8, depth: 1))
      e.endEncoding()
    }
    if frame.scene < 0 {
      let (c, d) = try decoder.decode(frame)
      let keep = decoder.last
      cmd.addCompletedHandler { _ in withExtendedLifetime(keep) {} }
      compute(source, [raw, c, d], raw)
    } else {
      compute(source, [raw, pool[1], pool[2]], raw)
    }
    let level = frame.audio?.map(\.rms).max() ?? 0
    var input = raw
    let route = graph.routed
    let order = try route ? graph.order() : Array(graph.nodes.indices)
    var textures = [UUID: MTLTexture]()
    func read(_ feed: Feed) -> MTLTexture { feed.id.flatMap { textures[$0] } ?? raw }
    var slot = 4
    for i in order {
      let n = graph.nodes[i]
      if route { input = read(graph.upstream(i)) }
      guard n.enabled else {
        if route { textures[n.id] = input }
        continue
      }
      let target: MTLTexture
      if route {
        if pool.count == slot { pool.append(texture(width, height, .rgba16Float)) }
        target = pool[slot]
        slot += 1
      } else {
        target = input === pool[1] ? pool[2] : pool[1]
      }
      let dst = n.layer == nil ? target : pool[1]
      params[0] = SIMD4(
        Float(n.effect.index), min(1, Float(n.a) + level * Float(n.audioGain ?? 0)), Float(n.b),
        params[0].w)
      if n.effect == .cloud {
        let camera = n.camera ?? .orbit
        params[3] = SIMD4(
          Float(camera.rawValue), Float(n.elevation ?? 0), Float(n.pivot ?? 0.65),
          Float(n.zoom ?? 1))
        params[0].x = camera == .front && graph.fillRGB != false ? 1 : 0
        let room = camera == .front ? nil : frame.room
        if let room, roomData != room {
          roomBuffer = room.withUnsafeBytes {
            device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared)
          }
          guard roomBuffer != nil else { throw Failure("Room buffer") }
          roomData = room
        }
        let total = (room?.count ?? 0) / 16
        let count = total > 0 ? min(total, graph.density) : graph.density
        params[1].w = Float(count)
        params[7] = SIMD4(
          Float(n.nearScale ?? 1), Float(n.midScale ?? 1), Float(n.farScale ?? 1), Float(total))
        params[8] = SIMD4(
          Float(n.lateral ?? 0), Float(n.heightOffset ?? 0), Float(n.advance ?? 0),
          Float(n.sweep ?? -1))
        let pass = MTLRenderPassDescriptor()
        let color = pass.colorAttachments[0]!
        color.texture = dst
        color.loadAction = .clear
        color.clearColor = MTLClearColorMake(0.008, 0.012, 0.022, 1)
        color.storeAction = .store
        pass.depthAttachment.texture = pool[3]
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        let e = cmd.makeRenderCommandEncoder(descriptor: pass)!
        e.setRenderPipelineState(dots)
        e.setDepthStencilState(depthState)
        e.setVertexTexture(input, index: 0)
        e.setVertexTexture(raw, index: 1)
        params.withUnsafeBytes { e.setVertexBytes($0.baseAddress!, length: $0.count, index: 0) }
        if total > 0 {
          e.setVertexBuffer(roomBuffer, offset: 0, index: 1)
        } else {
          var empty = SIMD4<Float>.zero
          e.setVertexBytes(&empty, length: 16, index: 1)
        }
        e.drawPrimitives(type: .point, vertexStart: 0, vertexCount: count)
        e.endEncoding()
      } else {
        compute(grade, [input, raw, dst], dst)
      }
      if let layer = n.layer {
        params[0].y = Float(n.mix ?? 0.5)
        compute(blend, [dst, read(layer), target], target)
      }
      if route { textures[n.id] = target }
      input = target
    }
    if pool.count > slot { pool.removeLast(pool.count - slot) }
    if route { input = read(graph.sink) }
    compute(present, [input, output], output)
    if let drawable { cmd.present(drawable) }
    if let completed {
      cmd.addCompletedHandler { completed(($0.gpuEndTime - $0.gpuStartTime) * 1000) }
    }
    cmd.commit()
    return cmd
  }
}
