import AVFoundation
import Network
import Parallax
import SwiftUI
import VisionKit

@MainActor final class Remote: ObservableObject {
  let link = Link()
  let camera = Camera()
  @Published var endpoints = [NWEndpoint]()
  @Published var selected: NWEndpoint?
  @Published var host = ""
  @Published var key = ""
  @Published var connection = "Offline"
  @Published var pairing = false
  @Published var running = false
  @Published var mic = false
  @Published var simulated = false
  @Published var profile = Profile.balanced
  @Published var preview = Frame(0)
  @Published var graph = Graph()
  @Published var format = ""
  @Published var details = ""
  @Published var fps = 0.0
  @Published var error = ""
  @Published var focus = false
  @Published var exposure = false
  @Published var canFocus = false
  @Published var canExpose = false
  var timer: Timer?
  var count = 0
  var last = CACurrentMediaTime()
  init() {
    link.status = { [weak self] in self?.connection = $0 }
    link.discovered = { [weak self] list in self?.endpoints = list }
    link.metrics = { [weak self] ms, rate, drops in
      self?.details = String(format: "%.2f Mb/s · RTT %.1f ms · %d drops", rate, ms, drops)
    }
    camera.configured = { text, ae, af in
      DispatchQueue.main.async {
        #if PLX_PROBE
          print("PLX camera", text)
        #endif
        self.format = text
        self.canFocus = af
        self.canExpose = ae
      }
    }
    camera.result = { [link] output in
      if case .success(let frame) = output { link.send(frame) }
      DispatchQueue.main.async {
        guard self.running, !self.simulated else { return }
        switch output {
        case .success(let f): self.accept(f)
        case .failure(let err):
          self.stop()
          self.error = err.localizedDescription
          #if PLX_PROBE
            print("PLX failure", self.error)
          #endif
        }
      }
    }
    link.browse()
    #if PLX_PROBE
      link.status = { [weak self] status in
        self?.connection = status
        print("PLX connection", status)
      }
    #endif
  }
  func accept(_ f: Frame) {
    if simulated && pairing { link.send(f) }
    if !pairing || count % 3 == 0 { preview = f }
    count += 1
    let now = CACurrentMediaTime()
    if now - last >= 1 {
      #if PLX_PROBE
        print("PLX camera frames", count, details)
      #endif
      fps = Double(count) / (now - last)
      count = 0
      last = now
    }
  }
  func pair() {
    if pairing {
      link.stop()
      pairing = false
      details = ""
      return
    }
    var endpoint = selected
    if endpoint == nil {
      host = Invitation.normalize(host)
      guard let ip = Invitation.address(host) else {
        error = "Introduce una IPv4 local, por ejemplo 192.168.1.20."
        return
      }
      endpoint = .hostPort(host: .ipv4(ip), port: Link.port)
    }
    key = key.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let endpoint, Data(base64Encoded: key)?.count == 18 else {
      error = "Check the pairing key"
      return
    }
    link.connect(endpoint, key: key)
    pairing = true
  }
  func stop() {
    timer?.invalidate()
    camera.stop()
    running = false
    canFocus = false
    canExpose = false
    focus = false
    exposure = false
    fps = 0
    format = ""
  }
  func start() {
    running = true
    count = 0
    last = CACurrentMediaTime()
    if simulated {
      timer = Timer.scheduledTimer(withTimeInterval: 1 / 30, repeats: true) { [weak self] _ in
        Task { @MainActor in
          guard let self, self.running else { return }
          self.accept(Frame(self.preview.sequence + 1))
        }
      }
    } else {
      camera.start(profile, microphone: mic)
    }
  }
}
@main struct CaptureApp: App {
  @StateObject var r = Remote()
  @State private var scanning = false
  @State private var manual = false
  @FocusState private var editing: Bool
  func scan() {
    Task { @MainActor in
      guard DataScannerViewController.isSupported, await AVCaptureDevice.requestAccess(for: .video),
        DataScannerViewController.isAvailable
      else {
        r.error = "Activa la cámara en Ajustes o usa la conexión manual."
        return
      }
      scanning = true
    }
  }
  var connectionPanel: some View {
    VStack(spacing: 8) {
      if r.pairing {
        Text(r.connection).font(.caption).foregroundStyle(signal)
        if r.selected == nil { Text(verbatim: r.host).font(.caption.monospaced()) }
        Button(r.connection == "Connected" ? "Desconectar" : "Cancelar y editar") { r.pair() }
      } else {
        if !r.running {
          Button(action: scan) {
            Label("Escanear QR", systemImage: "qrcode.viewfinder").frame(maxWidth: .infinity)
          }
          .buttonStyle(.borderedProminent)
        } else {
          Text("Detén la captura para escanear el QR").font(.caption)
        }
        DisclosureGroup("Conexión manual", isExpanded: $manual) {
          Picker("Studio", selection: $r.selected) {
            Text("IP manual").tag(NWEndpoint?.none)
            ForEach(r.endpoints, id: \.self) { e in
              Text(String(describing: e)).tag(Optional(e))
            }
          }
          if r.selected == nil {
            TextField(
              "IP del Mac",
              text: Binding(get: { r.host }, set: { r.host = Invitation.normalize($0) })
            )
            .keyboardType(.numbersAndPunctuation).autocorrectionDisabled().focused($editing)
          }
          SecureField("Clave de Studio", text: $r.key).textInputAutocapitalization(.never)
            .autocorrectionDisabled().focused($editing).onSubmit {
              editing = false
              r.pair()
            }
          Button("Conectar") {
            editing = false
            r.pair()
          }.buttonStyle(.bordered)
        }.textFieldStyle(.roundedBorder)
      }
    }
  }
  @Environment(\.scenePhase) var phase
  var body: some Scene {
    WindowGroup {
      HStack {
        VStack {
          HStack {
            Text("PARALLAX").tracking(3).bold()
            Spacer()
            Text(r.connection).foregroundStyle(signal)
          }
          if r.running && (r.simulated || r.preview.scene < 0) {
            Monitor(frame: r.preview, graph: r.graph, width: 640) { _, e in
              if let e {
                r.stop()
                r.error = e
              }
            }
            .aspectRatio(
              r.preview.scene < 0 ? Double(r.preview.width) / Double(r.preview.height) : 16.0 / 9,
              contentMode: .fit)
          } else {
            Spacer()
            Image(systemName: "viewfinder").font(.largeTitle)
            Spacer()
          }
          Text(
            r.format + "   " + String(format: "%.1f FPS", r.fps) + "   "
              + ["Nominal", "Fair", "Serious", "Critical"][
                min(3, ProcessInfo.processInfo.thermalState.rawValue)]
          ).font(.caption.monospaced())
          Text(r.details).font(.caption.monospaced())
        }
        ScrollView {
          VStack(spacing: 9) {
            connectionPanel
            Divider()
            Toggle("Simulation", isOn: $r.simulated).disabled(r.running)
            if !r.simulated {
              Toggle("Mic", isOn: $r.mic).disabled(r.running)
              Picker("Profile", selection: $r.profile) {
                ForEach(Profile.allCases, id: \.self) { Text($0.rawValue) }
              }.disabled(r.running)
            }
            Picker(
              "Monitor",
              selection: Binding(
                get: { r.graph.nodes[0].effect }, set: { r.graph.nodes = [Node($0)] })
            ) {
              ForEach(Effect.allCases) { Text($0.rawValue).tag($0) }
            }
            if r.graph.nodes[0].effect == .cloud {
              Picker(
                "Vista",
                selection: Binding(
                  get: { r.graph.nodes[0].camera ?? .orbit }, set: { r.graph.nodes[0].view($0) })
              ) {
                ForEach(CloudView.allCases, id: \.self) { Text($0.title).tag($0) }
              }
              if (r.graph.nodes[0].camera ?? .orbit) == .orbit {
                Slider(value: $r.graph.nodes[0].a)
              }
              if r.graph.nodes[0].camera == .front {
                Toggle(
                  "RGB sin LiDAR · azul 2D",
                  isOn: Binding(get: { r.graph.fillRGB ?? true }, set: { r.graph.fillRGB = $0 }))
              }
            }
            HStack {
              if r.canExpose {
                Toggle("AE lock", isOn: $r.exposure).onChange(of: r.exposure) {
                  r.camera.lock(r.exposure, r.focus)
                }
              }
              if r.canFocus {
                Toggle("AF lock", isOn: $r.focus).onChange(of: r.focus) {
                  r.camera.lock(r.exposure, r.focus)
                }
              }
            }.toggleStyle(.button)
            Button(r.running ? "Stop capture" : "Start capture") {
              if r.running { r.stop() } else { r.start() }
            }.buttonStyle(.borderedProminent)
            Divider()
          }.padding(8)
        }.scrollDismissesKeyboard(.interactively).frame(width: 265)
      }.padding().background(.black).tint(signal).preferredColorScheme(.dark)
        .fullScreenCover(isPresented: $scanning) {
          ZStack(alignment: .top) {
            ScanView { invite in
              scanning = false
              guard let invite else {
                r.error = "Escáner no disponible. Prueba la conexión manual."
                return
              }
              r.selected = nil
              r.host = invite.host
              r.key = invite.token
              r.pair()
            }.ignoresSafeArea()
            HStack {
              Text("Apunta al QR de PARALLAX Studio")
              Spacer()
              Button("Cancelar") { scanning = false }
            }.padding().background(.ultraThinMaterial)
          }
        }
        #if PLX_PROBE
          .task {
            let env = ProcessInfo.processInfo.environment
            guard let host = env["PLX_HOST"], let key = env["PLX_TOKEN"], !r.pairing else { return }
            r.host = host
            r.key = key
            r.pair()
            guard r.pairing else { return }
            r.start()
            try? await Task.sleep(for: .seconds(45))
            r.stop()
            if r.pairing { r.pair() }
            r.key = ""
            print("PLX finished")
          }
        #endif
        .onChange(of: phase) {
          if phase == .background {
            r.stop()
            if r.pairing { r.pair() }
          }
        }
        .alert(
          "Capture", isPresented: Binding(get: { !r.error.isEmpty }, set: { _ in r.error = "" })
        ) {
          Button("OK") {}
        } message: {
          Text(r.error)
        }
    }
  }
}
