import Foundation
import SwiftUI

public let signal = Color(red: 0.98, green: 0.49, blue: 0.24)
public enum Effect: String, Codable, CaseIterable, Identifiable {
  case rgb = "RGB"
  case depth = "Depth"
  case valid = "Validity"
  case cloud = "Point Cloud"
  public var id: String { rawValue }
  public var index: Int { Self.allCases.firstIndex(of: self)! }
  public var icon: String {
    ["camera", "square.stack.3d.up", "circle.lefthalf.filled", "cube"][index]
  }
  public var controls: [String] {
    [["Exposure", "Contrast"], ["Range", "Gamma"], [], ["Giro", "Tamaño"]][index]
  }
}
public enum CloudView: Int, Codable, CaseIterable {
  case orbit, overhead, front, walk
  public var title: String { ["Órbita 3D", "Planta", "Frontal", "Recorrido"][rawValue] }
}
public struct Node: Identifiable, Codable, Equatable {
  public var id = UUID()
  public var effect: Effect
  public var a: Double
  public var b: Double
  public var location: CGPoint?
  public var input: Feed?
  public var layer: Feed?
  public var mix: Double?
  public var audioGain: Double?
  public var camera: CloudView?
  public var elevation: Double?
  public var pivot: Double?
  public var zoom: Double?
  public var nearScale: Double?, midScale: Double?, farScale: Double?
  public var lateral: Double?, heightOffset: Double?, advance: Double?
  public var sweep: Double?
  public var enabled = true
  public mutating func view(_ next: CloudView) {
    if camera == .walk || next == .walk {
      a = 0.5
      elevation = 0
      advance = nil
      lateral = nil
      heightOffset = nil
    }
    camera = next
  }
  public mutating func step(right: Double, forward: Double) {
    let yaw = (a - 0.5) * 2 * Double.pi
    lateral = max(-3, min(3, (lateral ?? 0) + right * cos(yaw) + forward * sin(yaw)))
    advance = max(-2, min(5, (advance ?? 0) + forward * cos(yaw) - right * sin(yaw)))
  }
  public init(_ e: Effect) {
    effect = e
    a = e == .depth ? 0.8 : (e == .cloud ? 0.61 : 0.5)
    b = e == .cloud ? 0.4 : 0.5
  }
}
public struct Graph: Codable, Equatable {
  public var nodes = [Node(.cloud)]
  public var output: Feed?
  public var palette = 0
  public var density = 25000
  public var fillRGB: Bool?
  public static let defaultStops: [SIMD3<Float>] = [
    .init(0.16, 0.04, 0.55), .init(0.02, 0.84, 0.97), .init(1, 0.87, 0.56),
  ]
  public var stops: [SIMD3<Float>]?
  public init() {}
  public init(from decoder: Swift.Decoder) throws {
    struct Kind: Decodable { let effect: String }
    let c = try decoder.container(keyedBy: CodingKeys.self)
    let kinds = try c.decode([Kind].self, forKey: .nodes)
    let retired = [
      "Thermal Divide", "Volumetric Dissolve", "Motion Echo", "Depth Glitch", "Depth Fog",
      "Filtered depth", "Normals", "Depth edges",
    ]
    if kinds.contains(where: { retired.contains($0.effect) })
      && kinds.allSatisfy({ retired.contains($0.effect) || Effect(rawValue: $0.effect) != nil })
    {
      // Legacy effects have no renderer. Open the source in frontal Point Cloud.
      self.init()
      return
    }
    self.init()
    nodes = try c.decode([Node].self, forKey: .nodes)
    output = try c.decodeIfPresent(Feed.self, forKey: .output)
    palette = try c.decode(Int.self, forKey: .palette)
    density = try c.decode(Int.self, forKey: .density)
    stops = try c.decodeIfPresent([SIMD3<Float>].self, forKey: .stops)
    fillRGB = try c.decodeIfPresent(Bool.self, forKey: .fillRGB)
  }
  public func validate() throws {
    guard (1...8).contains(nodes.count), Set(nodes.map(\.id)).count == nodes.count,
      (0...4).contains(palette), (stops?.count ?? 3) == 3,
      stops?.allSatisfy({ v in
        (0...1).contains(v.x) && (0...1).contains(v.y) && (0...1).contains(v.z)
      }) ?? true, (1...1_000_000).contains(density),
      nodes.allSatisfy({ n in
        [n.nearScale, n.midScale, n.farScale].allSatisfy({ (0.2...2).contains($0 ?? 1) })
          && [n.lateral, n.heightOffset, n.advance].allSatisfy({ (-6...6).contains($0 ?? 0) })
          && (0...1).contains(n.sweep ?? 0)
      }),
      nodes.allSatisfy({
        (0...1).contains($0.mix ?? 0.5) && (0...1).contains($0.a) && (0...1).contains($0.b)
          && (0...4).contains($0.audioGain ?? 0)
          && (-1...1).contains($0.elevation ?? 0)
          && (0.25...3).contains($0.pivot ?? 0.65)
          && (0.4...2).contains($0.zoom ?? 1)
      })
    else { throw Failure("Invalid graph") }
    if routed { _ = try order() }
  }
}
public struct Failure: LocalizedError {
  public let errorDescription: String?
  public init(_ message: String) { errorDescription = message }
}
public struct Frame: Codable {
  public var room: Data?, roomInfo: String?
  public var sequence: UInt64
  public var time: Double
  public var scene: Int
  public var width = 0, height = 0, dw = 0, dh = 0
  public var rgb = Data(), depth = Data(), sps = Data(), pps = Data()
  public var audio: [Sound]?
  public var predictedDepth: Bool?
  public var depthTime: Double?
  public var orientation: String?
  public var intrinsics: [Float]?
  public var device: String?, profile: String?, exposure: Double?, motion: [Double]?
  public init(_ i: UInt64, scene: Int = 0) {
    sequence = i
    time = Double(i) / 30
    self.scene = scene
  }
  public func validate() throws {
    guard time.isFinite, abs(time) < 1e10, (-1...2).contains(scene) else {
      throw Failure("Bad timestamp or scene")
    }
    guard audio?.allSatisfy({ $0.valid && abs($0.time - time) < 2 }) ?? true else {
      throw Failure("Invalid audio")
    }
    if let room {
      guard scene == -1, room.count > 0, room.count <= 6_400_000, room.count % 16 == 0 else {
        throw Failure("Invalid room")
      }
    }
    if scene == -1 {
      guard (16...3840).contains(width), (16...2160).contains(height), width >= height,
        (1...1024).contains(dw), (1...1024).contains(dh),
        !rgb.isEmpty, !depth.isEmpty
      else { throw Failure("Bad camera frame") }
    }
  }
}
