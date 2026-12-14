import Foundation

/// Reproducible single FIFO with a bounded queue and a monotonic clock in seconds.
public struct Emulator {
  public var latency: Double
  public var jitter: Double
  public var loss: Double
  public var megabits: Double
  public var outage: Range<Double>?
  private var seed: UInt64
  private var available = 0.0
  private var pending = [(Double, Frame)]()
  public private(set) var dropped = 0
  public init(latency: Double, jitter: Double, loss: Double, megabits: Double, seed: UInt64 = 42) {
    self.latency = latency
    self.jitter = jitter
    self.loss = loss
    self.megabits = megabits
    self.seed = seed
  }
  private mutating func random() -> Double {
    seed = seed &* 6_364_136_223_846_793_005 &+ 1
    return Double(seed >> 11) / 9_007_199_254_740_992
  }
  public mutating func enqueue(_ frame: Frame, bytes: Int, at now: Double) {
    guard outage?.contains(now) != true, megabits > 0, random() >= loss, pending.count < 4 else {
      dropped += 1
      return
    }
    available = max(available, now) + Double(bytes) * 8e-6 / megabits
    let delay = max(0, latency + jitter * (2 * random() - 1))
    pending.append((max(available + delay, pending.last?.0 ?? 0), frame))
  }
  public mutating func poll(at now: Double) -> Frame? {
    var latest: Frame?
    while let first = pending.first, first.0 <= now {
      if latest != nil { dropped += 1 }
      latest = pending.removeFirst().1
    }
    return latest
  }
}
