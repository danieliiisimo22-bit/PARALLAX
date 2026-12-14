import AVFoundation
import Parallax
import SwiftUI

@main struct Studio: App {
  @StateObject var desk = Desk()
  @StateObject var cine = CineSession()
  var body: some Scene {
    Window("PARALLAX   /   Studio", id: "studio") {
      Console(cine: cine, d: desk).preferredColorScheme(.dark)
    }
    .defaultSize(width: 1280, height: 800)
    Window("PARALLAX   /   Node Editor", id: "nodes") {
      NodeEditor(d: desk).preferredColorScheme(.dark)
    }.defaultSize(width: 1060, height: 640)
    Window("PARALLAX   /   Escenario 3D", id: "cine") {
      CineWindow(desk: desk, c: cine).preferredColorScheme(.dark)
    }.defaultSize(width: 1240, height: 720)
    Window("Clean Output", id: "output") { Screen(d: desk, clean: true) }.defaultSize(
      width: 960, height: 540)
  }
}
struct Screen: View {
  @ObservedObject var d: Desk
  var clean = false
  @State private var dragStart: Node?
  @FocusState private var walking: Bool
  private var canWalk: Bool {
    !clean && d.graph.nodes[d.selected].effect == .cloud
      && d.graph.nodes[d.selected].camera == .walk
  }
  private func move(_ key: KeyPress) -> KeyPress.Result {
    guard canWalk, key.modifiers.isEmpty else { return .ignored }
    let distance = 0.025
    switch key.characters {
    case "w": d.graph.nodes[d.selected].step(right: 0, forward: distance)
    case "s": d.graph.nodes[d.selected].step(right: 0, forward: -distance)
    case "a": d.graph.nodes[d.selected].step(right: -distance, forward: 0)
    case "d": d.graph.nodes[d.selected].step(right: distance, forward: 0)
    default: return .ignored
    }
    return .handled
  }
  var body: some View {
    Monitor(frame: d.frame, graph: d.graph, width: d.width) { ms, err in
      if !clean { d.metric(ms, err) }
    }.aspectRatio(d.aspect, contentMode: .fit).frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(.black)
      .contentShape(Rectangle())
      .focusable(canWalk)
      .focused($walking)
      .onTapGesture { if canWalk { walking = true } }
      .onKeyPress(phases: [.down, .repeat], action: move)
      .gesture(
        DragGesture(minimumDistance: 2).onChanged { event in
          let i = d.selected
          let n = d.graph.nodes[i]
          guard !clean, n.effect == .cloud, n.camera == .walk || (n.camera ?? .orbit) == .orbit
          else { return }
          if dragStart == nil {
            dragStart = n
            if canWalk { walking = true }
          }
          guard let base = dragStart, base.id == n.id else { return }
          let angle = base.a + event.translation.width / (n.camera == .walk ? -1300 : 600)
          let yaw = n.camera == .walk ? angle - floor(angle) : min(1, max(0, angle))
          let tilt = min(1, max(-1, (base.elevation ?? 0) - event.translation.height / 300))
          if base == n {
            d.edit {
              $0.nodes[i].a = yaw
              $0.nodes[i].elevation = tilt
            }
          } else {
            d.graph.nodes[i].a = yaw
            d.graph.nodes[i].elevation = tilt
          }
        }.onEnded { _ in dragStart = nil })
  }
}
struct Console: View {
  let cine: CineSession
  @ObservedObject var d: Desk
  @Environment(\.openWindow) var openWindow
  @State var left = true
  @State var right = true
  func edit(_ change: (inout Graph) -> Void) { d.edit(change) }
  func heading(_ s: String) -> some View {
    Text(s.uppercased()).font(.system(size: 10, weight: .bold, design: .monospaced)).tracking(1.7)
      .foregroundStyle(.secondary)
  }
  var top: some View {
    HStack(spacing: 14) {
      Image(systemName: "line.3.crossed.swirl.circle.fill").font(.title).foregroundStyle(signal)
      Text("PARALLAX").font(.headline).tracking(3)
      Divider()
      Button {
        left.toggle()
      } label: {
        Image(systemName: "sidebar.left")
      }
      Button("Open", systemImage: "folder", action: d.open).disabled(d.writer != nil)
      Button("Escenario 3D", systemImage: "cube.transparent") { openWindow(id: "cine") }
        .onAppear {
          if let i = CommandLine.arguments.firstIndex(of: "--reconstruct"),
            i + 1 < CommandLine.arguments.count, let url = d.reader?.url
          {
            openWindow(id: "cine")
            cine.build(url, output: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
          } else if let i = CommandLine.arguments.firstIndex(of: "--cloud"),
            i + 1 < CommandLine.arguments.count
          {
            cine.load(URL(fileURLWithPath: CommandLine.arguments[i + 1]))
            openWindow(id: "cine")
          }
        }
      if let r = d.reader {
        Button("Save edit") { d.attempt { try r.save(d.graph, markers: d.markers) } }
      }
      Spacer()
      Text(d.reader?.url.lastPathComponent ?? (d.scene < 0 ? "CAPTURE" : "SYNTH   /   30 Hz")).font(
        .caption.monospaced()
      ).lineLimit(1)
      Spacer()
      Menu(d.busy ? "Rendering…" : "Export") {
        Button("Comparación RGB-D · PNG", action: d.compare)
        Button("PLY · Camera space", action: d.cloud)
        Button("PNG · Output") { d.export(sequence: false, original: false) }
        Button("PNG · RGB") { d.export(sequence: false, original: true) }
        if d.reader != nil {
          if d.frame.room != nil {
            Button("Recorrido 3D · 12 s") {
              d.export(sequence: true, original: false, movie: .h264, tour: true)
            }
          }
          Button("Range · H.264") { d.export(sequence: true, original: false, movie: .h264) }
          Button("Range · HEVC") { d.export(sequence: true, original: false, movie: .hevc) }
          Button("Range · ProRes 422") {
            d.export(sequence: true, original: false, movie: .proRes422)
          }
          Button("Range · RGB H.264") { d.export(sequence: true, original: true, movie: .h264) }
          Button("Range · PNG sequence") { d.export(sequence: true, original: false) }
          Button("Range · RGB sequence") { d.export(sequence: true, original: true) }
        }
      }.disabled(d.busy).fixedSize()
      Button {
        openWindow(id: "output")
      } label: {
        Image(systemName: "rectangle.on.rectangle")
      }.help("Clean Output")
      Button {
        right.toggle()
      } label: {
        Image(systemName: "sidebar.right")
      }
      Button(action: d.record) {
        Label(
          d.writer == nil ? "REC" : "STOP",
          systemImage: d.writer == nil ? "circle.fill" : "stop.fill"
        ).foregroundStyle(.red)
      }.disabled(d.reader != nil || (d.scene < 0 && !d.live))
    }.padding(.horizontal).frame(height: 46)
  }
  var library: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 10) {
        heading("01   Source")
        Picker(
          "", selection: Binding(get: { d.reader == nil ? d.scene : 3 }, set: { d.simulation($0) })
        ) {
          Text("Figure").tag(0)
          Text("Orbits").tag(1)
          Text("Depth plane").tag(2)
          Text("iPhone").tag(-1)
          if d.reader != nil { Text("Session").tag(3) }
        }.labelsHidden().disabled(d.writer != nil)
        if d.scene == -1 && d.reader == nil {
          Text(d.state).foregroundStyle(signal)
          if !d.ip.isEmpty {
            Text("IP del Mac · TCP 47192").font(.caption)
            if d.ips.count > 1 {
              Picker("IP", selection: $d.ip) { ForEach(d.ips, id: \.self) { Text(verbatim: $0) } }
                .labelsHidden()
            } else {
              Text(verbatim: d.ip).font(.body.monospaced()).textSelection(.enabled)
            }
          }
          if d.state == "Listening" {
            DisclosureGroup("Conexión manual") {
              Text(verbatim: d.key).font(.system(size: 11, design: .monospaced)).textSelection(
                .enabled)
              Button("Copiar clave") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(d.key, forType: .string)
              }
            }
          }
          Text(d.telemetry).font(.caption.monospaced())
          Text(d.delay).font(.caption.monospaced())
          if d.live, d.frame.scene == -1, let z = d.frame.depthTime {
            Text("RGB \(d.frame.width)×\(d.frame.height)  Z \(d.frame.dw)×\(d.frame.dh)")
              .font(.caption.monospaced())
            Text(String(format: "Δ Z−RGB  %+.2f ms", (z - d.frame.time) * 1000))
              .font(.caption.monospaced()).foregroundStyle(
                abs(z - d.frame.time) > 0.016 ? signal : Color.mint)
          }
        }
        Divider()
        heading("02   Efecto")
        ForEach([Effect.cloud, .rgb, .depth, .valid]) { e in
          if e == .rgb { heading("03   Diagnóstico") }
          let active = d.graph.nodes[d.selected].effect == e
          Button {
            edit { $0.replace(d.selected, with: e) }
          } label: {
            HStack {
              Image(systemName: e.icon).frame(width: 20)
              Text(e.rawValue).lineLimit(1)
              Spacer()
            }.padding(7).background(
              active ? signal.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 5)
            )
            .foregroundStyle(active ? signal : .primary).contentShape(Rectangle())
          }.buttonStyle(.plain)
        }
        Divider()
        heading("04   Presets")
        HStack {
          Button("Import") { d.preset(false) }
          Button("Save JSON") { d.preset(true) }
        }
      }.padding(13)
    }.frame(minWidth: 195, idealWidth: 205, maxWidth: 248)
  }
  func stopColor(_ k: Int) -> Binding<Color> {
    Binding(
      get: {
        let v = (d.graph.stops ?? Graph.defaultStops)[k]
        return Color(.sRGB, red: Double(v.x), green: Double(v.y), blue: Double(v.z))
      },
      set: { value in
        guard let c = NSColor(value).usingColorSpace(.sRGB) else { return }
        var stops = d.graph.stops ?? Graph.defaultStops
        stops[k] = SIMD3(Float(c.redComponent), Float(c.greenComponent), Float(c.blueComponent))
        edit { $0.stops = stops }
      })
  }
  func cameraSlider(
    _ label: String, _ key: WritableKeyPath<Node, Double?>, _ initial: Double,
    _ range: ClosedRange<Double>
  ) -> some View {
    let v = Binding<Double>(
      get: { d.graph.nodes[d.selected][keyPath: key] ?? initial },
      set: { d.graph.nodes[d.selected][keyPath: key] = $0 })
    return VStack {
      HStack {
        Text(label)
        Spacer()
        Text(v.wrappedValue, format: .number.precision(.fractionLength(2))).monospacedDigit()
          .foregroundStyle(signal)
      }
      Slider(value: v, in: range)
    }
  }
  func layerControls(_ i: Int) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      heading("Distancia por tramo · ×")
      HStack {
        Button("Acercar fondo") {
          edit {
            $0.nodes[i].nearScale = 1.35
            $0.nodes[i].midScale = 0.55
            $0.nodes[i].farScale = 0.32
          }
        }
        Button("1:1") {
          edit {
            $0.nodes[i].nearScale = nil
            $0.nodes[i].midScale = nil
            $0.nodes[i].farScale = nil
          }
        }
      }
      cameraSlider("Cerca · 0–45 cm", \.nearScale, 1, 0.2...2)
      cameraSlider("Medio · 45–100 cm", \.midScale, 1, 0.2...2)
      cameraSlider("Fondo · desde 1 m", \.farScale, 1, 0.2...2)
      Divider()
      Toggle(
        "Barrido de luz",
        isOn: Binding(
          get: { d.graph.nodes[d.selected].sweep != nil },
          set: { on in edit { $0.nodes[i].sweep = on ? 0.48 : nil } }))
      if d.graph.nodes[i].sweep != nil { cameraSlider("Posición", \.sweep, 0.48, 0...1) }
    }
  }
  var inspector: some View {
    let i = d.selected
    let e = d.graph.nodes[i].effect
    return ScrollView {
      VStack(alignment: .leading, spacing: 17) {
        heading("Inspector   /   0\(i+1)")
        Text(e.rawValue).font(.title3.bold())
        Toggle(
          "Enabled",
          isOn: Binding(
            get: { d.graph.nodes.indices.contains(i) && d.graph.nodes[i].enabled },
            set: { if d.graph.nodes.indices.contains(i) { d.graph.nodes[i].enabled = $0 } })
        ).toggleStyle(.switch)
        let mode = d.graph.nodes[i].camera ?? .orbit
        if e == .cloud {
          Picker(
            "Vista",
            selection: Binding(
              get: { mode },
              set: { m in
                edit {
                  $0.nodes[i].view(m)
                }
              })
          ) {
            ForEach(CloudView.allCases, id: \.self) { Text($0.title).tag($0) }
          }
          if let info = d.frame.roomInfo {
            Text(info).font(.caption.monospaced()).foregroundStyle(.secondary)
          } else if d.reader != nil && d.frame.scene < 0 {
            Button("Reconstruir escenario 3D…") {
              if let url = d.reader?.url {
                d.playing = false
                openWindow(id: "cine")
                cine.build(url)
              }
            }.disabled(d.busy || cine.busy)
            Button("Acumular In → Out…") { d.makeRoom() }.disabled(d.busy)
          }
          if mode == .walk {
            Text("Haz clic en la imagen y usa W A S D. Arrastra para mirar. Distancias en metros.")
              .font(.caption)
            cameraSlider("Avanzar", \.advance, 0, -2...5)
            cameraSlider("Lateral", \.lateral, 0, -3...3)
            cameraSlider("Altura", \.heightOffset, 0, -2...2)
            cameraSlider("Inclinación", \.elevation, 0, -1...1)
          }
          if mode == .orbit {
            Text("Arrastra sobre la imagen para girar y elevar la cámara.").font(.caption)
              .foregroundStyle(.secondary)
          }
        }
        ForEach(Array(e.controls.enumerated()), id: \.offset) { j, name in
          if e != .cloud || mode == .orbit || mode == .walk || j != 0 {
            let value = Binding<Double>(
              get: {
                guard d.graph.nodes.indices.contains(i) else { return 0 }
                return j == 0 ? d.graph.nodes[i].a : d.graph.nodes[i].b
              },
              set: { x in
                guard d.graph.nodes.indices.contains(i) else { return }
                if j == 0 { d.graph.nodes[i].a = x } else { d.graph.nodes[i].b = x }
              })
            VStack {
              HStack {
                Text(name)
                Spacer()
                Text(value.wrappedValue, format: .number.precision(.fractionLength(2)))
                  .monospacedDigit().foregroundStyle(signal)
              }
              Slider(value: value)
            }
          }
        }
        if e == .cloud && mode != .front {
          if mode == .orbit {
            cameraSlider("Inclinación", \.elevation, 0, -1...1)
            cameraSlider("Centro · m", \.pivot, 0.65, 0.25...3)
          }
          cameraSlider("Zoom", \.zoom, 1, 0.4...2)
          Button("Centrar cámara") {
            edit {
              $0.nodes[i].a = 0.5
              $0.nodes[i].elevation = nil
              $0.nodes[i].zoom = nil
              $0.nodes[i].pivot = nil
              $0.nodes[i].lateral = nil
              $0.nodes[i].heightOffset = nil
              $0.nodes[i].advance = nil
            }
          }
        }
        if e == .cloud && mode != .front { layerControls(i) }
        if [.depth, .cloud].contains(e) {
          Picker("Palette", selection: $d.graph.palette) {
            ForEach(0..<5) {
              Text(["Ember", "Arctic", "Silver", "Cinema", "Personalizada"][$0]).tag($0)
            }
          }
        }
        if [.depth, .cloud].contains(e) && d.graph.palette == 4 {
          HStack {
            ForEach(0..<3) { k in
              VStack {
                ColorPicker("Color", selection: stopColor(k), supportsOpacity: false).labelsHidden()
                Text(["Fondo", "Medio", "Cerca"][k]).font(.caption)
              }
            }
          }
        }
        if e == .cloud {
          if mode == .front {
            Toggle(
              "RGB sin LiDAR · azul 2D",
              isOn: Binding(
                get: { d.graph.fillRGB ?? true }, set: { flag in edit { $0.fillRGB = flag } })
            )
            .help(
              "Los puntos azules muestran imagen de cámara sin profundidad. Se excluyen del PLY.")

          }
          Picker("Points", selection: $d.graph.density) {
            ForEach([10000, 25000, 100000, 500000, 1_000_000], id: \.self) {
              Text($0.formatted()).tag($0)
            }
          }
        }
        if !e.controls.isEmpty {
          DisclosureGroup("Audio → " + e.controls[0]) {
            Slider(
              value: Binding(
                get: { d.graph.nodes.indices.contains(i) ? d.graph.nodes[i].audioGain ?? 0 : 0 },
                set: { if d.graph.nodes.indices.contains(i) { d.graph.nodes[i].audioGain = $0 } }),
              in: 0...4)
            Text("Mic RMS × " + String(format: "%.1f", d.graph.nodes[i].audioGain ?? 0)).font(
              .caption)
          }
        }
        Button("Reset effect") { edit { $0.replace(i, with: e) } }
        Divider()
        heading("Preview")
        Picker("", selection: $d.quality) {
          Text("Efficiency").tag(0)
          Text("Balanced").tag(1)
          Text("Ultra").tag(2)
        }.labelsHidden()
        Text("SDR   /   CAMERA SPACE").font(.caption.monospaced()).foregroundStyle(.secondary)
      }.padding()
    }.frame(minWidth: 203, idealWidth: 226, maxWidth: 270)
  }
  var graph: some View {
    VStack(alignment: .leading) {
      HStack {
        Button("Nodes", systemImage: "point.3.connected.trianglepath.dotted") {
          openWindow(id: "nodes")
        }
        Spacer()
        Button("Undo", action: d.undo).disabled(d.history.isEmpty)
        Button("Redo", action: d.redo).disabled(d.future.isEmpty)
        if !d.graph.routed {
          Button {
            let i = d.selected
            edit { $0.nodes.swapAt(i, i - 1) }
            d.selected -= 1
          } label: {
            Image(systemName: "arrow.left")
          }.disabled(d.selected == 0)
          Button {
            let i = d.selected
            edit { $0.nodes.swapAt(i, i + 1) }
            d.selected += 1
          } label: {
            if !d.graph.routed { Image(systemName: "arrow.right") }
          }.disabled(d.selected + 1 >= d.graph.nodes.count)
        }
        Button("Duplicate", action: d.duplicate).disabled(d.graph.nodes.count >= 8)
        Button("−", action: d.remove).disabled(d.graph.nodes.count == 1)
      }
      ScrollView(.horizontal) {
        HStack {
          Text(d.graph.routed ? "GRAPH" : "RGB + Z").font(.caption.monospaced())
          ForEach(Array(d.graph.nodes.enumerated()), id: \.element.id) { i, n in
            if !d.graph.routed { Image(systemName: "chevron.right").foregroundStyle(.secondary) }
            Button {
              d.selected = i
            } label: {
              Label(n.effect.rawValue, systemImage: n.effect.icon).padding(10).background(
                Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 5)
              ).overlay(RoundedRectangle(cornerRadius: 5).stroke(i == d.selected ? signal : .clear))
                .opacity(n.enabled ? 1 : 0.4)
            }.buttonStyle(.plain).padding(2)
          }
          if !d.graph.routed { Image(systemName: "arrow.right") }
          if d.graph.routed {
            Text(
              "OUT · "
                + (d.graph.nodes.first(where: { .node($0.id) == d.graph.sink })?.effect.rawValue
                  ?? "RGB")
            ).font(.caption.monospaced())
          } else {
            Text("OUT").font(.caption.monospaced())
          }
        }
      }
    }.padding(12)
  }
  var timeline: some View {
    HStack {
      if let r = d.reader {
        Button {
          d.playing = false
          d.seek(d.cursor - 1)
        } label: {
          Image(systemName: "backward.frame")
        }
        Button {
          d.playing = false
          d.seek(d.cursor + 1)
        } label: {
          Image(systemName: "forward.frame")
        }
        Slider(
          value: Binding(
            get: { Double(d.cursor) },
            set: {
              d.playing = false
              d.seek(Int($0))
            }), in: 0...Double(max(1, r.times.count - 1)), step: 1)
        Button("In \(d.start)") { d.start = min(d.cursor, d.end) }
        Button("Out \(d.end)") { d.end = max(d.cursor, d.start) }
        Menu("Marks") {
          Button("Add") { d.markers.append(d.cursor) }
          ForEach(d.markers.indices, id: \.self) { j in
            Button("#\(d.markers[j])") {
              d.playing = false
              d.seek(d.markers[j])
            }
          }
        }.fixedSize()
      }
      Button {
        d.playing.toggle()
      } label: {
        Image(systemName: d.playing ? "pause.fill" : "play.fill")
      }.keyboardShortcut(.space, modifiers: []).disabled(
        d.writer != nil || (d.reader == nil && d.scene < 0))
      Text(
        String(
          format: "%06d", d.reader == nil ? Int(truncatingIfNeeded: d.frame.sequence) : d.cursor)
      ).monospacedDigit()
      Spacer(minLength: 0)
    }.padding(.horizontal)
  }
  var body: some View {
    VStack(spacing: 0) {
      top
        #if PLX_PROBE
          .onAppear {
            if ProcessInfo.processInfo.environment["PLX_TOKEN"] != nil {
              NSApp.activate(ignoringOtherApps: true)
              openWindow(id: "nodes")
            }
          }
        #endif
      Divider()
      HSplitView {
        if left { library }
        VStack(spacing: 6) {
          if d.scene == -1 && d.reader == nil && !d.live {
            InviteView(d: d)
          } else {
            Screen(d: d)
          }
          timeline
          Divider()
          graph
        }.frame(minWidth: 460)
        if right { inspector }
      }
      Divider()
      HStack {
        Circle().fill(d.writer == nil ? Color.mint : .red).frame(width: 7, height: 7)
        Text(
          d.writer != nil
            ? "RECORDING" : (d.reader != nil ? "PLAYBACK" : (d.scene < 0 ? "INPUT" : "SIMULATION")))
        Spacer()
        Text(
          "\(d.width) PX    /    "
            + String(format: "%.1f FPS    /    GPU %.2f ms", d.playing ? d.fps : 0, d.gpu))
      }.font(.caption.monospaced()).padding(9)
    }.frame(minWidth: 920, minHeight: 600).background(Color(white: 0.105)).tint(signal)
      .alert(
        "PARALLAX", isPresented: Binding(get: { !d.message.isEmpty }, set: { _ in d.message = "" })
      ) {
        Button("OK") {}
      } message: {
        Text(d.message)
      }
  }
}
