import Foundation
import Metal
import simd

// Camera axes: right, down, forward. All registration uses unedited metres.
struct DepthMap {
  let w: Int, h: Int, k: SIMD4<Float>
  let xyz: [SIMD3<Float>]
  init(_ f: Frame) throws {
    guard f.scene == -1, f.room == nil, let lens = f.intrinsics, lens.count == 4,
      lens.allSatisfy({ $0.isFinite && abs($0) < 10 }), lens[0] > 0.05, lens[1] > 0.05
    else {
      throw Failure("Se requiere una toma RGB-D calibrada sin fusionar")
    }
    let (width, height, z) = try Geometry.depth(f)
    let cam = SIMD4<Float>(lens)
    w = width
    h = height
    k = cam
    var points = [SIMD3<Float>](repeating: .zero, count: z.count)
    for i in z.indices where z[i] > 0.06 && z[i] < 12 {
      let x = (Float(i % width) + 0.5) / Float(width)
      let y = (Float(i / width) + 0.5) / Float(height)
      points[i] = SIMD3((x - cam.z) / cam.x, (y - cam.w) / cam.y, 1) * z[i]
    }
    xyz = points
  }
  func pixel(_ p: SIMD3<Float>) -> Int? {
    guard p.z > 0.05 else { return nil }
    let x = (p.x * k.x / p.z + k.z) * Float(w)
    let y = (p.y * k.y / p.z + k.w) * Float(h)
    guard x >= 0, y >= 0, x < Float(w), y < Float(h) else { return nil }
    return Int(y) * w + Int(x)
  }
  // Projective point-to-plane ICP with Huber weights and damped normal equations.
  func align(_ incoming: DepthMap, initial: simd_float4x4) -> (simd_float4x4, Float)? {
    var pose = initial
    var rms: Float = 0
    for iteration in 0..<9 {
      var normal = [Double](repeating: 0, count: 42)
      var count = 0
      var tested = 0
      var error: Float = 0
      let step = max(1, w / 80)
      for y in stride(from: 1, to: incoming.h, by: step) {
        for x in stride(from: 1, to: incoming.w, by: step) {
          let sample = incoming.xyz[y * incoming.w + x]
          if sample.z <= 0 { continue }
          tested += 1
          let v = pose * SIMD4(sample, 1)
          let p = SIMD3(v.x, v.y, v.z)
          guard let i = pixel(p), i >= w, i < xyz.count - w, i % w > 0, i % w < w - 1 else {
            continue
          }
          let q = xyz[i]
          guard q.z > 0, abs(q.z - p.z) < (iteration < 3 ? 0.10 : 0.055) else { continue }
          let dx = xyz[i + 1] - xyz[i - 1]
          let dy = xyz[i + w] - xyz[i - w]
          guard simd_length(dx) < 0.1, simd_length(dy) < 0.1 else { continue }
          let n = simd_normalize(simd_cross(dx, dy))
          let r = simd_dot(n, q - p)
          guard r.isFinite else { continue }
          let t = simd_cross(p, n)
          let j = [t.x, t.y, t.z, n.x, n.y, n.z, r]
          let weight = min(1, 0.012 / max(abs(r), 0.00001))
          for a in 0..<6 {
            for b in 0...6 { normal[a * 7 + b] += Double(j[a] * j[b] * weight) }
          }
          count += 1
          error += r * r
        }
      }
      guard count >= 100, count * 100 >= tested * 44 else { return nil }
      rms = sqrt(error / Float(count))
      for a in 0..<6 { normal[a * 7 + a] += Double(count) * 0.0004 }
      for row in 0..<6 {
        let scale = normal[row * 7 + row]
        guard scale > 1e-10 else { return nil }
        for b in row...6 { normal[row * 7 + b] /= scale }
        for a in 0..<6 where a != row {
          let m = normal[a * 7 + row]
          for b in row...6 { normal[a * 7 + b] -= m * normal[row * 7 + b] }
        }
      }
      let rot = SIMD3(Float(normal[6]), Float(normal[13]), Float(normal[20]))
      let move = SIMD3(Float(normal[27]), Float(normal[34]), Float(normal[41]))
      let theta = simd_length(rot)
      guard theta < 0.12, simd_length(move) < 0.12 else { return nil }
      var delta = matrix_identity_float4x4
      if theta > 1e-7 { delta = simd_float4x4(simd_quatf(angle: theta, axis: rot / theta)) }
      delta.columns.3 = SIMD4(move, 1)
      pose = delta * pose
      if theta + simd_length(move) < 0.00012 { break }
    }
    guard rms < 0.018, simd_distance(pose.columns.3, initial.columns.3) < 0.15,
      simd_dot(pose.columns.2, initial.columns.2) > 0.977
    else { return nil }
    return (pose, rms)
  }
}

public enum Room {
  struct Cell {
    var sum: SIMD4<Float>
    var last: Int
    var hits: Int
  }
  public static func build(_ source: Archive, range: ClosedRange<Int>) throws -> Frame {
    guard range.count >= 2, range.count <= 120, let device = MTLCreateSystemDefaultDevice() else {
      throw Failure("Elige de 2 a 120 cuadros consecutivos con In y Out")
    }
    var frame = try source.frame(range.lowerBound)
    let first = try DepthMap(frame)
    guard first.w <= 640, first.h <= 480 else {
      throw Failure("Resolución de profundidad demasiado alta")
    }
    let decoder = Decoder(device)
    var target = first
    var reference = matrix_identity_float4x4
    var relative = matrix_identity_float4x4
    var cells = [SIMD3<Int32>: Cell]()
    var accepted = 0
    var peak: Float = 0
    var worst: Float = 0
    var base = [SIMD4<Float>]()
    for index in range {
      try Task.checkCancellation()
      let f = try source.frame(index)
      guard f.dw == first.w, f.dh == first.h, f.orientation == frame.orientation else { break }
      let map = try DepthMap(f)
      if index != range.lowerBound {
        guard let (pose, rms) = target.align(map, initial: relative) else { break }
        relative = pose
        worst = max(worst, rms)
      }
      let world = reference * relative
      peak = max(peak, simd_distance(world.columns.3, matrix_identity_float4x4.columns.3))
      let (tex, _) = try decoder.decode(f)
      var pixels = [UInt32](repeating: 0, count: f.width * f.height)
      tex.getBytes(
        &pixels, bytesPerRow: f.width * 4, from: MTLRegionMake2D(0, 0, f.width, f.height),
        mipmapLevel: 0)
      for i in map.xyz.indices where map.xyz[i].z > 0 {
        let v = world * SIMD4(map.xyz[i], 1)
        let p = SIMD3(v.x, v.y, v.z)
        guard p.z > 0.05, simd_length(p) < 15 else { continue }
        if accepted > 0, let j = first.pixel(p), first.xyz[j].z > 0 {
          // Preserve the anchor. Only add surfaces hidden behind it, not a moving hand.
          if p.z < first.xyz[j].z + max(0.04, first.xyz[j].z * 0.04) { continue }
        }
        let x = (2 * (i % map.w) + 1) * f.width / (2 * map.w)
        let y = (2 * (i / map.w) + 1) * f.height / (2 * map.h)
        let rgb = pixels[y * f.width + x]
        let luma =
          Float(54 * ((rgb >> 16) & 255) + 183 * ((rgb >> 8) & 255) + 19 * (rgb & 255)) / 65280
        let point = SIMD4(p, luma)
        if accepted == 0 {
          base.append(point)
          continue
        }
        let key = SIMD3<Int32>((p / 0.012).rounded(.toNearestOrAwayFromZero))
        if var c = cells[key] {
          if c.last != index {
            c.sum += point
            c.hits += 1
            c.last = index
            cells[key] = c
          }
        } else if cells.count < 500000 {
          cells[key] = Cell(sum: point, last: index, hits: 1)
        }
      }
      accepted += 1
      if simd_distance(relative.columns.3, matrix_identity_float4x4.columns.3) > 0.035
        || relative.columns.2.z < 0.996
      {
        reference = world
        target = map
        relative = matrix_identity_float4x4
      }
    }
    guard accepted >= 2, !base.isEmpty else {
      throw Failure("Sin solapamiento fiable entre los primeros cuadros")
    }
    let original = base.count
    let keys = cells.keys.sorted { a, b in
      a.z != b.z ? a.z < b.z : (a.y != b.y ? a.y < b.y : a.x < b.x)
    }
    for key in keys where base.count < 400000 {
      guard let c = cells[key], c.hits >= 2 || range.count == 2 else { continue }
      base.append(c.sum / Float(c.hits))
    }
    frame.room = base.withUnsafeBytes { Data($0) }
    frame.roomInfo = String(
      format: "%d/%d cuadros · %d + %d puntos · Δ %.1f cm · RMS ≤ %.1f mm", accepted, range.count,
      original, base.count - original, peak * 100, worst * 1000)
    frame.audio = nil
    return frame
  }
}
