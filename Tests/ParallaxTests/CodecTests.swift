import VideoToolbox
import XCTest

@testable import Parallax

final class CodecTests: XCTestCase {
  func testRoundTrip() throws {
    let raw = [Float(1.2), .nan, .infinity, 0].withUnsafeBytes { Data($0) }
    var f = Frame(42, scene: -1)
    f.dw = 2
    f.dh = 2
    f.width = 640
    f.height = 480
    f.depth = try DepthCodec.pack(raw)
    XCTAssertEqual(try DepthCodec.unpack(f.depth, count: 16), raw)
    let compressor = try Parallax.Encoder(width: 640, height: 480, rate: 4_000_000, fps: 30)
    var pixel: CVPixelBuffer?
    CVPixelBufferCreate(
      nil, 640, 480, kCVPixelFormatType_32BGRA,
      [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pixel)
    let done = expectation(description: "AVC")
    var output: Result<Frame, Error>?
    try compressor.encode(pixel!, pts: .zero, frame: f) {
      output = $0
      done.fulfill()
    }
    wait(for: [done], timeout: 3)
    let compressed = try XCTUnwrap(output).get()
    let engine = try Engine()
    let cmd = try engine.render(compressed, graph: Graph(), into: engine.texture(640, 480))
    cmd.waitUntilCompleted()
    XCTAssertNil(cmd.error)
    var scene = compressed
    scene.depth = try DepthCodec.pack([Float(0.32), 3, .nan, 0].withUnsafeBytes { Data($0) })
    var graph = Graph()
    graph.nodes[0].camera = .front
    let texture = engine.texture(640, 480)
    func means() throws -> [Int] {
      let work = try engine.render(scene, graph: graph, into: texture, width: 640)
      work.waitUntilCompleted()
      XCTAssertNil(work.error)
      return [(80, 80), (400, 80), (80, 320)].map { x, y in
        var pixels = [UInt8](repeating: 0, count: 128 * 128 * 4)
        texture.getBytes(
          &pixels, bytesPerRow: 512, from: MTLRegionMake2D(x, y, 128, 128), mipmapLevel: 0)
        return stride(from: 0, to: pixels.count, by: 4).reduce(0) { sum, i in
          let energy = Int(pixels[i]) + Int(pixels[i + 1]) + Int(pixels[i + 2])
          return sum + energy
        } / (128 * 128)
      }
    }
    for count in [10000, 25000] {
      graph.density = count
      graph.nodes[0].a = 0.5
      graph.fillRGB = false
      let lidar = try means()
      XCTAssertGreaterThan(lidar[0], lidar[1])
      XCTAssertLessThan(lidar[2], 16)
      graph.fillRGB = true
      let filled = try means()
      XCTAssertEqual(lidar.prefix(2), filled.prefix(2))
      XCTAssertGreaterThan(filled[2], lidar[2] + 25)
    }
    // The same central patch at different distances must move in opposite
    // directions around the pivot. A rotated 2D image fails this check.
    graph.nodes[0].camera = .orbit
    graph.nodes[0].b = 0
    func centroid(_ z: Float, _ yaw: Double) throws -> Double {
      scene.dw = 16
      scene.dh = 12
      var map = [Float](repeating: 0, count: 16 * 12)
      for y in 5...6 { for x in 7...8 { map[y * 16 + x] = z } }
      scene.depth = try DepthCodec.pack(map.withUnsafeBytes { Data($0) })
      graph.nodes[0].a = yaw
      _ = try means()
      var bytes = [UInt8](repeating: 0, count: 640 * 480 * 4)
      texture.getBytes(
        &bytes, bytesPerRow: 640 * 4, from: MTLRegionMake2D(0, 0, 640, 480), mipmapLevel: 0)
      var xTotal = 0
      var n = 0
      for i in 0..<(640 * 480) where bytes[4 * i + 2] > 20 {
        xTotal += i % 640
        n += 1
      }
      XCTAssertGreaterThan(n, 30)
      return Double(xTotal) / Double(max(1, n))
    }
    for yaw in [0.0, 0.7, 1.0] {
      let near = try centroid(0.32, yaw)
      let far = try centroid(2.5, yaw)
      print("Orbit", yaw, near, far)
      XCTAssertGreaterThan((far - near) * (yaw > 0.5 ? 1 : -1), 60)
    }
  }
}

extension CodecTests {
  func testSpatialPredictionPreservesAllBits() throws {
    var bits: [UInt32] = [0, 0x8000_0000, 0x7fc0_0001, 0x7f80_0000, 0xff80_0000, 0xffff_ffff]
    for i in 0..<65536 { bits.append(UInt32(i) &* 2_654_435_761) }
    let data = bits.withUnsafeBytes { Data($0) }
    let encoded = try DepthCodec.transform(data)
    XCTAssertEqual(try DepthCodec.transform(encoded, inverse: true), data)
    XCTAssertThrowsError(try DepthCodec.transform(Data([1, 2, 3])))
    var f = Frame(1, scene: -1)
    f.dw = 256
    f.dh = 256
    let raw = Data(data.prefix(256 * 256 * 4))
    f.predictedDepth = true
    f.depth = try DepthCodec.pack(DepthCodec.transform(raw))
    XCTAssertEqual(try f.depthBytes(), raw)
    let archive = try f.canonical()
    XCTAssertNil(archive.predictedDepth)
    XCTAssertEqual(try archive.depthBytes(), raw)
  }
}
