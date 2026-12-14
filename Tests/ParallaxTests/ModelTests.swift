import XCTest

@testable import Parallax

final class ModelTests: XCTestCase {
  func testSpatialPreset() throws {
    var g = Graph()
    g.nodes[0].camera = .orbit
    g.nodes[0].pivot = 1.25
    g.nodes[0].elevation = -0.4
    g.nodes[0].zoom = 1.5
    g.stops = Graph.defaultStops
    g.palette = 4
    try g.validate()
    XCTAssertEqual(try JSONDecoder().decode(Graph.self, from: JSONEncoder().encode(g)), g)
    g.stops = []
    XCTAssertThrowsError(try g.validate())
    g.stops = nil
    g.nodes[0].pivot = 0
    XCTAssertThrowsError(try g.validate())
  }
  func testPresets() throws {
    var g = Graph()
    for e in Effect.allCases {
      g.nodes = [Node(e)]
      try g.validate()
      XCTAssertEqual(try JSONDecoder().decode(Graph.self, from: JSONEncoder().encode(g)), g)
    }
    g.nodes.append(g.nodes[0])
    XCTAssertThrowsError(try g.validate())
  }
}

extension ModelTests {
  func testDelayedDepthUsesMatchingRGBExactlyOnce() {
    var pairs = DepthPairing<Int>(fps: 30)
    pairs.push(0, time: 0)
    XCTAssertEqual(pairs.take(depthTime: 0), 0)
    pairs.push(1, time: 0.033334)
    XCTAssertNil(pairs.take(depthTime: 0))
    pairs.push(2, time: 0.066668)
    XCTAssertEqual(pairs.take(depthTime: 0.033333), 1)
    XCTAssertEqual(pairs.take(depthTime: 0.066669), 2)
    pairs.push(3, time: 0.1)
    pairs.push(4, time: 0.133)
    pairs.push(5, time: 0.166)
    XCTAssertNil(pairs.take(depthTime: 0.1))
    XCTAssertNil(pairs.take(depthTime: .nan))
    XCTAssertEqual(pairs.take(depthTime: 0.166), 5)
  }
}
