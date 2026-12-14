import Foundation

public enum Binary {
  public static func encode<T: Encodable>(_ v: T) throws -> Data {
    let encoder = PropertyListEncoder()
    encoder.outputFormat = .binary
    return try encoder.encode(v)
  }
  public static func length(_ data: Data) -> Int {
    data.prefix(4).reduce(0) { $0 * 256 + Int($1) }
  }
  public static func prefix(_ size: Int) -> Data {
    var value = UInt32(size).bigEndian
    return withUnsafeBytes(of: &value) { Data($0) }
  }
}
public struct Manifest: Codable {
  public var version = 1
  public var graph: Graph
  public var markers = [Int]()
}
public final class Archive {
  public let url: URL
  public private(set) var times = [Double]()
  public private(set) var manifest: Manifest
  private var offsets = [UInt64]()
  private let file: FileHandle
  public init(create url: URL, graph: Graph) throws {
    self.url = url
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
    manifest = Manifest(graph: graph)
    let path = url.appendingPathComponent("frames.bin")
    try Data().write(to: path)
    file = try FileHandle(forWritingTo: path)
    try save(graph, markers: [])
  }
  public func save(_ graph: Graph, markers: [Int]) throws {
    try graph.validate()
    manifest.graph = graph
    manifest.markers = markers
    try JSONEncoder().encode(manifest).write(
      to: url.appendingPathComponent("manifest.json"), options: .atomic)
  }
  public func append(_ f: Frame) throws {
    try f.validate()
    if f.room != nil && manifest.version == 1 {
      manifest.version = 2
      try save(manifest.graph, markers: manifest.markers)
    }
    let data = try Binary.encode(f.canonical())
    guard data.count <= 16_000_000 else { throw Failure("Frame too large") }
    try file.write(contentsOf: Binary.prefix(data.count) + Self.timestamp(f.time) + data)
    if f.sequence % 30 == 0 { try file.synchronize() }
  }
  static func timestamp(_ t: Double) -> Data {
    var x = t.bitPattern.bigEndian
    return withUnsafeBytes(of: &x) { Data($0) }
  }
  public func finish() throws {
    try file.synchronize()
    try file.close()
  }
  public init(open url: URL) throws {
    self.url = url
    manifest = try JSONDecoder().decode(
      Manifest.self, from: Data(contentsOf: url.appendingPathComponent("manifest.json")))
    guard (1...2).contains(manifest.version) else { throw Failure("Unknown version") }
    try manifest.graph.validate()
    file = try FileHandle(forReadingFrom: url.appendingPathComponent("frames.bin"))
    let end = try file.seekToEnd()
    var offset: UInt64 = 0
    while offset + 12 <= end {
      try file.seek(toOffset: offset)
      guard let h = try file.read(upToCount: 12), h.count == 12 else { break }
      let n = Binary.length(h)
      let t = Double(bitPattern: h.suffix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) })
      guard (1...16_000_000).contains(n), offset + 12 + UInt64(n) <= end, t.isFinite,
        t >= (times.last ?? -Double.infinity)
      else { break }
      offsets.append(offset)
      times.append(t)
      offset += UInt64(n) + 12
    }
    guard !offsets.isEmpty else { throw Failure("No complete frames") }
  }
  public func frame(_ i: Int) throws -> Frame {
    guard offsets.indices.contains(i) else { throw Failure("Frame out of range") }
    try file.seek(toOffset: offsets[i])
    guard let h = try file.read(upToCount: 12), h.count == 12,
      let bytes = try file.read(upToCount: Binary.length(h))
    else { throw Failure("Truncated") }
    let f = try PropertyListDecoder().decode(Frame.self, from: bytes)
    try f.validate()
    return f
  }
}
