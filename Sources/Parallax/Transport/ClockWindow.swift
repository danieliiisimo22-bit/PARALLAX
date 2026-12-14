/// Choose the least congested exchange of the last eight samples.
struct ClockWindow {
  private var samples = [(delay: Double, offset: Double)]()
  var offset: Double? { samples.min { $0.delay < $1.delay }?.offset }
  mutating func observe(sent: Double, arrived: Double, replied: Double, received: Double) {
    let delay = received - sent - (replied - arrived)
    guard replied >= arrived, delay >= 0, delay < 1 else { return }
    samples.append((delay, ((arrived - sent) + (replied - received)) / 2))
    if samples.count > 8 { samples.removeFirst() }
  }
}
