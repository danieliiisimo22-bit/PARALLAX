import CoreImage
import XCTest

@testable import Parallax

final class FixtureTests: XCTestCase {
  func testFixture() throws {
    let base = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures")
    let url = base.appendingPathComponent("Orbit.parallax")
    if ProcessInfo.processInfo.environment["PLX_GENERATE"] == "1" {
      try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
      if !FileManager.default.fileExists(atPath: url.path) {
        var g = Graph()
        g.density = 500000
        let w = try Archive(create: url, graph: g)
        for i in 0..<180 { try w.append(Frame(UInt64(i))) }
        try w.save(g, markers: [30, 90, 150])
        try w.finish()
      }
      let engine = try Engine()
      let ci = CIContext(mtlDevice: engine.device)
      let tex = engine.texture(960, 540)
      let command = try engine.render(Frame(33), graph: Graph(), into: tex)
      command.waitUntilCompleted()
      let space = CGColorSpace(name: CGColorSpace.sRGB)!
      let img = CIImage(mtlTexture: tex, options: [.colorSpace: space])!
      try ci.writePNGRepresentation(
        of: img.oriented(.downMirrored), to: base.appendingPathComponent("Points.png"),
        format: .RGBA8, colorSpace: space)
    }
    let r = try Archive(open: url)
    XCTAssertEqual(r.manifest.graph.nodes.map { $0.effect }, [.cloud])
    let ply = try Geometry.ply(r.frame(45))
    XCTAssertTrue(ply.starts(with: Data("ply\nformat binary_little_endian".utf8)))
    XCTAssertGreaterThan(ply.count, 2_000_000)
    XCTAssertEqual(r.times.count, 180)
    XCTAssertEqual(try r.frame(45).time, 1.5)
  }
}
