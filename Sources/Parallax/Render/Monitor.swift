import MetalKit
import SwiftUI

#if os(macOS)
  public typealias NativeMonitor = NSViewRepresentable
#else
  public typealias NativeMonitor = UIViewRepresentable
#endif

public struct Monitor: NativeMonitor {
  let frame: Frame
  let graph: Graph
  let width: Int
  let maximumFPS: Double?
  let report: (Double, String?) -> Void
  public init(
    frame: Frame, graph: Graph, width: Int, maximumFPS: Double? = nil,
    report: @escaping (Double, String?) -> Void
  ) {
    self.frame = frame
    self.graph = graph
    self.width = width
    self.maximumFPS = maximumFPS
    self.report = report
  }
  public final class Driver: NSObject, MTKViewDelegate {
    var drawn = false
    var lastDraw = 0.0
    var state: Monitor
    let engine = Result { try Engine() }
    let slots = DispatchSemaphore(value: 2)
    init(_ state: Monitor) { self.state = state }
    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
      drawn = false
      DispatchQueue.main.async { view.draw() }
    }
    public func draw(in view: MTKView) {
      guard slots.wait(timeout: .now()) == .success else { return }
      let report = state.report
      do {
        let gpu = try engine.get()
        guard let draw = view.currentDrawable else {
          slots.signal()
          return
        }
        drawn = true
        lastDraw = CACurrentMediaTime()
        try gpu.render(
          state.frame, graph: state.graph, into: draw.texture, width: state.width, drawable: draw
        ) { [slots] ms in
          slots.signal()
          DispatchQueue.main.async { report(ms, nil) }
        }
      } catch {
        slots.signal()
        DispatchQueue.main.async { report(0, error.localizedDescription) }
      }
    }
  }
  public func makeCoordinator() -> Driver { Driver(self) }
  func make(_ context: Context) -> MTKView {
    let v = MTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
    v.framebufferOnly = false
    v.isPaused = true
    v.enableSetNeedsDisplay = false
    v.delegate = context.coordinator
    return v
  }
  func update(_ v: MTKView, _ context: Context) {
    let prev = context.coordinator.state
    context.coordinator.state = self
    if let cap = maximumFPS, prev.graph == graph, context.coordinator.drawn, frame.scene < 0,
      CACurrentMediaTime() - context.coordinator.lastDraw < 1 / cap
    {
      return
    }
    if !context.coordinator.drawn || prev.frame.time != frame.time
      || prev.frame.sequence != frame.sequence || prev.frame.scene != frame.scene
      || prev.graph != graph || prev.width != width || v.drawableSize.width == 0
    {
      v.draw()
    }
  }
  #if os(macOS)
    public func makeNSView(context: Context) -> MTKView { make(context) }
    public func updateNSView(_ v: MTKView, context: Context) { update(v, context) }
  #else
    public func makeUIView(context: Context) -> MTKView { make(context) }
    public func updateUIView(_ v: MTKView, context: Context) { update(v, context) }
  #endif
}
