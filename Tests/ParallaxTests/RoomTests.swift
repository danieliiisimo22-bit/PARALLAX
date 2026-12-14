import XCTest
import simd

@testable import Parallax

final class RoomTests: XCTestCase {
  func testWalkHeading() throws {
    var n = Node(.cloud)
    n.view(.walk)
    n.a = 0.75
    n.step(right: 0, forward: 0.1)
    XCTAssertEqual(n.lateral ?? 0, 0.1, accuracy: 1e-6)
    XCTAssertEqual(n.advance ?? 1, 0, accuracy: 1e-6)
    n.view(.orbit)
    XCTAssertNil(n.lateral)
  }
  func testProjectiveAlignment() throws {
    func map(_ z: Float) throws -> DepthMap {
      var f = Frame(0, scene: -1)
      f.width = 640
      f.height = 480
      f.dw = 80
      f.dh = 60
      f.rgb = Data([1])
      f.intrinsics = [0.7, 1, 0.5, 0.5]
      f.depth = try DepthCodec.pack([Float](repeating: z, count: 4800).withUnsafeBytes { Data($0) })
      return try DepthMap(f)
    }
    let a = try map(1)
    let match = try XCTUnwrap(a.align(map(0.97), initial: matrix_identity_float4x4))
    XCTAssertEqual(match.0.columns.3.z, 0.03, accuracy: 0.001)
    XCTAssertNil(try a.align(map(2), initial: matrix_identity_float4x4))
  }
  func testLocalRoom() throws {
    guard let dir = ProcessInfo.processInfo.environment["PLX_ROOM"] else {
      throw XCTSkip("Local recordings only")
    }
    let base = URL(fileURLWithPath: dir)
    for name in ["SampleA", "SampleB"] {
      let a = try Archive(open: base.appendingPathComponent(name + ".parallax"))
      let f = try Room.build(a, range: 0...(a.times.count - 1))
      print("ROOM", name, f.roomInfo ?? "")
      let out = base.appendingPathComponent("Sala-" + name + ".parallax")
      var g = Graph()
      g.palette = 4
      g.density = 100000
      g.nodes[0].a = 0.73
      g.nodes[0].b = 0.32
      g.nodes[0].elevation = -0.16
      g.nodes[0].zoom = 0.89
      g.nodes[0].nearScale = 1.35
      g.nodes[0].midScale = 0.55
      g.nodes[0].farScale = 0.32
      let writer = try Archive(create: out, graph: g)
      try writer.append(f)
      try writer.finish()
      let saved = try Archive(open: out)
      XCTAssertEqual(saved.manifest.version, 2)
      let read = try saved.frame(0)
      XCTAssertEqual(f.room, read.room)
      let engine = try Engine()
      let texture = engine.texture(640, 360)
      func pixels(_ graph: Graph) throws -> Data {
        let cmd = try engine.render(read, graph: graph, into: texture, width: 640)
        cmd.waitUntilCompleted()
        XCTAssertNil(cmd.error)
        var data = Data(count: 640 * 360 * 4)
        data.withUnsafeMutableBytes {
          texture.getBytes(
            $0.baseAddress!, bytesPerRow: 2560, from: MTLRegionMake2D(0, 0, 640, 360),
            mipmapLevel: 0)
        }
        return data
      }
      let before = try pixels(g)
      for key in [\Node.nearScale, \Node.midScale, \Node.farScale, \Node.sweep] {
        var copy = g
        copy.nodes[0][keyPath: key] = 0.78
        XCTAssertNotEqual(before, try pixels(copy))
      }
      g.nodes[0].view(.walk)
      XCTAssertEqual(g.nodes[0].a, 0.5)
      let start = try pixels(g)
      g.nodes[0].step(right: 0, forward: 0.1)
      XCTAssertNotEqual(start, try pixels(g))
      try Geometry.ply(read).write(to: base.appendingPathComponent(name + ".ply"))
    }
  }
}

#if os(macOS)
  import AVFoundation
  extension RoomTests {
    func testMoviePreview() async throws {
      guard let folder = ProcessInfo.processInfo.environment["PLX_DEMO"] else {
        throw XCTSkip("Local preview")
      }
      let root = URL(fileURLWithPath: folder)
      let a = try Archive(open: root.appendingPathComponent("Sala-SampleA.parallax"))
      var g = a.manifest.graph
      g.nodes[0].sweep = 0.48
      let output = root.appendingPathComponent("Recorrido.mov")
      try await Movie.export(a, range: 0...0, graph: g, to: output, tour: true)
      let duration = try await AVURLAsset(url: output).load(.duration)
      XCTAssertEqual(duration.seconds, 12, accuracy: 0.01)
    }
  }
#endif
