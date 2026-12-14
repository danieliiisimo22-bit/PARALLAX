import AVFoundation
import CoreImage
import Parallax
import SwiftUI
import UniformTypeIdentifiers

@MainActor final class Desk: ObservableObject {
  @Published var frame = Frame(0)
  @Published var graph = Graph()
  @Published var selected = 0
  @Published var history = [Graph]()
  @Published var future = [Graph]()
  func edit(_ change: (inout Graph) throws -> Void) rethrows {
    var next = graph
    try change(&next)
    guard graph != next else { return }
    history = Array((history + [graph]).suffix(50))
    future = []
    selected = min(selected, next.nodes.count - 1)
    graph = next
  }
  func undo() {
    guard let previous = history.popLast() else { return }
    future.append(graph)
    selected = 0
    graph = previous
  }
  func redo() {
    guard let next = future.popLast() else { return }
    history.append(graph)
    selected = 0
    graph = next
  }
  func duplicate() {
    let i = selected
    edit { $0.insert($0.nodes[i].effect, copy: i) }
    selected = graph.nodes.count - 1
  }
  func remove() {
    let i = selected
    edit { $0.remove(i) }
  }
  @Published var scene = 0
  let sound = SoundMonitor()
  @Published var playing = true { didSet { if !playing { sound.reset() } } }
  @Published var quality = 1
  @Published var gpu = 0.0
  @Published var fps = 0.0
  @Published var message = ""
  @Published var reader: Archive?
  @Published var writer: Archive?
  @Published var cursor = 0
  @Published var start = 0
  @Published var end = 0
  @Published var markers = [Int]()
  @Published var busy = false
  let link = Link()
  @Published var key = ""
  @Published var ips = [String]()
  @Published var ip = ""
  var nextIPCheck = 0.0
  func refreshIPs() {
    let list = Invitation.localAddresses
    if ips != list { ips = list }
    if !list.contains(ip) { ip = list.first ?? "" }
    nextIPCheck = CACurrentMediaTime() + 3
  }
  @Published var live = false
  @Published var state = "Offline"
  @Published var telemetry = ""
  @Published var delay = ""
  var timer: Timer?
  var previous = CACurrentMediaTime()
  var stamp = CACurrentMediaTime()
  var elapsed = 0.0
  var count = 0
  var limit = 1920
  var width: Int { min([640, 960, 1920][quality], limit) }
  var aspect: Double { frame.scene < 0 ? Double(frame.width) / Double(frame.height) : 16.0 / 9 }
  init() {
    link.status = { [weak self] s in
      #if PLX_PROBE
        print("PLX studio", s)
      #endif
      self?.state = s
      if s != "Connected" { self?.live = false }
    }
    link.metrics = { [weak self] ms, mb, drops in
      self?.telemetry = String(format: "RTT %.1f ms · %.2f Mb/s · %d drops", ms, mb, drops)
    }
    link.clock = { [weak self] _, ms in
      self?.delay =
        ms.isFinite && ms >= 0 ? String(format: "TX → RX ≈ %.1f ms", ms) : "TX → RX unavailable"
    }
    link.received = { [weak self] f in
      guard let self, self.scene == -1, self.reader == nil else { return }
      if !self.live { self.live = true }
      self.accept(f)
      #if PLX_PROBE
        guard f.scene == -1 else { return }
        self.samples += 1
        if self.samples % 30 == 1 {
          do {
            let (_, _, z) = try Geometry.depth(f)
            let good = z.filter { $0.isFinite && $0 > 0 }
            let skew = ((f.depthTime ?? .nan) - f.time) * 1000
            print(
              "PLX RX", self.samples, "seq", f.sequence, "RGB", f.width, f.height, "AVC",
              f.rgb.count, "packed", f.predictedDepth == true, f.depth.count, "depth", f.dw, f.dh,
              "valid", good.count, "m", good.min() ?? 0,
              good.max() ?? 0, "skew ms", skew, "K", f.intrinsics != nil, self.telemetry, self.delay
            )
          } catch { print("PLX depth failure", error) }
        }
        if [421, 811, 1111].contains(self.samples),
          let base = ProcessInfo.processInfo.environment["PLX_STILLS"]
        {
          let url = URL(fileURLWithPath: base).appendingPathComponent("Frame-\(f.sequence)")
          let preset = self.graph
          Task.detached {
            do {
              try Comparison.write(f, graph: preset, to: url)
              print("PLX comparison", f.sequence)
            } catch { print("PLX comparison error", error) }
          }
        }
        if self.samples == 91 { self.graph.replace(0, with: .depth) }
        if self.samples == 181 { self.graph.replace(0, with: .cloud) }
      #endif
    }
    #if PLX_PROBE
      if let dir = ProcessInfo.processInfo.environment["PLX_SAMPLE"] {
        Task {
          do {
            var frame = Frame(33)
            var graph = Graph()
            if let path = ProcessInfo.processInfo.environment["PLX_TAKE"] {
              let take = try Archive(open: URL(fileURLWithPath: path))
              frame = try take.frame(0)
              graph = take.manifest.graph
            }
            try Comparison.write(frame, graph: graph, to: URL(fileURLWithPath: dir))
            print("PLX sample ready")
          } catch { print("PLX sample failed", error) }
          NSApp.terminate(nil)
        }
      }
      if let token = ProcessInfo.processInfo.environment["PLX_TOKEN"] {
        scene = -1
        key = token
        graph.nodes = [Node(.rgb)]
        link.listen(key)
      }
    #endif
    if let pos = CommandLine.arguments.firstIndex(of: "--review"),
      pos + 1 < CommandLine.arguments.count
    {
      load(URL(fileURLWithPath: CommandLine.arguments[pos + 1]))
      playing = false
    } else if CommandLine.arguments.contains("--pair") {
      simulation(-1)
    }
    timer = Timer.scheduledTimer(withTimeInterval: 1 / 30, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.tick() }
    }
  }
  func attempt(_ block: () throws -> Void) {
    do { try block() } catch { message = error.localizedDescription }
  }
  #if PLX_PROBE
    var samples = 0
  #endif
  func metric(_ ms: Double, _ error: String?) {
    if let error {
      playing = false
      #if PLX_PROBE
        print("PLX render error", error)
      #endif
      message = error
      return
    }
    count += 1
    let now = CACurrentMediaTime()
    if now - stamp >= 1 {
      gpu = ms
      fps = Double(count) / (now - stamp)
      #if PLX_PROBE
        print(
          "PLX presented", graph.nodes.map { $0.effect.rawValue }, graph.routed, fps, "fps GPU ms",
          gpu)
      #endif
      stamp = now
      count = 0
      if ms > 29 || ProcessInfo.processInfo.thermalState.rawValue >= 2 {
        limit = max(640, width / 2)
      } else if ms < 12 {
        limit = min(1920, limit * 2)
      }
    }
  }
  func tick() {
    let now = CACurrentMediaTime()
    defer { previous = now }
    if scene == -1 && reader == nil && !live && now >= nextIPCheck { refreshIPs() }
    guard playing else { return }
    if let r = reader {
      elapsed += now - previous
      var i = cursor
      while i < end && r.times[i + 1] <= elapsed { i += 1 }
      if i != cursor { seek(i, reset: false) } else if i >= end { seek(start) }
    } else if scene >= 0 {
      accept(Frame(frame.sequence &+ 1, scene: scene))
    }
  }
  func accept(_ next: Frame) {
    if writer != nil
      && (next.time < frame.time || frame.scene != next.scene || frame.width != next.width
        || frame.height != next.height)
    {
      record()
      message = "Input changed. Take closed."
      return
    }
    frame = next
    do { try writer?.append(next) } catch {
      writer = nil
      message = error.localizedDescription
    }
  }
  func seek(_ i: Int, reset: Bool = true) {
    guard let reader else { return }
    cursor = max(0, min(reader.times.count - 1, i))
    attempt { frame = try reader.frame(cursor) }
    if reset {
      elapsed = reader.times[cursor]
      sound.reset()
    }
    if playing, let chunks = frame.audio { attempt { try sound.play(chunks, at: frame.time) } }
  }
  func simulation(_ id: Int) {
    sound.reset()
    link.stop()
    live = false
    telemetry = ""
    delay = ""
    key = ""
    if id == -1 {
      refreshIPs()
      key = Link.key()
      link.listen(key)
    }
    reader = nil
    scene = id
    frame = Frame(0, scene: max(0, id))
    playing = true
  }
  func record() {
    if let w = writer {
      writer = nil
      attempt {
        try w.save(graph, markers: [])
        try w.finish()
        load(w.url)
      }
    } else {
      let p = NSSavePanel()
      p.nameFieldStringValue = "Take-\(Int(Date().timeIntervalSince1970)).parallax"
      if p.runModal() == .OK, var url = p.url {
        if url.pathExtension != "parallax" { url.appendPathExtension("parallax") }
        attempt {
          writer = try Archive(create: url, graph: graph)
          try writer?.append(frame)
          playing = true
        }
      }
    }
  }
  func load(_ url: URL) {
    attempt {
      let r = try Archive(open: url)
      link.stop()
      key = ""
      reader = r
      selected = 0
      history = []
      future = []
      graph = r.manifest.graph
      markers = r.manifest.markers
      start = 0
      end = r.times.count - 1
      seek(0)
      playing = frame.room == nil
    }
  }
  func open() {
    let p = NSOpenPanel()
    p.canChooseDirectories = true
    if p.runModal() == .OK, let url = p.url { load(url) }
  }
  func preset(_ save: Bool) {
    let p: NSSavePanel = save ? NSSavePanel() : NSOpenPanel()
    p.allowedContentTypes = [.json]
    if p.runModal() == .OK, let url = p.url {
      attempt {
        if save {
          try JSONEncoder().encode(graph).write(to: url, options: .atomic)
        } else {
          let g = try JSONDecoder().decode(Graph.self, from: Data(contentsOf: url))
          try g.validate()
          selected = 0
          edit { $0 = g }
        }
      }
    }
  }
  func makeRoom() {
    guard let source = reader?.url, !busy, start <= end else { return }
    let panel = NSSavePanel()
    panel.nameFieldStringValue = "Sala-\(Int(Date().timeIntervalSince1970)).parallax"
    guard panel.runModal() == .OK, let dest = panel.url else { return }
    let interval = start...end
    let preset = graph
    playing = false
    busy = true
    Task.detached {
      do {
        let result = try Room.build(Archive(open: source), range: interval)
        let output = try Archive(create: dest, graph: preset)
        try output.append(result)
        try output.finish()
        await MainActor.run {
          self.busy = false
          self.load(dest)
          self.playing = false
        }
      } catch {
        await MainActor.run {
          self.busy = false
          self.message = error.localizedDescription
        }
      }
    }
  }
  func cloud() {
    let p = NSSavePanel()
    p.nameFieldStringValue = "Camera.ply"
    guard p.runModal() == .OK, let url = p.url else { return }
    attempt { try Geometry.ply(frame).write(to: url, options: .atomic) }
  }
  func export(sequence: Bool, original: Bool, movie: AVVideoCodecType? = nil, tour: Bool = false) {
    let p = NSSavePanel()
    p.nameFieldStringValue = movie != nil ? "Render.mov" : sequence ? "Sequence" : "Still.png"
    guard p.runModal() == .OK, let url = p.url else { return }
    var g = graph
    if original {
      g = Graph()
      g.nodes = [Node(.rgb)]
    }
    let snapshot = frame
    let range = start...end
    let path = reader?.url
    busy = true
    Task.detached { [g] in
      do {
        let engine = try Engine()
        let ci = CIContext(mtlDevice: engine.device)
        let archive = try sequence ? path.map { try Archive(open: $0) } : nil
        if let movie, let archive {
          try await Movie.export(archive, range: range, graph: g, to: url, codec: movie, tour: tour)
          await MainActor.run {
            self.busy = false
            NSWorkspace.shared.activateFileViewerSelecting([url])
          }
          return
        }
        if sequence {
          try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        }
        for i in sequence ? range : 0...0 {
          try autoreleasepool {
            let f = try archive?.frame(i) ?? snapshot
            let dest = sequence ? url.appendingPathComponent(String(format: "%06d.png", i)) : url
            let w = f.scene < 0 ? f.width : 1920
            let h = f.scene < 0 ? f.height : 1080
            let tex = engine.texture(w, h)
            let cmd = try engine.render(f, graph: g, into: tex, width: w)
            cmd.waitUntilCompleted()
            if let error = cmd.error { throw error }
            let space = CGColorSpace(name: CGColorSpace.sRGB)!
            guard let image = CIImage(mtlTexture: tex, options: [.colorSpace: space]) else {
              throw Failure("PNG conversion")
            }
            try ci.writePNGRepresentation(
              of: image.oriented(.downMirrored), to: dest, format: .RGBA8, colorSpace: space)
          }
        }
        await MainActor.run {
          self.busy = false
          NSWorkspace.shared.activateFileViewerSelecting([url])
        }
      } catch {
        await MainActor.run {
          self.busy = false
          self.message = error.localizedDescription
        }
      }
    }
  }
}
