import Compression
import DepthPacking
import Foundation
import Metal
import VideoToolbox

private func check(_ code: OSStatus) throws {
  if code != noErr { throw Failure("VideoToolbox \(code)") }
}
extension Frame {
  public mutating func encodeDepth(_ raw: Data) throws {
    guard (1...1024).contains(dw), (1...1024).contains(dh), raw.count == dw * dh * 4 else {
      throw Failure("Depth dimensions")
    }
    let delta = try DepthCodec.pack(DepthCodec.transform(raw))
    let standard = try DepthCodec.pack(raw)
    predictedDepth = delta.count < standard.count ? true : nil
    depth = predictedDepth == true ? delta : standard
  }
  public func depthBytes() throws -> Data {
    guard (1...1024).contains(dw), (1...1024).contains(dh) else {
      throw Failure("Depth dimensions")
    }
    let raw = try DepthCodec.unpack(depth, count: dw * dh * 4)
    return predictedDepth == true ? try DepthCodec.transform(raw, inverse: true) : raw
  }
  public func canonical() throws -> Frame {
    guard predictedDepth == true else { return self }
    var f = self
    f.depth = try DepthCodec.pack(depthBytes())
    f.predictedDepth = nil
    return f
  }
}
public enum DepthCodec {
  public static func transform(_ bytes: Data, inverse: Bool = false) throws -> Data {
    guard bytes.count > 0, bytes.count % 4 == 0, bytes.count <= 4_194_304 else {
      throw Failure("Invalid Float32 buffer")
    }
    var output = Data(count: bytes.count)
    output.withUnsafeMutableBytes { dst in
      bytes.withUnsafeBytes { src in
        let convert = inverse ? plx_restore : plx_predict
        convert(
          src.bindMemory(to: UInt8.self).baseAddress!, dst.bindMemory(to: UInt8.self).baseAddress!,
          bytes.count / 4)
      }
    }
    return output
  }

  public static func pack(_ bytes: Data) throws -> Data {
    try (bytes as NSData).compressed(using: .lzfse) as Data
  }
  public static func unpack(_ bytes: Data, count: Int) throws -> Data {
    guard (1...4_194_304).contains(count), !bytes.isEmpty else { throw Failure("Depth size") }
    var out = Data(count: count + 1)
    let actual = out.withUnsafeMutableBytes { dst in
      bytes.withUnsafeBytes { src in
        compression_decode_buffer(
          dst.bindMemory(to: UInt8.self).baseAddress!, count + 1,
          src.bindMemory(to: UInt8.self).baseAddress!, bytes.count, nil, COMPRESSION_LZFSE)
      }
    }
    guard actual == count else { throw Failure("Corrupt depth") }
    out.removeLast()
    return out
  }
}

public final class Encoder {
  private var session: VTCompressionSession?
  public init(width: Int, height: Int, rate: Int, fps: Int) throws {
    let options = [kVTVideoEncoderSpecification_EnableLowLatencyRateControl: true] as CFDictionary
    try check(
      VTCompressionSessionCreate(
        allocator: nil, width: Int32(width), height: Int32(height),
        codecType: kCMVideoCodecType_H264, encoderSpecification: options,
        imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: nil, refcon: nil,
        compressionSessionOut: &session))
    guard let session else { throw Failure("Encoder") }
    let settings: [CFString: Any] = [
      kVTCompressionPropertyKey_RealTime: true,
      kVTCompressionPropertyKey_AllowFrameReordering: false,
      kVTCompressionPropertyKey_MaxKeyFrameInterval: 1,
      kVTCompressionPropertyKey_AverageBitRate: rate,
      kVTCompressionPropertyKey_ExpectedFrameRate: fps,
      kVTCompressionPropertyKey_ProfileLevel: kVTProfileLevel_H264_Main_AutoLevel,
    ]
    try check(VTSessionSetProperties(session, propertyDictionary: settings as CFDictionary))
    try check(VTCompressionSessionPrepareToEncodeFrames(session))
  }
  deinit { if let session { VTCompressionSessionInvalidate(session) } }
  public func encode(
    _ image: CVPixelBuffer, pts: CMTime, frame: Frame,
    completion: @escaping (Result<Frame, Error>) -> Void
  ) throws {
    guard let session else { throw Failure("Encoder") }
    try check(
      VTCompressionSessionEncodeFrame(
        session, imageBuffer: image, presentationTimeStamp: pts, duration: .invalid,
        frameProperties: [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary,
        infoFlagsOut: nil
      ) { status, _, sample in
        completion(
          Result {
            try check(status)
            guard let sample, let fmt = sample.formatDescription, let block = sample.dataBuffer
            else { throw Failure("Dropped frame") }
            func parameter(_ i: Int) throws -> Data {
              var ptr: UnsafePointer<UInt8>?
              var count = 0
              try check(
                CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                  fmt, parameterSetIndex: i, parameterSetPointerOut: &ptr,
                  parameterSetSizeOut: &count, parameterSetCountOut: nil,
                  nalUnitHeaderLengthOut: nil))
              return Data(bytes: ptr!, count: count)
            }
            var f = frame
            f.sps = try parameter(0)
            f.pps = try parameter(1)
            let size = CMBlockBufferGetDataLength(block)
            f.rgb = Data(count: size)
            try f.rgb.withUnsafeMutableBytes {
              try check(
                CMBlockBufferCopyDataBytes(
                  block, atOffset: 0, dataLength: size, destination: $0.baseAddress!))
            }
            return f
          })
      })
  }
}

final class Decoder {
  let device: MTLDevice
  var session: VTDecompressionSession?
  var format: CMVideoFormatDescription?
  var cache: CVMetalTextureCache?
  var sps = Data(), pps = Data()
  var last: CVMetalTexture?
  init(_ d: MTLDevice) {
    device = d
    CVMetalTextureCacheCreate(nil, nil, d, nil, &cache)
  }
  deinit { if let session { VTDecompressionSessionInvalidate(session) } }
  func decode(_ f: Frame) throws -> (MTLTexture, MTLTexture) {
    guard !f.sps.isEmpty, !f.pps.isEmpty, let cache else {
      throw Failure("Missing AVC configuration")
    }
    if f.sps != sps || f.pps != pps || session == nil {
      if let session { VTDecompressionSessionInvalidate(session) }
      session = nil
      try f.sps.withUnsafeBytes { a in
        try f.pps.withUnsafeBytes { b in
          let sets = [
            a.bindMemory(to: UInt8.self).baseAddress!, b.bindMemory(to: UInt8.self).baseAddress!,
          ]
          try check(
            CMVideoFormatDescriptionCreateFromH264ParameterSets(
              allocator: nil, parameterSetCount: 2, parameterSetPointers: sets,
              parameterSetSizes: [a.count, b.count], nalUnitHeaderLength: 4,
              formatDescriptionOut: &format))
        }
      }
      guard let format, format.dimensions.width == f.width, format.dimensions.height == f.height
      else { throw Failure("Invalid SPS dimensions") }
      let attrs =
        [
          kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
          kCVPixelBufferMetalCompatibilityKey: true,
        ] as CFDictionary
      try check(
        VTDecompressionSessionCreate(
          allocator: nil, formatDescription: format, decoderSpecification: nil,
          imageBufferAttributes: attrs, outputCallback: nil, decompressionSessionOut: &session))
      sps = f.sps
      pps = f.pps
    }
    guard let session, let format else { throw Failure("Decoder") }
    var block: CMBlockBuffer?
    try check(
      CMBlockBufferCreateWithMemoryBlock(
        allocator: nil, memoryBlock: nil, blockLength: f.rgb.count, blockAllocator: nil,
        customBlockSource: nil, offsetToData: 0, dataLength: f.rgb.count, flags: 0,
        blockBufferOut: &block))
    try f.rgb.withUnsafeBytes {
      try check(
        CMBlockBufferReplaceDataBytes(
          with: $0.baseAddress!, blockBuffer: block!, offsetIntoDestination: 0, dataLength: $0.count
        ))
    }
    var sample: CMSampleBuffer?
    try check(
      CMSampleBufferCreateReady(
        allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1,
        sampleTimingEntryCount: 0, sampleTimingArray: nil, sampleSizeEntryCount: 1,
        sampleSizeArray: [f.rgb.count], sampleBufferOut: &sample))
    var pixel: CVPixelBuffer?
    try check(
      VTDecompressionSessionDecodeFrame(
        session, sampleBuffer: sample!, flags: [], infoFlagsOut: nil
      ) { _, _, img, _, _ in pixel = img })
    guard let pixel else { throw Failure("AVC decode error") }
    var wrapped: CVMetalTexture?
    try check(
      CVMetalTextureCacheCreateTextureFromImage(
        nil, cache, pixel, nil, .bgra8Unorm, f.width, f.height, 0, &wrapped))
    guard let wrapped, let rgb = CVMetalTextureGetTexture(wrapped) else {
      throw Failure("Texture cache")
    }
    last = wrapped
    let d = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: .r32Float, width: f.dw, height: f.dh, mipmapped: false)
    let z = device.makeTexture(descriptor: d)!
    let bytes = try f.depthBytes()
    bytes.withUnsafeBytes {
      z.replace(
        region: MTLRegionMake2D(0, 0, f.dw, f.dh), mipmapLevel: 0, withBytes: $0.baseAddress!,
        bytesPerRow: f.dw * 4)
    }
    return (rgb, z)
  }
}
