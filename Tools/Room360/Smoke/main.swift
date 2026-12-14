// Compile alongside Apps/Studio/CineRenderer.swift on a Mac with Metal.
import Foundation
import simd

let url = URL(fileURLWithPath: CommandLine.arguments[1])
let original = try CineRenderer(url)
var data = try Data(contentsOf: url)
let offset = data.count - original.count * 15
for i in stride(from: offset + 12, to: data.count, by: 15) {
  for j in 0..<3 { data[i + j] ^= 255 }
}
let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".ply")
try data.write(to: copy, options: .withoutOverwriting)
defer { try? FileManager.default.removeItem(at: copy) }
let altered = try CineRenderer(copy)
func pixels(_ r: CineRenderer, _ f: CineFrame) throws -> Data {
  guard let image = try r.preview(f), let bytes = image.dataProvider?.data else {
    throw CineError("Falta imagen.")
  }
  return bytes as Data
}
let frame = CineFrame()
let pure = try pixels(original, frame)
let changed = try pixels(altered, frame)
precondition(pure == changed)
let rgb = try pixels(original, CineFrame(pure: false))
let inverted = try pixels(altered, CineFrame(pure: false))
precondition(rgb != inverted && rgb != pure)
for shot in Shot.allCases where shot != .free {
  let camera = shot.pose(frame.pose, 0.5, shot == .pan ? 1 : 0.3)
  let moving = try pixels(original, CineFrame(pose: camera))
  precondition(moving != pure)
  let origin = shot.pose(frame.pose, 0, 0.3)
  precondition(simd_distance(origin.eye, frame.pose.eye) < 0.00001)
}
print("OK · RGB independiente · cinco movimientos")

var history = FlightHistory()
for mode in ParticleMode.allCases where mode != .off {
  let preset = Flight(mode: mode)
  let json = try JSONEncoder().encode(preset)
  let loaded = try JSONDecoder().decode(Flight.self, from: json)
  precondition(loaded == preset)
  history.set(loaded)
  var f = CineFrame(flight: loaded)
  let before = try pixels(original, f)
  let after = try pixels(original, f.sample(.free, at: 1, amount: 0))
  precondition(before == pure && after == pure)
  f.phase = 0.42
  let effect = try pixels(original, f)
  let same = try pixels(altered, f)
  precondition(effect != pure && effect == same)
  for key in [\Flight.radius, \Flight.force, \Flight.focus] {
    var variant = f
    variant.flight[keyPath: key] *= 0.5
    let test = try pixels(original, variant)
    precondition(test != effect)
  }
  if mode.code >= 3 {
    let _ = try pixels(original, f.sample(.free, at: 0.75, amount: 0))
    let replay = try pixels(original, f)
    precondition(replay == effect, "Rewind failed for \(mode)")
    var keys = [\Flight.turbulence, \Flight.damping]
    if mode == .scan { keys.append(\Flight.spacing) }
    for key in keys {
      var variant = f
      variant.flight[keyPath: key] *= 0.6
      let changed = try pixels(original, variant)
      precondition(changed != effect, "No change for \(mode)")
    }
    var inert = f
    inert.flight.force = 0
    let zero = try pixels(original, inert)
    precondition(zero == pure)
  }
  f.flight.reverse = true
  let mirrored = try pixels(original, f)
  precondition(mirrored != effect)
  history.set(f.flight)
  history.undo()
  precondition(history.value == loaded)
  history.redo()
  precondition(history.value == f.flight)
}
let overview = try pixels(original, CineFrame(pose: original.overview))
precondition(overview != pure)
print("OK · siete efectos · controles · retorno · historial · vista exterior")
