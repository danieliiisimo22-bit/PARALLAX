/// Bounded video history for a depth stream that can lag by one frame.
public struct DepthPairing<Video> {
  private var history: [(Double, Video)] = []
  private let tolerance: Double
  public init(fps: Int) {
    tolerance = 0.5 / Double(max(1, fps))
  }
  public mutating func push(_ video: Video, time: Double) {
    guard time.isFinite else { return }
    history.append((time, video))
    if history.count > 2 { history.removeFirst() }
  }
  public mutating func take(depthTime: Double) -> Video? {
    guard depthTime.isFinite,
      let i = history.indices.min(by: {
        abs(history[$0].0 - depthTime) < abs(history[$1].0 - depthTime)
      }), abs(history[i].0 - depthTime) < tolerance
    else { return nil }
    let value = history[i].1
    history.removeFirst(i + 1)
    return value
  }
}
