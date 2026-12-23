import AVFoundation
import CoreImage
import Foundation
import VideoToolbox

/// Downloads a few seconds, decodes them and reports what came out. Used by radar-probe.
public enum StreamCheck {
    public struct Result: Sendable {
        public var codec = "", size = "", received = 0, videoPackets = 0, audioPackets = 0, decoded = 0, failed = 0
        public var firstMedia = 0.0, span = 0.0, audio = ""
        public var jpeg: Data?
    }

    public static func flv(_ source: StreamSource, seconds: Double) async throws -> Result {
        var request = URLRequest(url: source.url)
        for (name, value) in source.headers { request.setValue(value, forHTTPHeaderField: name) }
        let began = Date()
        let (bytes, response) = try await URLSession(configuration: .ephemeral).bytes(for: request)
        guard let code = (response as? HTTPURLResponse)?.statusCode, code == 200 else { throw LiveError.http((response as? HTTPURLResponse)?.statusCode ?? 0) }
        var demuxer = FLVDemuxer(), result = Result(), chunk = Data(), decoder: VTDecompressionSession?, format: CMVideoFormatDescription?
        var first: Int?, last: CVPixelBuffer?
        for try await byte in bytes {
            chunk.append(byte)
            guard chunk.count >= 32_768 else { continue }
            result.received += chunk.count
            for packet in try demuxer.feed(chunk) {
                switch packet {
                case .videoSetup(let codec, let setup):
                    format = Samples.sets(codec, setup).flatMap { Samples.format(codec, $0.sets, length: $0.length) }
                    guard let format else { throw LiveError.unreadable("视频参数") }
                    let size = CMVideoFormatDescriptionGetDimensions(format)
                    result.codec = codec.rawValue
                    result.size = "\(size.width)x\(size.height)"
                    VTDecompressionSessionCreate(allocator: nil, formatDescription: format, decoderSpecification: nil, imageBufferAttributes: nil, outputCallback: nil, decompressionSessionOut: &decoder)
                case .audioSetup(let setup): result.audio = AACSetup(setup).map { "AAC \(Int($0.rate)) Hz ×\($0.channels)\($0.highEfficiency ? " HE" : "")" } ?? "?"
                case .audio: result.audioPackets += 1
                case .video(_, let dts, let pts, let key, let data):
                    if result.videoPackets == 0 { result.firstMedia = Date().timeIntervalSince(began) }
                    result.videoPackets += 1
                    if first == nil { first = dts }
                    result.span = Double(dts - (first ?? dts)) / 1000
                    guard let format, let decoder, let sample = Samples.video(data, format, dts: CMTime(value: Int64(dts), timescale: 1000), pts: CMTime(value: Int64(pts), timescale: 1000), key: key) else { continue }
                    var good = false
                    VTDecompressionSessionDecodeFrame(decoder, sampleBuffer: sample, flags: [], infoFlagsOut: nil) { status, _, image, _, _ in
                        if status == noErr, let image { good = true; last = image }
                    }
                    if good { result.decoded += 1 } else { result.failed += 1 }
                }
            }
            chunk.removeAll(keepingCapacity: true)
            if Date().timeIntervalSince(began) > seconds { break }
        }
        if let last {
            let image = CIImage(cvPixelBuffer: last)
            let scale = 640 / image.extent.width
            result.jpeg = CIContext().jpegRepresentation(of: image.transformed(by: .init(scaleX: scale, y: scale)), colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        }
        return result
    }
}
