import Network
import XCTest

@testable import Parallax

final class LinkTests: XCTestCase {
  func testTLS() {
    let a = Link()
    let b = Link()
    let key = Link.key()
    let done = expectation(description: "Receive encrypted synthetic frame")
    a.listening = { b.connect(.hostPort(host: "127.0.0.1", port: Link.port), key: key) }
    b.status = {
      print("client", $0)
      if $0 == "Connected" { b.send(Frame(31)) }
    }
    a.status = { print("server", $0) }
    a.received = {
      XCTAssertEqual($0.sequence, 31)
      done.fulfill()
    }
    a.listen(key, advertise: false)
    wait(for: [done], timeout: 7)
    a.stop()
    b.stop()
  }
}
extension LinkTests {
  func testOutage() {
    var e = Emulator(latency: 0.05, jitter: 0.01, loss: 0, megabits: 8)
    e.outage = 1..<2
    e.enqueue(Frame(1), bytes: 100000, at: 0)
    XCTAssertNil(e.poll(at: 0.12))
    XCTAssertEqual(e.poll(at: 0.17)?.sequence, 1)
    e.enqueue(Frame(2), bytes: 1000, at: 1.5)
    e.loss = 1
    e.enqueue(Frame(3), bytes: 1, at: 3)
    e.loss = 0
    for i in 4...10 { e.enqueue(Frame(UInt64(i)), bytes: 1000, at: 4) }
    XCTAssertEqual(e.poll(at: 5)?.sequence, 7)
    XCTAssertEqual(e.dropped, 8)
  }
  func testRejectAndReconnect() {
    let server = Link()
    let client = Link()
    let key = Link.key()
    let done = expectation(description: "Reconnect")
    let address = NWEndpoint.hostPort(host: "127.0.0.1", port: Link.port)
    var rejected = false
    server.listening = { client.connect(address, key: Link.key()) }
    client.status = { s in
      if s.hasPrefix("Retrying") && !rejected {
        rejected = true
        client.connect(address, key: key)
      } else if s == "Connected" {
        XCTAssertTrue(rejected)
        client.send(Frame(2))
      }
    }
    server.received = { _ in done.fulfill() }
    server.listen(key, advertise: false)
    wait(for: [done], timeout: 10)
    server.stop()
    client.stop()
  }
}

extension LinkTests {
  func testClockFiltersCongestionAndExpires() throws {
    var clock = ClockWindow()
    clock.observe(sent: 1, arrived: 101.004, replied: 101.005, received: 1.009)
    for _ in 0..<7 { clock.observe(sent: 2, arrived: 102.101, replied: 102.102, received: 2.105) }
    XCTAssertEqual(try XCTUnwrap(clock.offset), 100, accuracy: 0.00001)
    clock.observe(sent: 3, arrived: 103.005, replied: 103.005, received: 3.008)
    XCTAssertEqual(try XCTUnwrap(clock.offset), 100.001, accuracy: 0.00001)
  }
}

extension LinkTests {
  func testPredictiveTransportAndLegacyRecording() throws {
    let a = Link()
    let b = Link()
    let key = Link.key()
    let done = expectation(description: "Before and after format negotiation")
    done.expectedFulfillmentCount = 2
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer {
      a.stop()
      b.stop()
      try? FileManager.default.removeItem(at: dir)
    }
    let writer = try Archive(create: dir, graph: Graph())
    var values = [Float]()
    for i in 0..<57600 {
      let x = Float(i % 320) * 0.003
      let y = Float(i / 320) * 0.001
      values.append(Float(Float16(1.1 + x + y)))
    }
    let bytes = values.withUnsafeBytes { Data($0) }
    var f = Frame(1, scene: -1)
    f.width = 1280
    f.height = 720
    f.dw = 320
    f.dh = 180
    f.rgb = Data([1])
    f.predictedDepth = true
    f.depth = try DepthCodec.pack(DepthCodec.transform(bytes))
    let standard = try DepthCodec.pack(bytes)
    print("Depth fixture bytes", standard.count, f.depth.count)
    var smooth = f
    try smooth.encodeDepth(bytes)
    XCTAssertEqual(smooth.depth.count, min(standard.count, f.depth.count))
    XCTAssertEqual(try smooth.depthBytes(), bytes)
    var noisy = values
    for i in noisy.indices {
      let noise = Float(((i &* 2_654_435_761) >> 20) % 11) * 0.002
      noisy[i] = Float(Float16(noisy[i] + noise))
    }
    let noisyBytes = noisy.withUnsafeBytes { Data($0) }
    try smooth.encodeDepth(noisyBytes)
    let baseline = try DepthCodec.pack(noisyBytes)
    print("Noisy depth bytes", baseline.count, smooth.depth.count)
    XCTAssertLessThan(smooth.depth.count, baseline.count)
    XCTAssertEqual(try smooth.depthBytes(), noisyBytes)
    a.listening = { b.connect(.hostPort(host: "127.0.0.1", port: Link.port), key: key) }
    b.status = { if $0 == "Connected" { b.send(f) } }
    b.metrics = { _, _, _ in
      guard f.sequence == 1 else { return }
      f.sequence = 2
      f.time = 2.0 / 30
      b.send(f)
    }
    a.received = { input in
      do {
        XCTAssertEqual(input.predictedDepth == true, input.sequence == 2)
        let original = try input.depthBytes()
        XCTAssertEqual(original, bytes)
        try writer.append(input)
      } catch { XCTFail(error.localizedDescription) }
      done.fulfill()
    }
    a.listen(key, advertise: false)
    wait(for: [done], timeout: 5)
    try writer.finish()
    let stored = try Archive(open: dir).frame(1)
    XCTAssertNil(stored.predictedDepth)
    XCTAssertEqual(try stored.depthBytes(), bytes)
  }
}
