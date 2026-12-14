import XCTest

@testable import Parallax

final class ArchiveTests: XCTestCase {
  func testRecovery() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let a = try Archive(create: url, graph: Graph())
    for i in 0..<20 { try a.append(Frame(UInt64(i))) }
    try a.finish()
    let path = url.appendingPathComponent("frames.bin")
    let bytes = try Data(contentsOf: path).dropLast(2)
    try bytes.write(to: path)
    let b = try Archive(open: url)
    XCTAssertEqual(b.times.count, 19)
    XCTAssertEqual(try b.frame(15).sequence, 15)
    var g = Graph()
    g.nodes = [Node(.cloud)]
    try b.save(g, markers: [4])
    XCTAssertEqual(try Archive(open: url).manifest.graph, g)
    XCTAssertEqual(try Data(contentsOf: path), bytes)
  }
}
