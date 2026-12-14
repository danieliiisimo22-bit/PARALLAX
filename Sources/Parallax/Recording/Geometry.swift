import Foundation
import Metal

public enum Geometry {
  public static func depth(_ frame: Frame) throws -> (Int, Int, [Float]) {
    try frame.validate()
    if frame.scene < 0 {
      let bytes = try frame.depthBytes()
      var values = [Float](repeating: 0, count: frame.dw * frame.dh)
      _ = values.withUnsafeMutableBytes { bytes.copyBytes(to: $0) }
      return (frame.dw, frame.dh, values)
    }
    let engine = try Engine()
    let w = 640
    let h = 360
    let cmd = try engine.render(frame, graph: Graph(), into: engine.texture(w, h), width: w)
    cmd.waitUntilCompleted()
    if let error = cmd.error { throw error }
    var pixels = [Float16](repeating: 0, count: w * h * 4)
    pixels.withUnsafeMutableBytes {
      engine.pool[0].getBytes(
        $0.baseAddress!, bytesPerRow: w * 8, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
    }
    return (w, h, stride(from: 3, to: pixels.count, by: 4).map { Float(pixels[$0]) })
  }
  public static func ply(_ frame: Frame) throws -> Data {
    let k = frame.intrinsics ?? (frame.scene >= 0 ? [0.56, 1, 0.5, 0.5] : [])
    guard k.count == 4, k[0] > 0, k[1] > 0 else { throw Failure("Calibration required for PLY") }
    let (w, h, values) = try depth(frame)
    var coords = [Float]()
    coords.reserveCapacity(values.count * 3)
    for (i, z) in values.enumerated() where z.isFinite && z > 0 {
      coords.append(((Float(i % w) + 0.5) / Float(w) - k[2]) * z / k[0])
      coords.append(((Float(i / w) + 0.5) / Float(h) - k[3]) * z / k[1])
      coords.append(z)
    }
    if let room = frame.room {
      coords.removeAll(keepingCapacity: true)
      room.withUnsafeBytes { bytes in
        for i in stride(from: 0, to: bytes.count, by: 16) {
          let v = bytes.loadUnaligned(fromByteOffset: i, as: SIMD4<Float>.self)
          coords.append(contentsOf: [v.x, v.y, v.z])
        }
      }
    }
    let header = """
      ply
      format binary_little_endian 1.0
      comment camera coordinates in meters, +Y down, +Z forward
      element vertex \(coords.count/3)
      property float x
      property float y
      property float z
      end_header

      """
    return Data(header.utf8) + coords.withUnsafeBytes { Data($0) }
  }
}
