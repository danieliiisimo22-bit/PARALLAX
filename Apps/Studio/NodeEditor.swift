import Parallax
import SwiftUI

struct NodeEditor: View {
  @ObservedObject var d: Desk
  @State private var source: Feed?
  @State private var notice = ""
  @State private var zoom: CGFloat = 1
  @State private var offset = CGSize.zero
  @GestureState private var pan = CGSize.zero
  @State private var moving: UUID?
  @State private var displacement = CGSize.zero
  private let cyan = Color(red: 0.26, green: 0.81, blue: 0.82)
  private let card: CGFloat = 184
  private var selection: Node { d.graph.nodes[d.selected] }
  private func position(_ i: Int) -> CGPoint {
    let n = d.graph.nodes[i]
    var p = n.location ?? CGPoint(x: 190 + CGFloat(i % 3) * 223, y: 88 + CGFloat(i / 3) * 149)
    if moving == n.id {
      p.x += displacement.width
      p.y += displacement.height
    }
    return p
  }
  private var out: CGPoint {
    CGPoint(
      x: max(490, (d.graph.nodes.indices.map { position($0).x }.max() ?? 0) + card + 56), y: 137)
  }
  private func start(_ f: Feed) -> CGPoint {
    guard let id = f.id, let i = d.graph.nodes.firstIndex(where: { $0.id == id }) else {
      return CGPoint(x: 134, y: 137)
    }
    let p = position(i)
    return CGPoint(x: p.x + card, y: p.y + 49)
  }
  private func choose(_ f: Feed) {
    source = source == f ? nil : f
    notice = ""
  }
  private func wire(_ inlet: Inlet) {
    guard let source else {
      notice = "Select an output on the right side of a node first."
      return
    }
    do {
      try d.edit { try $0.connect(source, to: inlet) }
      self.source = nil
      notice = ""
    } catch { notice = error.localizedDescription }
  }
  private func port(
    _ name: String, _ color: Color, _ on: Bool = false, _ action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      ZStack {
        Circle().fill(Color(white: 0.085)).frame(width: 18, height: 18)
        Circle().stroke(color, lineWidth: on ? 4 : 2).frame(
          width: on ? 15 : 11, height: on ? 15 : 11)
        if on { Circle().fill(color).frame(width: 6, height: 6) }
      }.frame(width: 26, height: 26).contentShape(Rectangle())
    }.buttonStyle(.plain).accessibilityLabel(name).help(name)
  }
  private func tile(_ i: Int) -> some View {
    let n = d.graph.nodes[i]
    let p = position(i)
    let active = i == d.selected
    let isOutput = d.graph.sink == .node(n.id)
    return ZStack(alignment: .topLeading) {
      RoundedRectangle(cornerRadius: 9).fill(Color(white: 0.14))
        .overlay(
          RoundedRectangle(cornerRadius: 9).stroke(
            active ? signal : Color.white.opacity(0.2), lineWidth: active ? 2 : 1)
        )
        .shadow(color: .black.opacity(0.4), radius: 6, y: 3)
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          Text(String(format: "%02d", i + 1)).foregroundStyle(signal)
          Image(systemName: n.effect.icon)
          Spacer()
          Text(isOutput ? "OUT" : (n.enabled ? "FX" : "BYPASS")).foregroundStyle(
            isOutput ? Color.mint : .secondary)
        }.font(.caption.monospaced())
        Text(n.effect.rawValue).font(.system(size: 12, weight: .semibold)).lineLimit(1)
          .minimumScaleFactor(0.8)
        HStack {
          Text(n.layer == nil ? "+ MIX" : "MIX " + String(Int((n.mix ?? 0.5) * 100)) + "%")
            .foregroundStyle(cyan)
          Spacer()
          Text("RGB").foregroundStyle(signal)
        }.font(.caption2.monospaced())
      }.padding(.horizontal, 18).frame(width: card, height: 98).opacity(n.enabled ? 1 : 0.5)
        .contentShape(Rectangle()).onTapGesture { d.selected = i }
        .gesture(
          DragGesture(minimumDistance: 3, coordinateSpace: .global).onChanged { event in
            moving = n.id
            d.selected = i
            displacement = CGSize(
              width: event.translation.width / zoom, height: event.translation.height / zoom)
          }.onEnded { _ in
            let point = position(i)
            moving = nil
            displacement = .zero
            d.edit { $0.nodes[i].location = point }
          })
      port("Color input \(i+1)", signal) { wire(.color(n.id)) }.position(x: 0, y: 42)
      port("Mix input \(i+1)", cyan, n.layer != nil) { wire(.layer(n.id)) }.position(x: 0, y: 74)
      port("Color output \(i+1)", signal, source == .node(n.id)) { choose(.node(n.id)) }.position(
        x: card, y: 49)
    }.frame(width: card, height: 98).offset(x: p.x, y: p.y)
  }
  private var canvas: some View {
    ZStack(alignment: .topLeading) {
      Canvas { context, size in
        let gap = 22 * zoom
        let x = (offset.width + pan.width).truncatingRemainder(dividingBy: gap)
        let y = (offset.height + pan.height).truncatingRemainder(dividingBy: gap)
        var dots = Path()
        for i in stride(from: x, to: size.width, by: gap) {
          for j in stride(from: y, to: size.height, by: gap) {
            dots.addRect(CGRect(x: i, y: j, width: 1.4, height: 1.4))
          }
        }
        context.fill(dots, with: .color(.white.opacity(0.18)))
        context.translateBy(x: offset.width + pan.width, y: offset.height + pan.height)
        context.scaleBy(x: zoom, y: zoom)
        func cable(_ feed: Feed, _ end: CGPoint, _ color: Color) {
          let first = start(feed)
          let bend = max(36, abs(end.x - first.x) * 0.43)
          var path = Path()
          path.move(to: first)
          path.addCurve(
            to: end, control1: CGPoint(x: first.x + bend, y: first.y),
            control2: CGPoint(x: end.x - bend, y: end.y))
          context.stroke(path, with: .color(color.opacity(0.83)), lineWidth: 2)
        }
        for i in d.graph.nodes.indices {
          let p = position(i)
          cable(d.graph.upstream(i), CGPoint(x: p.x, y: p.y + 42), signal)
          if let extra = d.graph.nodes[i].layer { cable(extra, CGPoint(x: p.x, y: p.y + 74), cyan) }
        }
        cable(d.graph.sink, out, .mint)
      }.contentShape(Rectangle()).gesture(
        DragGesture().updating($pan) { v, state, _ in state = v.translation }.onEnded {
          offset.width += $0.translation.width
          offset.height += $0.translation.height
        }
      ).onTapGesture {
        source = nil
        notice = ""
      }
      ZStack(alignment: .topLeading) {
        Color.clear.allowsHitTesting(false)
        Label("RGB + Z", systemImage: "camera").font(.caption.bold()).frame(width: 110, height: 52)
          .background(Color(white: 0.17), in: RoundedRectangle(cornerRadius: 8)).position(
            x: 79, y: 137)
        port("Source RGB", signal, source == .rgb) { choose(.rgb) }.position(x: 134, y: 137)
        ForEach(Array(d.graph.nodes.enumerated()), id: \.element.id) { i, _ in tile(i) }
        Label("OUT", systemImage: "display").font(.caption.bold()).foregroundStyle(.mint)
          .frame(width: 96, height: 52).background(
            Color.mint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8)
          ).position(x: out.x + 48, y: out.y)
        port("Studio output", .mint) { wire(.output) }.position(out)
      }.scaleEffect(zoom, anchor: .topLeading).offset(
        x: offset.width + pan.width, y: offset.height + pan.height)
    }.background(Color(white: 0.075)).clipped()
  }
  private var controls: some View {
    HStack {
      Menu("Add effect") {
        ForEach(Effect.allCases) { e in
          Button(e.rawValue) {
            d.edit { $0.insert(e) }
            d.selected = d.graph.nodes.count - 1
          }
        }
      }.fixedSize().disabled(d.graph.nodes.count >= 8)
      Button("Duplicate", action: d.duplicate).disabled(d.graph.nodes.count >= 8)
      Button("Remove", action: d.remove).disabled(d.graph.nodes.count <= 1)
      Divider()
      Button("Undo", action: d.undo).disabled(d.history.isEmpty)
      Button("Redo", action: d.redo).disabled(d.future.isEmpty)
      Spacer()
      Button("Linearize") {
        d.edit { $0.makeLinear() }
        source = nil
      }.disabled(!d.graph.routed)
      Button("Import") { d.preset(false) }
      Button("Save JSON") { d.preset(true) }
    }.padding(.horizontal).frame(height: 42)
  }
  private var inspector: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("SELECTED   /   \(d.selected+1)").font(.caption.monospaced()).foregroundStyle(.secondary)
      Text(selection.effect.rawValue).font(.headline)
      Monitor(frame: d.frame, graph: preview, width: 320, maximumFPS: 12) { ms, error in
        #if PLX_PROBE
          if let error {
            print("PLX node error", error)
          } else {
            rendered += 1
            if rendered % 24 == 1 {
              print("PLX node preview", rendered, selection.effect.rawValue, ms)
            }
          }
        #endif
      }
      .aspectRatio(d.aspect, contentMode: .fit).background(.black).id(selection.id)

      Button("Route to OUT") {
        source = .node(selection.id)
        wire(.output)
      }.disabled(d.graph.sink == .node(selection.id))
      Button(selection.enabled ? "Bypass" : "Enable") {
        d.edit { $0.nodes[d.selected].enabled.toggle() }
      }
      if selection.layer != nil {
        Divider()
        Text("Layer mix").foregroundStyle(cyan)
        Slider(
          value: Binding(get: { selection.mix ?? 0.5 }, set: { d.graph.nodes[d.selected].mix = $0 })
        )
        Button("Disconnect layer") { d.edit { $0.nodes[d.selected].layer = nil } }
      }
      Spacer()
      Text(
        "Click a right port, then a left port. Orange feeds the effect. Cyan mixes a second image after the effect."
      ).font(.caption).foregroundStyle(.secondary)
    }.padding().frame(width: 226)
  }
  private var preview: Graph {
    var g = d.graph
    g.output = .node(selection.id)
    g.density = min(100000, g.density)
    return g
  }
  #if PLX_PROBE
    @State private var rendered = 0
  #endif
  var body: some View {
    VStack(spacing: 0) {
      controls
      Divider()
      HStack(spacing: 0) {
        canvas
        Divider()
        inspector
      }
      Divider()
      HStack {
        Text(
          notice.isEmpty
            ? (source == nil
              ? "Drag nodes or background to move" : "Choose input · click background to cancel")
            : notice
        )
        .foregroundStyle(notice.isEmpty ? Color.secondary : signal)
        Spacer()
        Slider(value: $zoom, in: 0.45...1.6).frame(width: 115)
        Button("Reset view") {
          offset = .zero
          zoom = 1
        }
      }.font(.caption.monospaced()).padding(10)
    }.frame(minWidth: 910, minHeight: 550).tint(signal)
  }
}
