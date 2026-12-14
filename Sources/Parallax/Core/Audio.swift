import AVFoundation
import Accelerate
import Foundation

public struct Sound: Codable {
  public var time: Double
  public var rate: Double
  public var samples: Data
  public init(time: Double, rate: Double, samples: Data) {
    self.time = time
    self.rate = rate
    self.samples = samples
  }
  public var valid: Bool {
    time.isFinite && (8000...96000).contains(rate) && samples.count % 4 == 0
      && (4...384000).contains(samples.count)
  }
  public var rms: Float {
    guard valid else { return 0 }
    return samples.withUnsafeBytes { raw in
      var value: Float = 0
      vDSP_rmsqv(
        raw.bindMemory(to: Float.self).baseAddress!, 1, &value, vDSP_Length(samples.count / 4))
      return value
    }
  }
}

public final class SoundMonitor {
  private let engine = AVAudioEngine()
  private let player = AVAudioPlayerNode()
  private var rate = 0.0
  private var anchor: Double?
  public init() { engine.attach(player) }
  public func reset() {
    player.stop()
    anchor = nil
  }
  public func play(_ audio: [Sound], at time: Double) throws {
    for chunk in audio where chunk.valid && abs(chunk.time - time) < 0.4 {
      guard let fmt = AVAudioFormat(standardFormatWithSampleRate: chunk.rate, channels: 1),
        let buffer = AVAudioPCMBuffer(
          pcmFormat: fmt, frameCapacity: AVAudioFrameCount(chunk.samples.count / 4))
      else { continue }
      if rate != chunk.rate || !engine.isRunning {
        reset()
        engine.stop()
        engine.connect(player, to: engine.mainMixerNode, format: fmt)
        try engine.start()
        rate = chunk.rate
      }
      buffer.frameLength = buffer.frameCapacity
      chunk.samples.copyBytes(
        to: UnsafeMutableRawBufferPointer(
          start: buffer.floatChannelData![0], count: chunk.samples.count))
      if anchor == nil { anchor = chunk.time }
      var offset = AVAudioFramePosition((chunk.time - anchor!) * rate)
      if let render = player.lastRenderTime, let current = player.playerTime(forNodeTime: render),
        abs(Double(offset - current.sampleTime)) > rate * 0.15
      {
        reset()
        anchor = chunk.time
        offset = 0
      }
      player.scheduleBuffer(buffer, at: AVAudioTime(sampleTime: max(0, offset), atRate: rate))
      if !player.isPlaying { player.play() }
    }
  }
}
