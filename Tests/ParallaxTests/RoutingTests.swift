import Metal
import XCTest

@testable import Parallax

final class RoutingTests: XCTestCase {
  func testRouting() throws {
    var g = Graph()
    g.insert(.depth)
    g.insert(.rgb)
    let a = g.nodes[0].id
    let b = g.nodes[1].id
    let c = g.nodes[2].id
    try g.connect(.rgb, to: .color(b))
    try g.connect(.node(a), to: .layer(c))
    XCTAssertEqual(try g.order(), [1, 0, 2])
    let valid = g
    XCTAssertThrowsError(try g.connect(.node(c), to: .color(a)))
    XCTAssertThrowsError(try g.connect(.depth, to: .layer(c)))
    XCTAssertThrowsError(try g.connect(.audio, to: .output))
    XCTAssertThrowsError(try g.connect(.node(UUID()), to: .output))
    XCTAssertEqual(g, valid)
    g.replace(0, with: .cloud)
    XCTAssertEqual(g.nodes[0].id, a)
    try g.connect(.node(a), to: .output)
    XCTAssertEqual(try g.order(), [0])
    XCTAssertEqual(try JSONDecoder().decode(Graph.self, from: JSONEncoder().encode(g)), g)
    g.remove(0)
    XCTAssertEqual(g.sink, .rgb)
    try g.validate()
    g.makeLinear()
    XCTAssertEqual(try g.order(), [0, 1])
  }
  func testGPULayers() throws {
    let e = try Engine()
    let t = e.texture(320, 180)
    var g = Graph()
    func render() throws -> Data {
      let cmd = try e.render(Frame(12), graph: g, into: t, width: 320)
      cmd.waitUntilCompleted()
      XCTAssertNil(cmd.error)
      var data = Data(count: 320 * 180 * 4)
      data.withUnsafeMutableBytes {
        t.getBytes(
          $0.baseAddress!, bytesPerRow: 1280, from: MTLRegionMake2D(0, 0, 320, 180), mipmapLevel: 0)
      }
      return data
    }
    let cloud = try render()
    g.insert(.depth)
    let b = g.nodes[1].id
    try g.connect(.rgb, to: .color(b))
    let depth = try render()
    try g.connect(.node(g.nodes[0].id), to: .layer(b))
    let mixed = try render()
    XCTAssertNotEqual(mixed, depth)
    XCTAssertNotEqual(mixed, cloud)
    g.nodes[1].mix = 1
    XCTAssertEqual(try render(), cloud)
    g.nodes[1].mix = 0
    XCTAssertEqual(try render(), depth)
  }
}
