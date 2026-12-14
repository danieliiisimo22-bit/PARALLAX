import AVFoundation
import XCTest

@testable import Parallax

final class MovieTests: XCTestCase {
  func testExport() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let a = try Archive(create: dir, graph: Graph())
    for i in 0..<12 {
      var frame = Frame(UInt64(i))
      frame.audio = [Sound(time: frame.time, rate: 48000, samples: Data(count: 6400))]
      try a.append(frame)
    }
    try a.finish()
    let r = try Archive(open: dir)
    for codec in [AVVideoCodecType.h264, .hevc, .proRes422] {
      let url = dir.appendingPathComponent(codec.rawValue + ".mov")
      try await Movie.export(r, range: 2...10, graph: Graph(), to: url, codec: codec)
      let asset = AVURLAsset(url: url)
      let video = try await asset.loadTracks(withMediaType: .video)
      let audio = try await asset.loadTracks(withMediaType: .audio)
      let duration = try await asset.load(.duration)
      XCTAssertEqual(video.count, 1)
      XCTAssertEqual(audio.count, 1)
      XCTAssertEqual(duration.seconds, 0.3, accuracy: 0.03)
    }
  }
}
