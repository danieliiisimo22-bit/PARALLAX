#if os(macOS)
  import AVFoundation
  import Metal

  public enum Movie {
    static func sample(_ chunk: Sound, origin: Double) throws -> CMSampleBuffer {
      let n = chunk.samples.count
      let fmt = AVAudioFormat(standardFormatWithSampleRate: chunk.rate, channels: 1)!
      let pcm = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(n / 4))!
      pcm.frameLength = pcm.frameCapacity
      chunk.samples.copyBytes(
        to: UnsafeMutableRawBufferPointer(start: pcm.floatChannelData![0], count: n))
      var sample: CMSampleBuffer?
      var timing = CMSampleTimingInfo(
        duration: CMTime(value: 1, timescale: Int32(chunk.rate)),
        presentationTimeStamp: CMTime(seconds: chunk.time - origin, preferredTimescale: 48000),
        decodeTimeStamp: .invalid)
      guard
        CMSampleBufferCreate(
          allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil,
          refcon: nil, formatDescription: fmt.formatDescription, sampleCount: n / 4,
          sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0,
          sampleSizeArray: nil, sampleBufferOut: &sample) == 0, let sample,
        CMSampleBufferSetDataBufferFromAudioBufferList(
          sample, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0,
          bufferList: pcm.audioBufferList) == 0,
        CMSampleBufferSetDataReady(sample) == 0
      else { throw Failure("Audio conversion") }
      return sample
    }
    // A virtual camera move through a frozen reconstruction. Never changes capture time.
    static func tourGraph(_ graph: Graph, at seconds: Double) -> Graph {
      var g = graph
      for i in g.nodes.indices where g.nodes[i].effect == .cloud {
        var n = g.nodes[i]
        let t = seconds / 12
        let phase = 2 * Double.pi * t
        n.camera = .walk
        let approach = pow(0.5 - 0.5 * cos(phase), 2)
        n.a = 0.5 + 0.027 * sin(phase) + 0.071 * approach
        n.elevation = 0.045 * sin(phase * 2) - 0.11 * approach
        n.zoom = 0.94 + 0.19 * approach
        n.lateral = -0.14 * sin(phase) + 0.07 * approach
        n.heightOffset = 0.053 * sin(phase * 2)
        n.advance = -0.19 + 0.25 * (1 - cos(phase))
        if n.sweep != nil { n.sweep = 0.50 - 0.20 * cos(phase * 3) }
        g.nodes[i] = n
      }
      return g
    }
    public static func export(
      _ archive: Archive, range: ClosedRange<Int>, graph: Graph, to url: URL,
      codec: AVVideoCodecType = .h264, tour: Bool = false
    ) async throws {
      let first = try archive.frame(range.lowerBound)
      guard archive.times.indices.contains(range.upperBound) else {
        throw Failure("Outside timeline")
      }
      if tour && first.room == nil { throw Failure("Primero crea una sala") }
      let w = first.scene < 0 ? first.width : 1920
      let h = first.scene < 0 ? first.height : 1080
      let engine = try Engine()
      let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
      var settings: [String: Any] = [
        AVVideoCodecKey: codec, AVVideoWidthKey: w, AVVideoHeightKey: h,
      ]
      if tour && codec == .h264 {
        settings[AVVideoCompressionPropertiesKey] = [AVVideoAverageBitRateKey: 18_000_000]
      }
      let video = AVAssetWriterInput(
        mediaType: .video,
        outputSettings: settings)
      let adaptor = AVAssetWriterInputPixelBufferAdaptor(
        assetWriterInput: video,
        sourcePixelBufferAttributes: [
          kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
          kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
          kCVPixelBufferMetalCompatibilityKey as String: true,
        ])
      guard writer.canAdd(video) else { throw Failure("Unsupported codec") }
      writer.add(video)
      let audio = AVAssetWriterInput(
        mediaType: .audio,
        outputSettings: [
          AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1,
          AVEncoderBitRateKey: 96000,
        ])
      var hasAudio = false
      for i in range.prefix(10) {
        if try archive.frame(i).audio?.isEmpty == false {
          hasAudio = true
          break
        }
      }
      if hasAudio { writer.add(audio) }
      guard writer.startWriting() else { throw writer.error ?? Failure("Movie start") }
      writer.startSession(atSourceTime: .zero)
      var cache: CVMetalTextureCache?
      CVMetalTextureCacheCreate(nil, nil, engine.device, nil, &cache)
      guard let cache, let pool = adaptor.pixelBufferPool else { throw Failure("Video pool") }
      func wait(_ input: AVAssetWriterInput) throws {
        let deadline = Date().addingTimeInterval(5)
        while !input.isReadyForMoreMediaData {
          guard writer.status == .writing, Date() < deadline else {
            throw writer.error ?? Failure("Movie timeout")
          }
          Thread.sleep(forTimeInterval: 0.002)
        }
      }
      var previous = -1.0
      var lastAudio = -1.0
      for i in (tour ? 0...359 : range) {
        try Task.checkCancellation()
        try autoreleasepool {
          let frame = try tour ? first : archive.frame(i)
          let time = tour ? Double(i) / 30 : frame.time - first.time
          guard time > previous else { return }
          previous = time
          try wait(video)
          var pixel: CVPixelBuffer?
          CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixel)
          guard let pixel else { throw Failure("Pixel buffer") }
          var image: CVMetalTexture?
          CVMetalTextureCacheCreateTextureFromImage(
            nil, cache, pixel, nil, .bgra8Unorm, w, h, 0, &image)
          guard let image, let output = CVMetalTextureGetTexture(image) else {
            throw Failure("Movie texture")
          }
          let cmd = try engine.render(
            frame, graph: tour ? tourGraph(graph, at: time) : graph, into: output, width: w)
          cmd.waitUntilCompleted()
          if let error = cmd.error { throw error }
          guard
            adaptor.append(
              pixel, withPresentationTime: CMTime(seconds: time, preferredTimescale: 60000))
          else { throw writer.error ?? Failure("Movie frame") }
          if hasAudio {
            for chunk in frame.audio ?? []
            where chunk.valid && chunk.time >= first.time && chunk.time > lastAudio
              && abs(chunk.time - frame.time) < 0.4
            {
              try wait(audio)
              guard audio.append(try sample(chunk, origin: first.time)) else {
                throw writer.error ?? Failure("Movie audio")
              }
              lastAudio = chunk.time
            }
          }
        }
      }
      video.markAsFinished()
      if hasAudio { audio.markAsFinished() }
      writer.endSession(atSourceTime: CMTime(seconds: previous + 1 / 30, preferredTimescale: 60000))
      await writer.finishWriting()
      guard writer.status == .completed else { throw writer.error ?? Failure("Movie finalization") }
    }
  }
#endif
