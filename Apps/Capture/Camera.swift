import AVFoundation
import CoreMotion
import Parallax

enum Profile: String, CaseIterable {
  case economy = "Economy"
  case balanced = "Balanced"
  case high = "High Quality"
  case experimental = "Experimental"
  var index: Int { Self.allCases.firstIndex(of: self)! }
  var width: Int { [640, 1280, 1920, 1920][index] }
  var fps: Int { [15, 30, 30, 60][index] }
  var bitrate: Int { [3, 6, 18, 30][index] * 1_000_000 }
}

final class Camera: NSObject, AVCaptureDataOutputSynchronizerDelegate,
  AVCaptureAudioDataOutputSampleBufferDelegate
{
  let queue = DispatchQueue(label: "local.parallax.camera", qos: .userInitiated)
  let motion = CMMotionManager()
  var session: AVCaptureSession?
  var device: AVCaptureDevice?
  var sync: AVCaptureDataOutputSynchronizer?
  var video = AVCaptureVideoDataOutput()
  var depth = AVCaptureDepthDataOutput()
  var encoder: Parallax.Encoder?
  var sequence: UInt64 = 0
  var profile = Profile.balanced
  var result: (Result<Frame, Error>) -> Void = { _ in }
  var configured: (String, Bool, Bool) -> Void = { _, _, _ in }
  let pending = DispatchSemaphore(value: 3)
  var mic = AVCaptureAudioDataOutput()
  var pairs = DepthPairing<(CMSampleBuffer, Double, CMDeviceMotion?)>(fps: 30)
  var sounds = [Sound]()
  var request = UUID()
  func start(_ profile: Profile, microphone: Bool) {
    let id = UUID()
    queue.async { self.request = id }
    AVCaptureDevice.requestAccess(for: .video) { allowed in
      let begin: (Bool) -> Void = { granted in
        self.queue.async {
          guard self.request == id else { return }
          do {
            guard !microphone || granted else { throw Failure("Microphone denied · disable Mic") }
            guard allowed else { throw Failure("Camera access denied") }
            try self.configure(profile, microphone: microphone)
          } catch {
            self.cleanup()
            self.result(.failure(error))
          }
        }
      }
      if microphone {
        AVCaptureDevice.requestAccess(for: .audio, completionHandler: begin)
      } else {
        begin(false)
      }
    }
  }
  func cleanup() {
    request = UUID()
    pairs = DepthPairing(fps: 30)
    sounds.removeAll()
    session?.stopRunning()
    motion.stopDeviceMotionUpdates()
    session = nil
    sync = nil
    device = nil
    encoder = nil
  }
  func stop() { queue.async { self.cleanup() } }
  func lock(_ exposure: Bool, _ focus: Bool) {
    queue.async {
      guard let d = self.device else { return }
      do {
        try d.lockForConfiguration()
        defer { d.unlockForConfiguration() }
        let a: AVCaptureDevice.ExposureMode = exposure ? .locked : .continuousAutoExposure
        let b: AVCaptureDevice.FocusMode = focus ? .locked : .continuousAutoFocus
        if d.isExposureModeSupported(a) { d.exposureMode = a }
        if d.isFocusModeSupported(b) { d.focusMode = b }
      } catch { self.result(.failure(error)) }
    }
  }
  private func configure(_ p: Profile, microphone: Bool) throws {
    guard let d = AVCaptureDevice.default(.builtInLiDARDepthCamera, for: .video, position: .back)
    else { throw Failure("LiDAR unavailable · use Simulation") }
    let s = AVCaptureSession()
    let input = try AVCaptureDeviceInput(device: d)
    guard s.canAddInput(input) else { throw Failure("Camera input") }
    s.addInput(input)
    if microphone {
      guard let audio = AVCaptureDevice.default(for: .audio) else {
        throw Failure("Microphone unavailable")
      }
      let audioIn = try AVCaptureDeviceInput(device: audio)
      guard s.canAddInput(audioIn) else { throw Failure("Microphone input") }
      s.addInput(audioIn)
      mic = AVCaptureAudioDataOutput()
      guard s.canAddOutput(mic) else { throw Failure("Microphone output") }
      s.addOutput(mic)
      mic.setSampleBufferDelegate(self, queue: queue)
    }
    s.sessionPreset = .inputPriority
    var best: (AVCaptureDevice.Format, AVCaptureDevice.Format, Int)?
    var score = Int.max
    for v in d.formats where !v.isVideoBinned {
      let dims = v.formatDescription.dimensions
      guard dims.width <= 1920, dims.height <= 1440,
        v.formatDescription.mediaSubType.rawValue == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
      else { continue }
      for z in v.supportedDepthDataFormats
      where z.formatDescription.mediaSubType.rawValue == kCVPixelFormatType_DepthFloat16
        || z.formatDescription.mediaSubType.rawValue == kCVPixelFormatType_DepthFloat32
      {
        let dw = Int(z.formatDescription.dimensions.width)
        guard dw <= 1024 else { continue }
        for rate in [60, 30, 24, 20, 15] where rate <= p.fps {
          guard
            [v, z].allSatisfy({ format in
              format.videoSupportedFrameRateRanges.contains {
                $0.minFrameRate <= Double(rate) && $0.maxFrameRate >= Double(rate)
              }
            })
          else { continue }
          let cost =
            abs(Int(dims.width) - p.width) * 10 + abs(rate - p.fps) * 250
            + abs(dw - [160, 256, 640, 768][p.index])
          if cost < score {
            best = (v, z, rate)
            score = cost
          }
        }
      }
    }
    guard let (v, z, fps) = best else { throw Failure("No matching RGB-D format") }
    try d.lockForConfiguration()
    d.activeFormat = v
    d.activeDepthDataFormat = z
    let duration = CMTime(value: 1, timescale: Int32(fps))
    d.activeVideoMinFrameDuration = duration
    d.activeVideoMaxFrameDuration = duration
    d.activeDepthDataMinFrameDuration = duration
    d.unlockForConfiguration()
    video = AVCaptureVideoDataOutput()
    video.alwaysDiscardsLateVideoFrames = true
    video.videoSettings = [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
    ]
    depth = AVCaptureDepthDataOutput()
    depth.alwaysDiscardsLateDepthData = true
    depth.isFilteringEnabled = false
    guard s.canAddOutput(video) else { throw Failure("Video output") }
    s.addOutput(video)
    guard s.canAddOutput(depth) else { throw Failure("Depth output") }
    s.addOutput(depth)
    depth.connection(with: .depthData)?.isEnabled = true
    let dims = v.formatDescription.dimensions
    encoder = try Parallax.Encoder(
      width: Int(dims.width), height: Int(dims.height), rate: p.bitrate, fps: fps)
    device = d
    session = s
    pairs = DepthPairing(fps: fps)
    profile = p
    sync = AVCaptureDataOutputSynchronizer(dataOutputs: [video, depth])
    sync?.setDelegate(self, queue: queue)
    if motion.isDeviceMotionAvailable { motion.startDeviceMotionUpdates() }
    s.startRunning()
    guard s.isRunning else { throw Failure("Cannot start camera") }
    configured(
      "\(dims.width)×\(dims.height) · Z \(z.formatDescription.dimensions.width) · \(fps) Hz",
      d.isExposureModeSupported(.locked) && d.isExposureModeSupported(.continuousAutoExposure),
      d.isFocusModeSupported(.locked) && d.isFocusModeSupported(.continuousAutoFocus))
  }
  func captureOutput(
    _ output: AVCaptureOutput, didOutput sample: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    guard output === mic, let desc = sample.formatDescription else { return }
    let fmt = AVAudioFormat(cmAudioFormatDescription: desc)
    guard
      let pcm = AVAudioPCMBuffer(
        pcmFormat: fmt, frameCapacity: AVAudioFrameCount(sample.numSamples))
    else { return }
    pcm.frameLength = pcm.frameCapacity
    guard
      CMSampleBufferCopyPCMDataIntoAudioBufferList(
        sample, at: 0, frameCount: Int32(sample.numSamples), into: pcm.mutableAudioBufferList)
        == noErr
    else { return }
    let step = Int(pcm.stride)
    var mono = [Float](repeating: 0, count: sample.numSamples)
    if let ptr = pcm.int16ChannelData?[0] {
      for j in mono.indices { mono[j] = Float(ptr[j * step]) / 32768 }
    } else if let ptr = pcm.floatChannelData?[0] {
      for j in mono.indices { mono[j] = ptr[j * step] }
    } else if let ptr = pcm.int32ChannelData?[0] {
      for j in mono.indices { mono[j] = Float(ptr[j * step]) / 2_147_483_648 }
    } else {
      return
    }
    sounds.append(
      Sound(
        time: sample.presentationTimeStamp.seconds, rate: fmt.sampleRate,
        samples: mono.withUnsafeBytes { Data($0) }))
    if sounds.count > 12 { sounds.removeFirst() }
  }
  func dataOutputSynchronizer(
    _ synchronizer: AVCaptureDataOutputSynchronizer,
    didOutput data: AVCaptureSynchronizedDataCollection
  ) {
    guard synchronizer === sync, let encoder, let d = device else { return }
    if let v = data.synchronizedData(for: video) as? AVCaptureSynchronizedSampleBufferData,
      !v.sampleBufferWasDropped
    {
      pairs.push(
        (v.sampleBuffer, d.exposureDuration.seconds, motion.deviceMotion),
        time: v.sampleBuffer.presentationTimeStamp.seconds)
    }
    guard let z = data.synchronizedData(for: depth) as? AVCaptureSynchronizedDepthData,
      !z.depthDataWasDropped,
      let (sample, exposure, movement) = pairs.take(depthTime: z.timestamp.seconds),
      let pixel = sample.imageBuffer, pending.wait(timeout: .now()) == .success
    else { return }
    do {
      sequence += 1
      let pts = sample.presentationTimeStamp
      let depthData = z.depthData.converting(toDepthDataType: kCVPixelFormatType_DepthFloat32)
      let map = depthData.depthDataMap
      var f = Frame(sequence, scene: -1)
      f.width = CVPixelBufferGetWidth(pixel)
      f.height = CVPixelBufferGetHeight(pixel)
      f.dw = CVPixelBufferGetWidth(map)
      f.dh = CVPixelBufferGetHeight(map)
      f.time = pts.seconds
      f.orientation = "landscapeRight"
      f.depthTime = z.timestamp.seconds
      let audio = sounds.prefix { $0.time <= f.time }
      f.audio = audio.isEmpty ? nil : Array(audio)
      sounds.removeFirst(audio.count)
      f.exposure = exposure
      f.profile = profile.rawValue
      f.device = d.localizedName
      if let m = movement {
        let a = m.userAcceleration
        let g = m.rotationRate
        let q = m.attitude.quaternion
        f.motion = [a.x, a.y, a.z, g.x, g.y, g.z, q.x, q.y, q.z, q.w, m.timestamp]
      }
      if let c = depthData.cameraCalibrationData {
        let k = c.intrinsicMatrix
        let w = Float(c.intrinsicMatrixReferenceDimensions.width)
        let h = Float(c.intrinsicMatrixReferenceDimensions.height)
        f.intrinsics = [k[0][0] / w, k[1][1] / h, k[2][0] / w, k[2][1] / h]
      }
      guard CVPixelBufferLockBaseAddress(map, .readOnly) == kCVReturnSuccess else {
        throw Failure("Depth lock")
      }
      defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
      guard let base = CVPixelBufferGetBaseAddress(map) else { throw Failure("Depth buffer") }
      var raw = Data(capacity: f.dw * f.dh * 4)
      for row in 0..<f.dh {
        raw.append(
          base.advanced(by: row * CVPixelBufferGetBytesPerRow(map)).assumingMemoryBound(
            to: UInt8.self), count: f.dw * 4)
      }
      try f.encodeDepth(raw)
      try encoder.encode(pixel, pts: pts, frame: f) { [weak self, pending] output in
        pending.signal()
        self?.result(output)
      }
    } catch {
      pending.signal()
      result(.failure(error))
    }
  }
}
