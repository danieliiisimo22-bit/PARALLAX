import MetalKit
import XCTest

@testable import Parallax

final class MetalTests: XCTestCase {
  func testEffects() throws {
    let engine = try Engine()
    var g = Graph()
    let dst = engine.texture(320, 180)
    func draw(_ i: UInt64) throws -> Data {
      let cmd = try engine.render(Frame(i), graph: g, into: dst, width: 640)
      cmd.waitUntilCompleted()
      XCTAssertNil(cmd.error)
      var data = Data(count: 320 * 180 * 4)
      data.withUnsafeMutableBytes {
        dst.getBytes(
          $0.baseAddress!, bytesPerRow: 1280, from: MTLRegionMake2D(0, 0, 320, 180), mipmapLevel: 0)
      }
      return data
    }
    var outputs = Set<Data>()
    for effect in Effect.allCases {
      g.nodes = [Node(effect)]
      _ = try draw(40)
      let first = try draw(41)
      XCTAssertTrue(outputs.insert(first).inserted)
      if !effect.controls.isEmpty {
        g.nodes[0].a = 0.02
        XCTAssertNotEqual(first, try draw(41))
      }
    }
    g.nodes = [Node(.cloud)]
    let orbit = try draw(41)
    g.nodes[0].camera = .overhead
    let plan = try draw(41)
    XCTAssertNotEqual(orbit, plan)
    g.nodes[0].camera = .front
    let front = try draw(41)
    XCTAssertNotEqual(front, plan)
    g.palette = 4
    let custom = try draw(41)
    XCTAssertNotEqual(front, custom)
    g.stops = [.zero, .zero, .zero]
    XCTAssertNotEqual(try draw(41), custom)
    g = Graph()
    for count in [10000, 100000, 500000, 1_000_000] {
      g.density = count
      var ms = [Double]()
      for i in 0..<12 {
        let cmd = try engine.render(Frame(UInt64(i)), graph: g, into: dst, width: 960)
        cmd.waitUntilCompleted()
        XCTAssertNil(cmd.error)
        ms.append((cmd.gpuEndTime - cmd.gpuStartTime) * 1000)
      }
      print("GPU", engine.device.name, count, ms.sorted()[6])
    }
  }
}
