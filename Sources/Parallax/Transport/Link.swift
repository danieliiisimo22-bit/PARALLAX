import Foundation
import Network
import Security

public struct Packet: Codable {
  public enum Channel: UInt8, Codable { case probe, reply, frame }
  public var session: UUID
  public var channel: Channel
  public var sent: Double
  public var frame: Frame?
  var acceptsPrediction: Bool?
  var arrival: Double?
  var replyTime: Double?
  public func bytes() throws -> Data {
    let body = try Binary.encode(self)
    guard body.count <= 16_000_000 else { throw Failure("Packet too large") }
    return Data([80, 76, 88, 1]) + Binary.prefix(body.count) + body
  }
  static func decode(_ data: Data) throws -> Packet {
    let p = try PropertyListDecoder().decode(Packet.self, from: data)
    guard p.sent.isFinite, (p.channel == .frame) == (p.frame != nil) else {
      throw Failure("Invalid packet")
    }
    try p.frame?.validate()
    return p
  }
}

public final class Link {
  public static func key() -> String {
    Data((0..<18).map { _ in UInt8.random(in: 0...255) }).base64EncodedString()
  }
  public static let type = "_parallax._tcp"
  public static let port: NWEndpoint.Port = 47192
  private let q = DispatchQueue(label: "local.parallax.transport", qos: .userInitiated)
  private var listener: NWListener?
  private var peer: NWConnection?
  private var browser: NWBrowser?
  private var target: NWEndpoint?
  private var secret = ""
  private var generation = UUID()
  private var session = UUID()
  private var ready = false
  private var last = 0.0
  private var timer: DispatchSourceTimer?
  // One replaceable frame absorbs short bursts while two writes are in flight.
  private var prediction = false
  private let ingress = DispatchSemaphore(value: 2)
  private var inFlight = 0
  private var pending: (Frame, Double)?
  private var clocks = ClockWindow()
  private let delivery = DispatchSemaphore(value: 2)
  public var status: (String) -> Void = { _ in }
  public var received: (Frame) -> Void = { _ in }
  public var metrics: (Double, Double, Int) -> Void = { _, _, _ in }
  public var clock: (Double, Double) -> Void = { _, _ in }

  public var discovered: ([NWEndpoint]) -> Void = { _ in }
  public var listening: () -> Void = {}
  private var bytes = 0, drops = 0
  private var since = ProcessInfo.processInfo.systemUptime
  private var now: Double { ProcessInfo.processInfo.systemUptime }
  public init() {}
  private func options(_ token: String) throws -> NWParameters {
    guard let key = Data(base64Encoded: token), key.count == 18 else {
      throw Failure("Invalid pairing key")
    }
    let tls = NWProtocolTLS.Options()
    let s = tls.securityProtocolOptions
    func dispatch(_ d: Data) -> DispatchData { d.withUnsafeBytes { DispatchData(bytes: $0) } }
    sec_protocol_options_add_pre_shared_key(
      s, dispatch(key) as __DispatchData, dispatch(Data("PLX1".utf8)) as __DispatchData)
    sec_protocol_options_set_tls_resumption_enabled(s, false)
    sec_protocol_options_set_min_tls_protocol_version(s, .TLSv12)
    sec_protocol_options_set_max_tls_protocol_version(s, .TLSv12)
    sec_protocol_options_append_tls_ciphersuite(s, tls_ciphersuite_t(rawValue: 0x00A8)!)
    let tcp = NWProtocolTCP.Options()
    tcp.noDelay = true
    tcp.connectionTimeout = 5
    let p = NWParameters(tls: tls, tcp: tcp)
    p.serviceClass = .interactiveVideo
    p.acceptLocalOnly = true
    p.prohibitedInterfaceTypes = [.cellular]
    return p
  }
  public func browse() {
    q.async { [self] in
      self.browser?.cancel()
      let b = NWBrowser(for: .bonjour(type: Self.type, domain: "local."), using: .tcp)
      b.browseResultsChangedHandler = { [weak self] results, _ in
        let endpoints = results.map(\.endpoint)
        DispatchQueue.main.async { self?.discovered(endpoints) }
      }
      self.browser = b
      b.start(queue: self.q)
    }
  }
  private func report(_ s: String) { DispatchQueue.main.async { self.status(s) } }
  private func clear() {
    generation = UUID()
    target = nil
    listener?.cancel()
    listener = nil
    peer?.cancel()
    peer = nil
    timer?.cancel()
    timer = nil
    ready = false
    pending = nil
    secret = ""
  }
  public func stop() {
    q.async {
      self.clear()
      self.report("Offline")
    }
  }
  public func listen(_ key: String, advertise: Bool = true) {
    q.async { [self] in
      self.clear()
      do {
        let p = try self.options(key)
        if !advertise { p.requiredInterfaceType = .loopback }
        let server = try NWListener(using: p, on: Self.port)
        if advertise { server.service = .init(name: nil, type: Self.type) }
        server.newConnectionHandler = { [weak self, weak server] c in
          guard let self, server === self.listener, self.peer == nil else {
            c.cancel()
            return
          }
          self.attach(c)
        }
        server.stateUpdateHandler = { [weak self] state in
          if case .ready = state {
            self?.report("Listening")
            self?.listening()
          }
          if case .failed(let error) = state { self?.report(error.localizedDescription) }
        }
        self.listener = server
        server.start(queue: self.q)
      } catch { self.report(error.localizedDescription) }
    }
  }
  public func connect(_ endpoint: NWEndpoint, key: String) {
    q.async { [self] in
      self.clear()
      self.secret = key
      self.target = endpoint
      self.dial()
    }
  }
  private func dial() {
    guard let target else { return }
    do { attach(NWConnection(to: target, using: try options(secret))) } catch {
      report(error.localizedDescription)
    }
  }
  private func lost(_ c: NWConnection) {
    guard c === peer else { return }
    peer = nil
    ready = false
    timer?.cancel()
    timer = nil
    c.cancel()
    report(target == nil ? "Listening" : "Retrying · check key / LAN")
    let id = generation
    if target != nil {
      q.asyncAfter(deadline: .now() + 2) { if self.generation == id { self.dial() } }
    }
  }
  private func attach(_ c: NWConnection) {
    peer = c
    session = UUID()
    prediction = false
    clocks = ClockWindow()
    inFlight = 0
    pending = nil
    drops = 0
    report("Pairing…")
    last = now
    c.stateUpdateHandler = { [weak self, weak c] state in
      guard let self, let c, c === self.peer else { return }
      switch state {
      case .ready:
        self.last = self.now
        self.since = self.now
        self.bytes = 0
        self.ready = true
        self.report("Connected")
        self.read(c)
      case .failed, .cancelled: self.lost(c)
      default: break
      }
    }
    let timer = DispatchSource.makeTimerSource(queue: q)
    timer.schedule(deadline: .now() + 1, repeating: 1)
    timer.setEventHandler { [weak self, weak c] in
      guard let self, let c, c === self.peer else { return }
      if self.now - self.last > 5 {
        self.lost(c)
        return
      }
      if self.ready {
        self.transmit(Packet(session: self.session, channel: .probe, sent: self.now), c)
      }
    }
    self.timer = timer
    timer.resume()
    c.start(queue: q)
  }
  public func send(_ frame: Frame) {
    let start = now
    guard ingress.wait(timeout: .now()) == .success else {
      q.async { self.drops += 1 }
      return
    }
    q.async { [self] in
      defer { ingress.signal() }
      guard ready, let c = peer else { return }
      if inFlight >= 2 {
        if pending != nil { drops += 1 }
        pending = (frame, start)
      } else {
        submit(frame, start, c)
      }
    }
  }
  private func submit(_ frame: Frame, _ start: Double, _ c: NWConnection) {
    guard now - start < 0.050 else {
      drops += 1
      return
    }
    do {
      let outbound = try prediction ? frame : frame.canonical()
      inFlight += 1
      transmit(Packet(session: session, channel: .frame, sent: start, frame: outbound), c)
    } catch {
      drops += 1
      report(error.localizedDescription)
    }
  }
  private func transmit(_ p: Packet, _ c: NWConnection) {
    let held = p.channel == .frame
    do {
      let data = try p.bytes()
      let length = data.count
      c.send(
        content: data,
        completion: .contentProcessed { [weak self, weak c] err in
          guard let self, let c, c === self.peer else { return }
          if err != nil {
            self.lost(c)
            return
          }
          guard held else { return }
          self.inFlight -= 1
          self.bytes += length
          if let (f, t) = self.pending {
            self.pending = nil
            self.submit(f, t, c)
          }
        })
    } catch {
      if held {
        inFlight -= 1
        drops += 1
      }
      report(error.localizedDescription)
    }
  }
  private func read(_ c: NWConnection, _ size: Int? = nil) {
    let n = size ?? 8
    c.receive(minimumIncompleteLength: n, maximumLength: n) { [weak self] data, _, _, error in
      guard let self, c === self.peer else { return }
      guard error == nil, let data, data.count == n else {
        self.lost(c)
        return
      }
      if size == nil {
        let length = Binary.length(data.suffix(4))
        guard data.prefix(4) == Data([80, 76, 88, 1]), (1...16_000_000).contains(length) else {
          self.lost(c)
          return
        }
        self.read(c, length)
        return
      }
      guard var p = try? Packet.decode(data) else {
        self.lost(c)
        return
      }
      self.last = self.now
      switch p.channel {
      case .frame:
        self.bytes += n + 8
        if let offset = self.clocks.offset {
          let latency = (self.last + offset - p.sent) * 1000
          DispatchQueue.main.async { self.clock(offset, latency) }
        }
        if let f = p.frame, self.delivery.wait(timeout: .now()) == .success {
          DispatchQueue.main.async {
            self.received(f)
            self.delivery.signal()
          }
        } else {
          self.drops += 1
        }
      case .probe:
        p.acceptsPrediction = true
        p.arrival = self.last
        p.channel = .reply
        p.replyTime = self.now
        self.transmit(p, c)
      case .reply:
        if p.session == self.session {
          self.prediction = p.acceptsPrediction == true
          let rtt = (self.now - p.sent) * 1000
          if let a = p.arrival, let b = p.replyTime, a.isFinite, b.isFinite {
            self.clocks.observe(sent: p.sent, arrived: a, replied: b, received: self.last)
          }
          let rate = Double(self.bytes) * 8e-6 / max(0.001, self.now - self.since)
          let count = self.drops
          self.bytes = 0
          self.since = self.now
          DispatchQueue.main.async { self.metrics(rtt, rate, count) }
        }
      }
      self.read(c)
    }
  }
}
