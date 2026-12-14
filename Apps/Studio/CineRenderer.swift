import AVFoundation
import CoreImage
import Metal
import simd

struct CineError: LocalizedError {
  let errorDescription: String?
  init(_ text: String) { errorDescription = text }
}

struct Viewpoint {
  var eye = SIMD3<Float>(-0.18, 1.36, 0)
  var yaw: Float = 0.48
  var pitch: Float = 0.33
  var zoom: Float = 1.38
  var right: SIMD3<Float> { .init(cos(yaw), 0, -sin(yaw)) }
  var forward: SIMD3<Float> { .init(sin(yaw), 0, cos(yaw)) }
  var look: SIMD3<Float> { forward * cos(pitch) - SIMD3(0, sin(pitch), 0) }
}

enum Shot: String, CaseIterable {
  case free = "Libre · WASD"
  case push = "Dolly · acercamiento"
  case truck = "Travelling lateral"
  case crane = "Grúa vertical"
  case orbit = "Arco"
  case pan = "Panorámica 360°"
  var hint: String {
    switch self {
    case .free: return "WASD para caminar · Q/E para bajar y subir. Arrastra para mirar."
    case .push: return "Entra en un detalle o abre el plano en reversa."
    case .truck: return "Separa capas o descubre un objeto tras otro."
    case .crane: return "Sube desde un mueble o baja a la altura de la mesa."
    case .orbit: return "Rodea un detalle o revela el volumen de una esquina. Pivote a 1 m."
    case .pan: return "Presenta la habitación o crea un bucle desde el centro."
    }
  }
  func pose(_ start: Viewpoint, _ time: Float, _ amount: Float) -> Viewpoint {
    var p = start
    let t = (0.5 - 0.5 * cos(Float.pi * time)) * amount
    switch self {
    case .free: break
    case .push: p.eye += start.look * t
    case .truck: p.eye += start.right * t
    case .crane: p.eye.y += t
    case .orbit:
      p.yaw += t
      p.eye += start.forward - p.forward
    case .pan: p.yaw += 2 * Float.pi * time * amount
    }
    return p
  }
}
enum ParticleMode: String, CaseIterable, Codable {
  case off = "Sin efecto"
  case drift = "Ráfaga"
  case spiral = "Remolino"
  case wave = "Onda expansiva"
  case scan = "Fractura de escaneo"
  case floatAway = "Gravedad cero"
  case magnet = "Magnetismo"
  case echo = "Eco de partículas"
  var hint: String {
    switch self {
    case .wave:
      return "La onda se propaga desde el centro. Invierte el flujo para comprimir la nube."
    case .scan: return "Franja por franja, la superficie se estira y se separa."
    case .floatAway: return "Los puntos se desprenden en grupos y flotan en corrientes."
    case .magnet: return "El centro atrae y desvía los puntos en espiral."
    case .echo: return "Dos estelas siguen la simulación de la nube."
    default: return ""
    }
  }
  var code: Float {
    switch self {
    case .off: return 0
    case .drift: return 1
    case .spiral: return 2
    case .wave: return 3
    case .scan: return 4
    case .floatAway: return 5
    case .magnet: return 6
    case .echo: return 7
    }
  }
}
struct Flight: Equatable, Codable {
  var mode: ParticleMode = .off
  var force: Float = 0.85
  var radius: Float = 1.25
  var focus: Float = 1.1
  var reverse = false
  var turbulence: Float = 0.85
  var damping: Float = 1
  var spacing: Float = 0.032
}
struct FlightHistory {
  private(set) var value = Flight()
  private var past = [Flight]()
  private var future = [Flight]()
  var canUndo: Bool { !past.isEmpty }
  var canRedo: Bool { !future.isEmpty }
  mutating func set(_ next: Flight, record: Bool = true) {
    guard value != next else { return }
    if record { past = Array((past + [value]).suffix(40)) }
    future.removeAll()
    value = next
  }
  mutating func undo() {
    if let previous = past.popLast() {
      future.append(value)
      value = previous
    }
  }
  mutating func redo() {
    if let next = future.popLast() {
      past.append(value)
      value = next
    }
  }
}
struct CineFrame {
  var pose = Viewpoint()
  var pure = true
  var size: Float = 0.64
  var flight = Flight()
  var phase: Float = 0
  var anchor = Viewpoint()
  func sample(_ mode: Shot, at time: Float, amount: Float) -> CineFrame {
    var f = self
    f.pose = mode.pose(pose, time, amount)
    f.phase = time
    return f
  }
}

final class CineRenderer {
  let device: MTLDevice, queue: MTLCommandQueue, points: MTLBuffer
  let pipeline: MTLRenderPipelineState, depth: MTLDepthStencilState
  let count: Int
  let overview: Viewpoint
  private let evolution: MTLComputePipelineState
  private var states: MTLBuffer?
  private var prior: [SIMD4<Float>] = []
  private var lastStep = 0
  private let context: CIContext
  private let space = CGColorSpace(name: CGColorSpace.sRGB)!
  private var color, z: MTLTexture?
  init(_ url: URL) throws {
    let data = try Data(contentsOf: url, options: .mappedIfSafe)
    guard let end = data.prefix(1024).range(of: Data("end_header\n".utf8))?.upperBound,
      let text = String(data: data.prefix(end), encoding: .ascii)
    else { throw CineError("Falta cabecera PLY.") }
    let lines = text.split(separator: "\n").filter { !$0.hasPrefix("comment ") }
    guard lines.count == 10, lines[0] == "ply", lines[1] == "format binary_little_endian 1.0",
      lines[2].hasPrefix("element vertex "), let n = Int(lines[2].dropFirst(15)), n > 0,
      n <= 5_000_000, data.count - end == n * 15,
      Array(lines[3...8]) == [
        "property float x", "property float y", "property float z", "property uchar red",
        "property uchar green", "property uchar blue",
      ]
    else { throw CineError("Usa una nube PLY de Escenario 3D con XYZ y RGB.") }
    guard let gpu = MTLCreateSystemDefaultDevice(), let q = gpu.makeCommandQueue(),
      let buf = gpu.makeBuffer(length: n * 15, options: .storageModeShared)
    else { throw CineError("Metal no disponible.") }
    data.copyBytes(to: buf.contents().assumingMemoryBound(to: UInt8.self), from: end..<data.count)
    // Frame an arbitrary Y-up metric cloud, including scenes away from the origin.
    let bounds = try data.withUnsafeBytes {
      (bytes: UnsafeRawBufferPointer) -> (SIMD3<Float>, SIMD3<Float>) in
      var low = SIMD3<Float>(repeating: .infinity)
      var high = -low
      for i in stride(from: end, to: data.count, by: 15 * max(1, n / 50000)) {
        func coord(_ k: Int) -> Float { bytes.loadUnaligned(fromByteOffset: i + k, as: Float.self) }
        let v = SIMD3(coord(0), coord(4), coord(8))
        guard v.x.isFinite && v.y.isFinite && v.z.isFinite else {
          throw CineError("Coordenadas no válidas.")
        }
        low = simd_min(low, v)
        high = simd_max(high, v)
      }
      return (low, high)
    }
    var outside = Viewpoint(yaw: -0.34, pitch: 0.85, zoom: 1.65)
    outside.eye =
      (bounds.0 + bounds.1) * 0.5 - outside.look * max(0.4, simd_length(bounds.1 - bounds.0) * 0.97)
    overview = outside
    device = gpu
    queue = q
    points = buf
    count = n
    context = CIContext(mtlDevice: gpu)
    let lib = try gpu.makeLibrary(
      source: """
        #include <metal_stdlib>
        using namespace metal;
        struct Vertex {float4 p [[position]];float3 c;float s [[point_size]];};
        struct Params {float4 cam,front,side,up,style,center,wind,flight;};
        float seed(uint x){
          x ^= x>>16; x*=0x7feb352du; x^=x>>15; x*=0x846ca68bu; x^=x>>16;
          return float(x&0xffffffu)/16777216.f;
        }
        float unpackCoord(device const uchar* a){
          return as_type<float>(uint(a[0])|(uint(a[1])<<8)|(uint(a[2])<<16)|(uint(a[3])<<24));
        }
        struct State { float4 offset,velocity,lag1,lag2; };
        // Each component is independent of its own coordinate (divergence-free).
        float3 curlField(float3 x,float t){
          return sin(x.yzx+t*float3(.73,-.93,.6))+cos(x.zxy+t*float3(-.65,.57,1.1));
        }
        kernel void evolve(uint id [[thread_position_in_grid]],device const uchar* data [[buffer(0)]],
            constant Params& u [[buffer(1)]],device State* states [[buffer(2)]],constant uint2& steps [[buffer(3)]]){
          device const uchar* a=data+15*id;
          float3 home=float3(unpackCoord(a),unpackCoord(a+4),unpackCoord(a+8));
          float3 d=home-u.center.xyz, axis=u.wind.xyz;
          float3 side=float3(axis.z,0,-axis.x)*u.wind.w;
          float r=length(d)/u.center.w;
          if(r>=1){states[id]=State{};return;}
          State s={};
          if(steps.x>0)s=states[id];
          float3 x=s.offset.xyz, v=s.velocity.xyz, lag1=s.lag1.xyz,lag2=s.lag2.xyz;
          float3 unit=d/max(length(d),.001f);
          float j=seed(id)-.5, k=seed(id+3452u)-.5;
          float scale=1-smoothstep(.76f,1.f,r);
          float coord=dot(d,side)/u.center.w;
          float band=floor(home.y/u.style.w);
          float group=seed(as_type<uint>(int(band)))-.5;
          float ridges=sin(5*d.x+2.7*sin(4*d.y+3*d.z))+cos(7*d.z+1.8*sin(6*d.y));
          float activation=smoothstep(-1.1f,1.1f,ridges+.56*j);
          float mode=u.flight.x, strength=u.flight.z*scale, turbulence=u.flight.w;
          float3 up=float3(0,1,0);
          float dt=1.f/60;
          for(uint i=steps.x;i<steps.y;i++){
            float t=(i+.5f)/360.f;
            float fade=smoothstep(.63f,.86f,t);
            float spring=1.2, drag=1.55;
            float3 force=0;
            float3 flow=curlField((home+x)*3.8,t*7)+.32*curlField((home+x)*10.7,t*12);
            flow*=turbulence;
            if(mode==3){
              // Moving compression front, tensile wake and free damped vibration.
              float age=t-(.065+.49*r+.009*turbulence*ridges);
              float pulse=exp(-powr(abs(age)/.028f,2.f));
              float wake=exp(-powr(abs(age-.057)/.041f,2.f));
              spring=32; drag=u.style.z*3.9;
              force=(unit*u.wind.w+.38*up+flow*.12)*(pulse*9.8-wake*4.6);
              force+=flow*(pulse+wake)*(.4+1.35*activation);
            }else if(mode==4){
              // Neighbouring slices shear together, then lose cohesion in thin filaments.
              float age=t-(.23+.18*coord+.045*ridges+.024*group);
              float tear=smoothstep(0.f,.16f,age)*(1-smoothstep(.23f,.48f,age));
              float slip=.23+.43*activation+.42*group;
              float breakup=smoothstep(.18f,.85f,activation+.46*group+.09*j);
              float strand=sin(3*dot(home,axis)+band*.47+3*t);
              tear*=.34+.66*breakup;
              force=tear*(side*(1.15+1.45*slip+.36*strand)+flow*(.05+.20*breakup)
                         +up*(.29*group+.18*j*breakup)+axis*(k*.13+group*.61));
              spring=1.95;drag=1.45;
            }else if(mode==5){
              float release=smoothstep(.03f,.25f,t-.056*ridges-.04*j);
              force=release*((.28+.36*activation)*up+.26*flow+.11*side);
              spring=.62; drag=1.6;
            }else if(mode==6){
              float pull=smoothstep(.03f,.31f,t-.12*r-.062*ridges);
              float3 target=d+x;
              float3 tangent=float3(-target.z,0,target.x)*u.wind.w;
              force=pull*(-target*4.8+tangent*(2.9+1.0*activation)+.48*flow);
              spring=1.44;drag=2.25;
            }else{
              float age=t-(.14+.12*coord+.03*ridges);
              float drive=smoothstep(0.f,.08f,age)*(1-smoothstep(.29f,.44f,age));
              force=drive*(side*(3.7*cos(13*age))+up*(1.8*sin(17*age))+.32*flow);
              spring=5; drag=1.8;
            }
            spring=mix(spring,37.f,fade);
            drag=mix(drag*(mode==3?1.f:u.style.z),9.4f,fade);
            v=(v+dt*(strength*(1-fade)*force-spring*x))/(1+dt*drag);
            x+=dt*v;
            if(mode==7){lag1+=.063*(x-lag1);lag2+=.063*(lag1-lag2);}
          }
          states[id]=State{float4(x,r),float4(v,scale),float4(lag1,0),float4(lag2,0)};
        }
        vertex Vertex projectPoint(uint copy [[instance_id]],device const State* states [[buffer(2)]],uint id [[vertex_id]],device const uchar* data [[buffer(0)]], constant Params& u [[buffer(1)]]){
          device const uchar* a=data+15*id;
          float3 p=float3(unpackCoord(a),unpackCoord(a+4),unpackCoord(a+8));
          // Stable seeds and absolute clip time make scrubbing reversible.
          float life=0, spark=0;
          float crest=0, scan=0, energy=0, stripe=1;
          if(u.flight.x>=3){
            State s=states[id];
            float t=u.flight.y;
            float blend=1-smoothstep(.91f,1.f,t);
            float3 x=copy==0?s.offset.xyz:(copy==1?s.lag1.xyz:s.lag2.xyz);
            float gain=s.velocity.w;
            float heat=saturate(length(s.velocity.xyz)*.7+length(x)*1.3);
            energy=heat*blend;
            if(copy>0 && (energy<.05 || length(x-s.offset.xyz)<.014))return {float4(0,0,-1,1),float3(0),1};
            if(u.flight.x==3){
              float delta=t-.065-.49*s.offset.w;
              crest=gain*exp(-delta*delta*780)*min(1.f,u.flight.z);
            }
            if(u.flight.x==4){
              scan=smoothstep(0.f,.14f,t)*blend*gain*min(1.f,u.flight.z);
              float row=p.y/u.style.w;
              stripe=powr(max(.001f,1.f-2*abs(fract(row)-.5)),2.f);
              p.y+=scan*(floor(row)+.5-row)*u.style.w*.94;
            }
            p+=x*blend;
          }else if(u.flight.x>0 && u.flight.y>0 && u.flight.y<1 && u.flight.z>0){
            float3 d=p-u.center.xyz;
            float radius=length(d)/u.center.w;
            float rand=seed(id), j=seed(id+88271u), k=seed(id+301939u);
            float h=.48+.37*sin(6*d.x+4*d.y+3*d.z)+.28*(rand-.5);
            float wave=.5-.5*cos(6.2831853*u.flight.y);
            float start=.36*radius+.07*j+.055*sin(dot(d,float3(6,8,-3)));
            float age=saturate((wave-max(0.f,start))/.56);
            float gain=1-smoothstep(.68f,1.f,radius);
            life=age*age*(3-2*age)*gain*step(.24f,rand);
            float travel=life*u.flight.z;
            float3 axis=u.wind.xyz;
            float3 side=float3(axis.z,0,-axis.x);
            float a=dot(d,side), b=dot(d,axis);
            float twist=6*d.y+3*b+4*age+.78*j;
            if(u.flight.x<1.5){
              // Directed gust with drag, eddies and a falling ballistic tail.
              float push=(1-exp(-2.6*age))*(.65+.24*k);
              p+=travel*(side*(push+.21*sin(twist))*u.wind.w
                   +float3(0,1,0)*(.38+1.05*h-.62*age+.18*cos(5*a+age*5))
                   +axis*(.22*cos(twist)+.14*(j-.63)));
            }else{
              float phi=travel*(3.5+.55*k+1.4*d.y)*u.wind.w;
              float shrink=1-.58*life;
              float r=(1-cos(phi))*.075;
              p+=side*(shrink*(a*cos(phi)-b*sin(phi))-a+r*sin(twist))
                 +axis*(shrink*(a*sin(phi)+b*cos(phi))-b+r*cos(twist))
                 +float3(0,1,0)*travel*(.28+.56*h+.18*sin(6*a+phi));
            }
            spark=step(.944,k)*life;
          }
          float3 rel=p-u.cam.xyz;
          float z=dot(rel,u.front.xyz);
          float2 xy=float2(dot(rel,u.side.xyz),dot(rel,u.up.xyz));
          float dist=max(.05f,z);
          float size=clamp(5.6f/dist,1.7f,10.5f)*u.style.y;
          // Geometry only. No colour or luminance enters the first branch.
          float3 color;
          if(u.style.x>0){
            float f=smoothstep(.42f,2.28f,length(rel));
            color=mix(float3(1,.98,.90),float3(.07,.34,.56),f);
          }else{
            color=float3(a[12],a[13],a[14])/255.f;
          }
          if(u.flight.x>=3){
            if(scan>0){
              float3 ice=mix(float3(.07,.29,.57),float3(.56,.94,1),smoothstep(.15f,1.65f,p.y));
              float3 tint=u.style.x>0 ? ice:mix(color,ice,.32);
              color=mix(color,tint*(.36+1.12*stripe+.36*energy),scan);
              size*=1+scan*(.28*stripe-.3);
            }
            color+=crest*float3(.96,.71,.38)+energy*float3(.09,.16,.2);
            size*=1+.34*crest-.22*energy;
            if(copy>0){
              color*=copy==1?float3(.3,.66,.84):float3(.2,.32,.62);
              size*=copy==1?.76:.58;
            }
          }
          if(life>0){
            float3 glow=u.flight.x<1.5 ? float3(1,.55,.16):float3(.12,.92,1);
            color=mix(color,glow,.34*life)+spark*glow;
            size*=1-.52*life+spark*.97;
          }
          return {float4(xy*u.cam.w*float2(.5625,1)/dist,z>.045?z/(1+z):-1,1),color,size};
        }
        fragment float4 dots(Vertex v [[stage_in]],float2 pt [[point_coord]]){
          float d=length(pt-.5);
          if(d>.5)discard_fragment();
          return float4(v.c*(1-.32*smoothstep(.33f,.51f,d)),1);
        }
        """, options: nil)
    guard let kernel = lib.makeFunction(name: "evolve") else {
      throw CineError("Falta el motor de partículas.")
    }
    evolution = try gpu.makeComputePipelineState(function: kernel)
    let desc = MTLRenderPipelineDescriptor()
    desc.vertexFunction = lib.makeFunction(name: "projectPoint")
    desc.fragmentFunction = lib.makeFunction(name: "dots")
    desc.depthAttachmentPixelFormat = .depth32Float
    desc.colorAttachments[0].pixelFormat = .bgra8Unorm
    pipeline = try gpu.makeRenderPipelineState(descriptor: desc)
    let ds = MTLDepthStencilDescriptor()
    ds.isDepthWriteEnabled = true
    ds.depthCompareFunction = .less
    guard let state = gpu.makeDepthStencilState(descriptor: ds) else {
      throw CineError("Error al activar profundidad.")
    }
    depth = state
  }
  func texture(_ f: MTLPixelFormat, _ w: Int) throws -> MTLTexture {
    let d = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: f, width: w, height: w * 9 / 16, mipmapped: false)
    d.usage = [.renderTarget, .shaderRead]
    guard let t = device.makeTexture(descriptor: d) else {
      throw CineError("Sin memoria de vídeo.")
    }
    return t
  }
  func draw(_ frame: CineFrame, _ target: MTLTexture) throws {
    let p = frame.pose
    let w = target.width
    if z?.width != w { z = try texture(.depth32Float, w) }
    let active =
      frame.flight.mode.code >= 3 && frame.phase > 0 && frame.phase < 1 && frame.flight.force > 0
    let mode = frame.flight.mode.code >= 3 && !active ? Float(0) : frame.flight.mode.code
    let params: [SIMD4<Float>] = [
      SIMD4(p.eye, p.zoom), SIMD4(p.look, 0), SIMD4(p.right, 0),
      SIMD4(simd_cross(p.look, p.right), 0),
      SIMD4(
        frame.pure ? 1 : 0, frame.size * Float(w) / 1600, frame.flight.damping, frame.flight.spacing
      ),
      SIMD4(frame.anchor.eye + frame.anchor.look * frame.flight.focus, frame.flight.radius),
      SIMD4(frame.anchor.forward, frame.flight.reverse ? -1 : 1),
      SIMD4(
        mode, frame.phase,
        frame.flight.force, frame.flight.turbulence),
    ]
    let pass = MTLRenderPassDescriptor()
    let c = pass.colorAttachments[0]!
    c.texture = target
    c.loadAction = .clear
    c.storeAction = .store
    c.clearColor = MTLClearColorMake(0.012, 0.023, 0.045, 1)
    pass.depthAttachment.texture = z
    pass.depthAttachment.loadAction = .clear
    pass.depthAttachment.clearDepth = 1
    guard let cmd = queue.makeCommandBuffer() else { throw CineError("Error de cola.") }
    if active {
      if states == nil {
        states = device.makeBuffer(length: count * 64, options: .storageModePrivate)
      }
      guard let states else { throw CineError("Sin memoria para las partículas.") }
      // Camera motion never resets the world. A seek backwards replays identical fixed steps.
      let key = [
        params[5], params[6],
        SIMD4(mode, frame.flight.force, frame.flight.turbulence, frame.flight.damping),
        SIMD4(frame.flight.spacing, 0, 0, 0),
      ]
      let step = max(1, Int((frame.phase * 360).rounded()))
      let start = prior == key && lastStep <= step ? lastStep : 0
      if start < step {
        guard let compute = cmd.makeComputeCommandEncoder() else {
          throw CineError("Error de simulación.")
        }
        compute.setComputePipelineState(evolution)
        compute.setBuffer(points, offset: 0, index: 0)
        params.withUnsafeBytes { compute.setBytes($0.baseAddress!, length: $0.count, index: 1) }
        compute.setBuffer(states, offset: 0, index: 2)
        var steps = SIMD2(UInt32(start), UInt32(step))
        compute.setBytes(&steps, length: 8, index: 3)
        compute.dispatchThreads(
          MTLSize(width: count, height: 1, depth: 1),
          threadsPerThreadgroup: MTLSize(width: evolution.threadExecutionWidth, height: 1, depth: 1)
        )
        compute.endEncoding()
      }
      prior = key
      lastStep = step
    }
    guard let e = cmd.makeRenderCommandEncoder(descriptor: pass)
    else { throw CineError("Error de render.") }
    e.setRenderPipelineState(pipeline)
    e.setDepthStencilState(depth)
    e.setVertexBuffer(points, offset: 0, index: 0)
    params.withUnsafeBytes { e.setVertexBytes($0.baseAddress!, length: $0.count, index: 1) }
    e.setVertexBuffer(active ? states : points, offset: 0, index: 2)
    e.drawPrimitives(
      type: .point, vertexStart: 0, vertexCount: count, instanceCount: mode == 7 ? 3 : 1)
    e.endEncoding()
    cmd.commit()
    cmd.waitUntilCompleted()
    if let error = cmd.error {
      prior = []
      throw error
    }
  }
  func image(_ frame: CineFrame, width: Int) throws -> CIImage {
    if color?.width != width { color = try texture(.bgra8Unorm, width) }
    guard let color else { throw CineError("Falta textura.") }
    try draw(frame, color)
    guard let img = CIImage(mtlTexture: color, options: [.colorSpace: space]) else {
      throw CineError("Error de imagen.")
    }
    return img.oriented(.downMirrored)
  }
  func preview(_ frame: CineFrame) throws -> CGImage? {
    let img = try image(frame, width: 1120)
    return context.createCGImage(img, from: img.extent)
  }
  func photo(_ frame: CineFrame, to url: URL) throws {
    try context.writePNGRepresentation(
      of: image(frame, width: 1920), to: url, format: .RGBA8, colorSpace: space)
  }
  func movie(to url: URL, seconds: Int, frame: (Float) -> CineFrame) async throws {
    let w = 1920
    let h = 1080
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let video = AVAssetWriterInput(
      mediaType: .video,
      outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
        AVVideoCompressionPropertiesKey: [
          AVVideoAverageBitRateKey: 24_000_000, AVVideoMaxKeyFrameIntervalKey: 30,
        ],
      ])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: video,
      sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
        kCVPixelBufferMetalCompatibilityKey as String: true,
      ])
    guard writer.canAdd(video) else { throw CineError("H.264 no disponible.") }
    writer.add(video)
    guard writer.startWriting() else { throw writer.error ?? CineError("Error de escritura.") }
    writer.startSession(atSourceTime: .zero)
    var cache: CVMetalTextureCache?
    CVMetalTextureCacheCreate(nil, nil, device, nil, &cache)
    guard let cache, let pool = adaptor.pixelBufferPool else { throw CineError("Error de búfer.") }
    let total = seconds * 30
    for i in 0..<total {
      while !video.isReadyForMoreMediaData {
        guard writer.status == .writing else {
          throw writer.error ?? CineError("Exportación interrumpida.")
        }
        try await Task.sleep(nanoseconds: 2_000_000)
      }
      try autoreleasepool {
        var pixel: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixel)
        guard let pixel else { throw CineError("Sin memoria para exportar.") }
        var im: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(nil, cache, pixel, nil, .bgra8Unorm, w, h, 0, &im)
        guard let im, let target = CVMetalTextureGetTexture(im) else {
          throw CineError("Textura de vídeo no disponible.")
        }
        try withExtendedLifetime(im) { try draw(frame(Float(i) / Float(total - 1)), target) }
        guard adaptor.append(pixel, withPresentationTime: CMTime(value: Int64(i), timescale: 30))
        else { throw writer.error ?? CineError("Error al codificar.") }
      }
    }
    video.markAsFinished()
    writer.endSession(atSourceTime: CMTime(value: Int64(seconds), timescale: 1))
    await writer.finishWriting()
    guard writer.status == .completed else {
      throw writer.error ?? CineError("Archivo incompleto.")
    }
  }
}
