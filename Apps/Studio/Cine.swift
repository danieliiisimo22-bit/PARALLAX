import SwiftUI
import UniformTypeIdentifiers

// The local worker runs independently of playback and never edits the take.
enum Reconstruction {
  static func build(_ take: URL, to output: URL, report: @escaping @Sendable (String) async -> Void)
    async throws
  {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
    let python = root.appendingPathComponent("Builds/RoomEnv/bin/python")
    let script = root.appendingPathComponent("Tools/Room360/engine/reconstruct.py")
    guard FileManager.default.isExecutableFile(atPath: python.path),
      FileManager.default.fileExists(atPath: script.path)
    else { throw CineError("Falta el motor local. Consulta Escenario 3D en README.") }
    let process = Process()
    let pipe = Pipe()
    process.executableURL = python
    process.arguments = ["-I", "-u", script.path, take.path, output.path]
    process.standardOutput = pipe
    process.standardError = pipe
    try process.run()
    var last = "No se pudo reconstruir la toma."
    for try await line in pipe.fileHandleForReading.bytes.lines {
      last = line
      await report(line)
    }
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw CineError(last) }
  }
}

@MainActor final class CineSession: ObservableObject {
  @Published var image: CGImage?
  @Published var busy = false
  @Published var status = "Abre una toma en Studio o carga una nube PLY."
  @Published var name = ""
  @Published var frame = CineFrame()
  @Published var history = FlightHistory()
  var animated: Bool { shot != .free || history.value.mode != .off }
  func syncFlight() {
    frame.flight = history.value
    if !animated {
      running = false
      progress = 0
    }
    render()
  }
  func preset(_ mode: ParticleMode) {
    running = false
    frame.anchor = frame.pose
    let radius: Float
    switch mode {
    case .wave: radius = 2.3
    case .scan: radius = 2.8
    case .spiral: radius = 0.93
    case .drift, .off: radius = 0.83
    default: radius = 1.2
    }
    history.set(Flight(mode: mode, force: 1, radius: radius))
    progress = mode == .off ? 0 : mode == .wave ? 0.2 : 0.32
    syncFlight()
  }
  func overview() {
    guard let renderer else { return }
    reset()
    frame.pose = renderer.overview
    render()
  }
  @Published var shot = Shot.free
  @Published var progress: Float = 0
  @Published var seconds: Float = 6
  @Published var distance: Float = 0.32
  @Published var reverse = false
  @Published var running = false
  private var renderer: CineRenderer?
  private var file: URL?
  private var started = Date()
  var amount: Float { (reverse ? -1 : 1) * (shot == .pan ? 1 : distance) }
  var current: CineFrame {
    frame.sample(shot, at: progress, amount: amount)
  }
  func render() {
    do { image = try renderer?.preview(current) } catch {
      running = false
      status = error.localizedDescription
    }
  }
  func load(_ url: URL) {
    do {
      let engine = try CineRenderer(url)
      renderer = engine
      file = url
      history = FlightHistory()
      frame = CineFrame()
      name = url.lastPathComponent + "  /  " + engine.count.formatted() + " puntos"
      status = "Escala 1:1 · 1920 × 1080"
      reset()
    } catch { status = error.localizedDescription }
  }
  func reset() {
    running = false
    shot = .free
    progress = 0
    frame.pose = Viewpoint()
    frame.anchor = frame.pose
    render()
  }
  func open() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [UTType(filenameExtension: "ply") ?? .data]
    if panel.runModal() == .OK, let url = panel.url { load(url) }
  }
  func destination(_ filename: String) -> URL? {
    let panel = NSSavePanel()
    panel.nameFieldStringValue = filename
    return panel.runModal() == .OK ? panel.url : nil
  }
  func build(_ url: URL, output: URL? = nil) {
    guard !busy,
      let dest = output ?? destination("Escenario-\(Int(Date().timeIntervalSince1970)).ply")
    else {
      return
    }
    running = false
    busy = true
    status = "Preparando reconstrucción…"
    Task {
      defer { busy = false }
      do {
        try await Reconstruction.build(url, to: dest) { text in
          await self.update(text)
        }
        let summary = status
        load(dest)
        if file == dest { status = summary }
      } catch { status = error.localizedDescription }
    }
  }
  func update(_ text: String) { status = text }
  func select(_ next: Shot) {
    frame.pose = current.pose
    shot = next
    if next != .free || frame.flight.mode == .off { progress = 0 }
    running = false
    seconds = next == .pan ? 22 : 6
    distance = next == .orbit ? 0.48 : 0.32
    reverse = false
    render()
  }
  func play() {
    if running {
      running = false
      return
    }
    if progress >= 1 { progress = 0 }
    started = Date().addingTimeInterval(-Double(progress * seconds))
    running = true
  }
  func tick() {
    guard running else { return }
    progress = min(1, max(0, Float(Date().timeIntervalSince(started)) / seconds))
    if progress >= 1 { running = false }
    render()
  }
  func save(_ video: Bool) {
    running = false
    guard let file, let renderer, let url = destination(video ? "Toma.mp4" : "Encuadre.png") else {
      return
    }
    if !video {
      do {
        try renderer.photo(current, to: url)
        status = "Guardado · " + url.lastPathComponent
      } catch { status = error.localizedDescription }
      return
    }
    let base = frame
    let mode = shot
    let delta = amount
    let duration = Int(seconds)
    busy = true
    status = "Exportando H.264 · 30 fps…"
    Task.detached {
      do {
        let offline = try CineRenderer(file)
        try await offline.movie(to: url, seconds: duration) { t in
          base.sample(mode, at: t, amount: delta)
        }
        await self.done("Guardado · " + url.lastPathComponent)
      } catch { await self.done(error.localizedDescription) }
    }
  }
  func done(_ text: String) {
    busy = false
    status = text
  }
}

struct CineWindow: View {
  @ObservedObject var desk: Desk
  @ObservedObject var c: CineSession
  @State private var drag: Viewpoint?
  @FocusState private var focused: Bool
  var body: some View {
    VStack(spacing: 14) {
      HStack {
        Text("PARALLAX   /   ESCENARIO 3D").font(.headline.monospaced()).tracking(1.5)
        Spacer()
        Button("Abrir PLY…") { c.open() }
        Button("Reconstruir toma completa…") {
          if let url = desk.reader?.url {
            desk.playing = false
            c.build(url)
          }
        }.disabled(desk.reader == nil || desk.frame.room != nil || desk.writer != nil)
      }.disabled(c.busy)
      Divider()
      HStack(spacing: 18) {
        VStack {
          Spacer()
          monitor
          Spacer()
          HStack {
            Text(c.name).lineLimit(1)
            Spacer()
            Text("WASD · Q/E · Arrastra para mirar").foregroundStyle(focused ? .orange : .secondary)
          }.font(.caption.monospaced())
        }
        ScrollView { controls.padding(.trailing, 6) }.frame(width: 268).disabled(
          c.image == nil || c.busy)
      }
      Divider()
      HStack {
        if c.busy { ProgressView().controlSize(.small) }
        Text(c.status).font(.callout.monospaced()).textSelection(.enabled).lineLimit(3)
        Spacer()
      }
    }.padding(18).frame(minWidth: 930, minHeight: 590).tint(.orange)
      .onReceive(Timer.publish(every: 1 / 30, on: .main, in: .common).autoconnect()) { _ in c.tick()
      }
      .onDisappear { c.running = false }
  }
  var monitor: some View {
    Color.black.aspectRatio(16 / 9, contentMode: .fit).overlay {
      if let img = c.image {
        Image(decorative: img, scale: 1).resizable().scaledToFit()
      } else {
        ContentUnavailableView(
          "Escenario 3D", systemImage: "cube.transparent",
          description: Text("Abre un PLY o selecciona una sesión RGB-D en Studio."))
      }
    }.contentShape(Rectangle()).focusable().focused($focused).focusEffectDisabled()
      .onTapGesture { focused = true }
      .onKeyPress(phases: [.down, .repeat]) { key in
        guard key.modifiers.isEmpty, ["w", "a", "s", "d", "q", "e"].contains(key.characters) else {
          return .ignored
        }
        if c.shot != .free { c.select(.free) }
        var p = c.frame.pose
        switch key.characters {
        case "w": p.eye += p.forward * 0.025
        case "s": p.eye -= p.forward * 0.025
        case "a": p.eye -= p.right * 0.025
        case "d": p.eye += p.right * 0.025
        case "q": p.eye.y -= 0.025
        default: p.eye.y += 0.025
        }
        c.frame.pose = p
        c.render()
        return .handled
      }.gesture(
        DragGesture(minimumDistance: 2).onChanged { v in
          if drag == nil {
            focused = true
            if c.shot != .free { c.select(.free) }
            drag = c.frame.pose
          }
          guard let p = drag else { return }
          c.frame.pose.yaw = p.yaw - Float(v.translation.width) * 0.004
          c.frame.pose.pitch = min(1.56, max(-1.56, p.pitch - Float(v.translation.height) * 0.004))
          c.render()
        }.onEnded { _ in drag = nil })
  }
  @State private var editingSlider = false
  func parameter<T>(_ key: WritableKeyPath<Flight, T>) -> Binding<T> {
    Binding(
      get: { c.history.value[keyPath: key] },
      set: { next in
        var settings = c.history.value
        settings[keyPath: key] = next
        c.history.set(settings, record: !editingSlider)
        editingSlider = T.self == Float.self
        c.syncFlight()
      })
  }
  func parameterSlider(
    _ label: String, _ key: WritableKeyPath<Flight, Float>, _ range: ClosedRange<Float>,
    _ unit: String
  ) -> some View {
    VStack(spacing: 1) {
      HStack {
        Text(label)
        Spacer()
        Text("\(c.history.value[keyPath:key],specifier:"%.2f") \(unit)").monospacedDigit()
          .foregroundStyle(.orange)
      }.font(.caption)
      Slider(value: parameter(key), in: range, onEditingChanged: { _ in editingSlider = false })
        .accessibilityLabel(label)
    }
  }
  var particles: some View {
    VStack(alignment: .leading, spacing: 7) {
      HStack {
        Text("PARTÍCULAS 3D").font(.caption.monospaced()).foregroundStyle(.secondary)
        Spacer()
        Button("Deshacer", systemImage: "arrow.uturn.backward") {
          c.history.undo()
          c.syncFlight()
        }.disabled(!c.history.canUndo).help("Deshacer partículas")
        Button("Rehacer", systemImage: "arrow.uturn.forward") {
          c.history.redo()
          c.syncFlight()
        }.disabled(!c.history.canRedo).help("Rehacer partículas")
      }.labelStyle(.iconOnly)
      Picker("Partículas", selection: Binding(get: { c.history.value.mode }, set: { c.preset($0) }))
      {
        ForEach(ParticleMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
      }.pickerStyle(.menu).labelsHidden().frame(maxWidth: .infinity)
      if c.history.value.mode.code >= 3 {
        Text(c.history.value.mode.hint).font(.caption).foregroundStyle(.secondary).fixedSize(
          horizontal: false, vertical: true)
      }
      if c.history.value.mode != .off {
        parameterSlider("Fuerza", \.force, 0...2, "×")
        parameterSlider("Radio", \.radius, 0.15...4, "m")
        parameterSlider("Distancia al centro", \.focus, 0.25...12, "m")
        if c.history.value.mode.code >= 3 {
          parameterSlider("Turbulencia", \.turbulence, 0...1.8, "×")
          parameterSlider("Amortiguación", \.damping, 0.55...2.2, "×")
          if c.history.value.mode == .scan {
            parameterSlider("Separación de líneas", \.spacing, 0.01...0.12, "m")
          }
        }
        HStack {
          Toggle("Invertir flujo", isOn: parameter(\.reverse))
          Button("Apuntar aquí") {
            c.frame.anchor = c.current.pose
            c.render()
          }
        }.controlSize(.small)
      }
    }
  }
  var controls: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("VISUALIZACIÓN").font(.caption.monospaced()).foregroundStyle(.secondary)
      Picker("Color", selection: $c.frame.pure) {
        Text("LiDAR puro").tag(true)
        Text("LiDAR + RGB").tag(false)
      }.labelsHidden().pickerStyle(.segmented).onChange(of: c.frame.pure) { c.render() }
      Text(
        c.frame.pure ? "Color por distancia · sin luminancia RGB" : "Color capturado en cada punto"
      ).font(.caption)
      Slider(value: $c.frame.size, in: 0.2...1.8) { Text("Punto") }.onChange(of: c.frame.size) {
        c.render()
      }
      Slider(value: $c.frame.pose.zoom, in: 0.7...3) { Text("Zoom") }.onChange(
        of: c.frame.pose.zoom
      ) { c.render() }
      Divider()
      particles
      Divider()
      Text("TOMAS CINEMATOGRÁFICAS").font(.caption.monospaced()).foregroundStyle(.secondary)
      Picker(
        "Toma",
        selection: Binding(
          get: { c.shot },
          set: {
            c.select($0)
            focused = true
          })
      ) {
        ForEach(Shot.allCases, id: \.self) { s in Text(s.rawValue).tag(s) }
      }.labelsHidden().frame(maxWidth: .infinity)
      Text(c.shot.hint).font(.callout).foregroundStyle(.secondary).fixedSize(
        horizontal: false, vertical: true)
      if c.animated {
        Slider(value: $c.seconds, in: 2...40, step: 1) { Text("\(Int(c.seconds)) s") }.disabled(
          c.running)
        if c.shot != .pan && c.shot != .free {
          Slider(value: $c.distance, in: 0.05...1, step: 0.01) {
            Text(
              c.shot == .orbit
                ? "\(Int(c.distance*57.296))°" : "\(Int((c.distance*100).rounded())) cm")
          }.onChange(of: c.distance) { c.render() }
        }
        if c.shot != .free {
          Toggle("Invertir cámara", isOn: $c.reverse).onChange(of: c.reverse) { c.render() }
        }
        HStack {
          Button(c.running ? "Pausa" : "Ver") { c.play() }
          Slider(value: $c.progress, in: 0...1, onEditingChanged: { _ in c.running = false })
            .onChange(of: c.progress) { if !c.running { c.render() } }
        }
        if c.shot != .free {
          Button("Caminar desde aquí") {
            c.select(.free)
            focused = true
          }
        }
      }
      HStack {
        Button("Vista exterior") {
          c.overview()
          focused = true
        }
        Button("Centrar cámara") {
          c.reset()
          focused = true
        }
      }
      HStack {
        Button("Foto PNG") { c.save(false) }
        Button("Toma MP4") { c.save(true) }.disabled(!c.animated)
      }
    }
  }
}
