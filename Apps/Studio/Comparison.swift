import AppKit
import CoreImage
import Parallax

enum Comparison {
  static func write(_ frame: Frame, graph: Graph, to directory: URL) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    let engine = try Engine()
    let ci = CIContext(mtlDevice: engine.device)
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let width = frame.scene < 0 ? frame.width : 1280
    let height = frame.scene < 0 ? frame.height : 720
    let target = engine.texture(width, height)
    let w = 640
    let h = height * w / width
    let boardW = 2 * w + 48
    let boardH = 3 * (h + 46) + 74
    guard
      let board = CGContext(
        data: nil, width: boardW, height: boardH, bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw Failure("Comparison buffer") }
    board.setFillColor(CGColor(red: 0.06, green: 0.065, blue: 0.08, alpha: 1))
    board.fill(CGRect(x: 0, y: 0, width: boardW, height: boardH))
    func label(_ text: String, x: Int, y: Int, size: CGFloat, color: NSColor) {
      let attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedSystemFont(ofSize: size, weight: .semibold),
        .foregroundColor: color,
      ]
      let line = CTLineCreateWithAttributedString(
        NSAttributedString(string: text, attributes: attrs))
      board.textPosition = CGPoint(x: x, y: boardH - y)
      CTLineDraw(line, board)
    }
    let orange = NSColor(srgbRed: 1, green: 0.53, blue: 0.24, alpha: 1)
    label("PARALLAX   /   STUDIO     +     RGB-D", x: 16, y: 32, size: 19, color: orange)
    label(
      frame.scene >= 0
        ? "SIMULACIÓN    /    1280×720    /    FRAME  \(frame.sequence)"
        : "FRAME  \(frame.sequence)     /     \(width)×\(height)     /     Z  \(frame.dw)×\(frame.dh)",
      x: 785, y: 32, size: 15, color: .white)
    let items: [(String, String, Effect?)] = [
      ("01-rgb", "01    RGB", .rgb),
      (
        "02-depth",
        frame.scene >= 0 ? "02    PROFUNDIDAD SINTÉTICA" : "02    PROFUNDIDAD  /  LiDAR", .depth
      ),
      ("03-valid", "03    PROFUNDIDAD VÁLIDA EN BLANCO", .valid),
      ("04-cloud", "04    POINT CLOUD  /  SOLO PROFUNDIDAD VÁLIDA", .cloud),
      ("05-fill", "05    POINT CLOUD  /  AZUL = RGB 2D SIN PROFUNDIDAD", .cloud),
      ("06-output", "06    SALIDA DEL GRAFO", nil),
    ]
    for (i, item) in items.enumerated() {
      var g = graph
      if let e = item.2 {
        g = Graph()
        g.nodes = [Node(e)]
        if e == .depth {
          g.nodes[0].a = 0.32
          g.palette = 1
        }
        if e == .cloud {
          g.nodes[0].camera = .front
          g.fillRGB = i == 4
          g.density = 10000
        }
      }
      let cmd = try engine.render(frame, graph: g, into: target, width: width)
      cmd.waitUntilCompleted()
      if let error = cmd.error { throw error }
      guard
        let img = CIImage(mtlTexture: target, options: [.colorSpace: space])?.oriented(
          .downMirrored),
        let cg = ci.createCGImage(img, from: img.extent, format: .RGBA8, colorSpace: space)
      else { throw Failure("Comparison image") }
      try ci.writePNGRepresentation(
        of: img, to: directory.appendingPathComponent(item.0 + ".png"), format: .RGBA8,
        colorSpace: space)
      let x = 16 + (i % 2) * (w + 16)
      let y = 58 + (i / 2) * (h + 46)
      label(item.1, x: x, y: y + 17, size: 15, color: .white)
      board.interpolationQuality = .high
      board.draw(cg, in: CGRect(x: x, y: boardH - y - h - 28, width: w, height: h))
    }
    guard let output = board.makeImage() else { throw Failure("Comparison board") }
    try ci.writePNGRepresentation(
      of: CIImage(cgImage: output), to: directory.appendingPathComponent("Comparacion.png"),
      format: .RGBA8, colorSpace: space)
    try JSONEncoder().encode(graph).write(
      to: directory.appendingPathComponent("Preset.json"), options: .atomic)
  }
}
extension Desk {
  func compare() {
    let save = NSSavePanel()
    save.nameFieldStringValue = "RGB-D-\(frame.sequence)"
    guard save.runModal() == .OK, let url = save.url else { return }
    let source = frame
    let preset = graph
    busy = true
    Task.detached {
      do {
        try Comparison.write(source, graph: preset, to: url)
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
