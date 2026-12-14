import Foundation

public enum Feed: Codable, Hashable {
  case rgb, depth, audio
  case node(UUID)
  public var id: UUID? {
    if case .node(let id) = self { return id }
    return nil
  }
}
public enum Inlet: Hashable {
  case color(UUID)
  case layer(UUID)
  case output
}
extension Graph {
  public var routed: Bool { output != nil || nodes.contains { $0.input != nil || $0.layer != nil } }
  public var sink: Feed { output ?? nodes.last.map { .node($0.id) } ?? .rgb }
  public func upstream(_ i: Int) -> Feed {
    nodes[i].input ?? (i == 0 ? .rgb : .node(nodes[i - 1].id))
  }
  private mutating func freeze() {
    output = sink
    for i in nodes.indices { nodes[i].input = upstream(i) }
  }
  /// Return a topological ordering. Validate unreachable branches as well.
  public func order() throws -> [Int] {
    var seen = Set<Int>()
    var stack = Set<Int>()
    var result = [Int]()
    func visit(_ feed: Feed) throws {
      switch feed {
      case .rgb: return
      case .depth, .audio: throw Failure("Connect a color output to this port")
      case .node(let id):
        guard let i = nodes.firstIndex(where: { $0.id == id }) else {
          throw Failure("Missing node")
        }
        if seen.contains(i) { return }
        guard stack.insert(i).inserted else {
          throw Failure("Cycle blocked.")
        }
        try visit(upstream(i))
        if let extra = nodes[i].layer { try visit(extra) }
        stack.remove(i)
        seen.insert(i)
        result.append(i)
      }
    }
    try visit(sink)
    let active = result
    for n in nodes { try visit(.node(n.id)) }
    return active
  }
  public mutating func connect(_ feed: Feed, to port: Inlet) throws {
    var copy = self
    copy.freeze()
    switch port {
    case .output: copy.output = feed
    case .color(let id), .layer(let id):
      guard let i = nodes.firstIndex(where: { $0.id == id }) else { throw Failure("Unknown input") }
      if case .color = port { copy.nodes[i].input = feed } else { copy.nodes[i].layer = feed }
    }
    try copy.validate()
    self = copy
  }
  public mutating func replace(_ i: Int, with effect: Effect) {
    let old = nodes[i]
    var next = Node(effect)
    next.id = old.id
    next.input = old.input
    next.layer = old.layer
    next.mix = old.mix
    next.location = old.location
    nodes[i] = next
  }
  public mutating func insert(_ effect: Effect, copy index: Int? = nil) {
    guard nodes.count < 8 else { return }
    var next = index.map { nodes[$0] } ?? Node(effect)
    next.id = UUID()
    next.location = nil
    if routed {
      freeze()
      next.input = sink
      output = .node(next.id)
    }
    nodes.append(next)
  }
  public mutating func remove(_ i: Int) {
    guard nodes.count > 1 else { return }
    if routed {
      freeze()
      let deleted = Feed.node(nodes[i].id)
      let fallback = upstream(i)
      if output == deleted { output = fallback }
      for j in nodes.indices {
        if nodes[j].input == deleted { nodes[j].input = fallback }
        if nodes[j].layer == deleted { nodes[j].layer = fallback }
      }
    }
    nodes.remove(at: i)
  }
  public mutating func makeLinear() {
    output = nil
    for i in nodes.indices {
      nodes[i].input = nil
      nodes[i].layer = nil
      nodes[i].location = nil
    }
  }
}
