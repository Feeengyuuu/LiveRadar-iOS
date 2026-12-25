import CoreMedia
import Foundation

/// Builds the system's media types from demuxed packets.
enum Samples {
    static func format(_ codec: VideoCodec, _ sets: [[UInt8]], length: Int) -> CMVideoFormatDescription? {
        guard !sets.isEmpty else { return nil }
        let sizes = sets.map(\.count)
        let joined = sets.flatMap { $0 }
        var format: CMFormatDescription?
        let status = joined.withUnsafeBufferPointer { all -> OSStatus in
            var pointers = [UnsafePointer<UInt8>](), at = 0
            for size in sizes { pointers.append(all.baseAddress! + at); at += size }
            return codec == .h264
                ? CMVideoFormatDescriptionCreateFromH264ParameterSets(allocator: nil, parameterSetCount: sizes.count, parameterSetPointers: pointers,
                                                                      parameterSetSizes: sizes, nalUnitHeaderLength: Int32(length), formatDescriptionOut: &format)
                : CMVideoFormatDescriptionCreateFromHEVCParameterSets(allocator: nil, parameterSetCount: sizes.count, parameterSetPointers: pointers,
                                                                      parameterSetSizes: sizes, nalUnitHeaderLength: Int32(length), extensions: nil, formatDescriptionOut: &format)
        }
        return status == noErr ? format : nil
    }

    /// What the decoder has to know before the first picture, from the stream's opening.
    static func sets(_ codec: VideoCodec, _ setup: [UInt8]) -> (length: Int, sets: [[UInt8]])? { codec == .h264 ? avcSets(setup) : hevcSets(setup) }

    private static func kind(_ codec: VideoCodec, _ first: UInt8) -> UInt8 { codec == .h264 ? first & 31 : first >> 1 & 63 }

    /// Whole pictures may carry that knowledge themselves. Recordings played one after another change it there and nowhere else.
    static func renewed(_ old: [[UInt8]], by data: [UInt8], _ codec: VideoCodec, length: Int) -> [[UInt8]] {
        var found = [[UInt8]](), at = 0
        while at + length < data.count {
            let size = data[at..<(at + length)].reduce(0) { $0 << 8 | Int($1) }, start = at + length
            guard size > 0, start + size <= data.count else { return old }
            let kind = kind(codec, data[start])
            if codec == .h264 ? kind == 7 || kind == 8 : (32...34).contains(kind) {
                let unit = Array(data[start..<start + size])
                if !found.contains(unit) { found.append(unit) }
            }
            at = start + size
        }
        let kinds = Set(found.map { kind(codec, $0[0]) })
        return (old.filter { !kinds.contains(kind(codec, $0[0])) } + found).sorted { kind(codec, $0[0]) < kind(codec, $1[0]) }
    }

    static func avcSets(_ bytes: [UInt8]) -> (length: Int, sets: [[UInt8]])? {
        var reader = ByteReader(bytes)
        guard (try? reader.skip(4)) != nil, let size = try? reader.u8(), let count = try? reader.u8() else { return nil }
        var sets = [[UInt8]]()
        do {
            for _ in 0..<(count & 31) { sets.append(try reader.take(Int(try reader.be(2)))) }
            for _ in 0..<(try reader.u8()) { sets.append(try reader.take(Int(try reader.be(2)))) }
        } catch { return nil }
        return (Int(size & 3) + 1, sets.filter { !$0.isEmpty })
    }

    static func hevcSets(_ bytes: [UInt8]) -> (length: Int, sets: [[UInt8]])? {
        var reader = ByteReader(bytes), sets = [[UInt8]]()
        do {
            try reader.skip(21)
            let size = try reader.u8()
            for _ in 0..<(try reader.u8()) {
                let type = try reader.u8() & 0x3F
                for _ in 0..<(try reader.be(2)) {
                    let unit = try reader.take(Int(try reader.be(2)))
                    if (32...34).contains(type), !unit.isEmpty { sets.append(unit) }
                }
            }
            return (Int(size & 3) + 1, sets)
        } catch { return nil }
    }

    static func audioFormat(_ setup: AACSetup, _ config: [UInt8]) -> CMAudioFormatDescription? {
        var basic = AudioStreamBasicDescription(
            mSampleRate: setup.rate, mFormatID: setup.highEfficiency ? kAudioFormatMPEG4AAC_HE : kAudioFormatMPEG4AAC, mFormatFlags: 0,
            mBytesPerPacket: 0, mFramesPerPacket: setup.highEfficiency ? 2048 : 1024, mBytesPerFrame: 0,
            mChannelsPerFrame: UInt32(setup.channels), mBitsPerChannel: 0, mReserved: 0)
        let cookie = esds(config)
        var format: CMAudioFormatDescription?
        let status = CMAudioFormatDescriptionCreate(allocator: nil, asbd: &basic, layoutSize: 0, layout: nil, magicCookieSize: cookie.count,
                                                    magicCookie: cookie, extensions: nil, formatDescriptionOut: &format)
        return status == noErr ? format : nil
    }

    /// The MPEG-4 descriptor that Apple's AAC decoder takes as its cookie.
    static func esds(_ config: [UInt8]) -> [UInt8] {
        func item(_ tag: UInt8, _ body: [UInt8]) -> [UInt8] { [tag, 0x80, 0x80, 0x80, UInt8(min(127, body.count))] + body }
        let decoder: [UInt8] = [0x40, 0x15, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0] + item(5, config)
        return item(3, [0, 0, 0] + item(4, decoder) + item(6, [2]))
    }

    /// Keeps only the picture itself. Huya's extra units make some decoders refuse every frame.
    static func slices(_ data: [UInt8], _ codec: VideoCodec, length: Int) -> [UInt8] {
        var out = [UInt8](), at = 0
        out.reserveCapacity(data.count)
        while at + length < data.count {
            let size = data[at..<(at + length)].reduce(0) { $0 << 8 | Int($1) }, end = at + length + size
            // Anything that does not add up is left for the decoder to judge.
            guard size > 0, end <= data.count else { return data }
            let kind = kind(codec, data[at + length])
            if codec == .h264 ? (1...5).contains(kind) : kind < 32 { out += data[at..<end] }
            at = end
        }
        return at == data.count ? out : data
    }

    static func block(_ data: [UInt8]) -> CMBlockBuffer? {
        var block: CMBlockBuffer?
        guard !data.isEmpty,
              CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: data.count, blockAllocator: nil, customBlockSource: nil,
                                                 offsetToData: 0, dataLength: data.count, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == noErr,
              let block, CMBlockBufferReplaceDataBytes(with: data, blockBuffer: block, offsetIntoDestination: 0, dataLength: data.count) == noErr else { return nil }
        return block
    }

    static func video(_ data: [UInt8], _ format: CMVideoFormatDescription, dts: CMTime, pts: CMTime, key: Bool) -> CMSampleBuffer? {
        guard let block = block(data) else { return nil }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: pts, decodeTimeStamp: dts)
        var size = data.count, sample: CMSampleBuffer?
        guard CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 1,
                                        sampleTimingArray: &timing, sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample) == noErr, let sample else { return nil }
        if !key, let list = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as? [NSMutableDictionary] {
            list.first?[kCMSampleAttachmentKey_NotSync as NSString] = true
            list.first?[kCMSampleAttachmentKey_DependsOnOthers as NSString] = true
        }
        return sample
    }

    /// The same picture, to be decoded for the sake of those after it and not shown.
    static func unseen(_ sample: CMSampleBuffer) -> CMSampleBuffer {
        guard let copy = try? CMSampleBuffer(copying: sample), let list = CMSampleBufferGetSampleAttachmentsArray(copy, createIfNecessary: true) as? [NSMutableDictionary] else { return sample }
        list.first?[kCMSampleAttachmentKey_DoNotDisplay as NSString] = true
        return copy
    }

    /// Where decoding has to begin for the picture at `time`: the last whole one until then. Nil when there is none.
    static func whole(_ pictures: [(time: Double, key: Bool)], before time: Double) -> Int? { pictures.lastIndex { $0.key && $0.time <= time + 0.001 } }

    static func audio(_ data: [UInt8], _ format: CMAudioFormatDescription, pts: CMTime) -> CMSampleBuffer? {
        guard let block = block(data) else { return nil }
        var packet = AudioStreamPacketDescription(mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: UInt32(data.count)), sample: CMSampleBuffer?
        guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1,
                                                                   presentationTimeStamp: pts, packetDescriptions: &packet, sampleBufferOut: &sample) == noErr else { return nil }
        return sample
    }
}

/// Live streams restart their clocks, skip and jitter. This keeps one steady timeline.
public struct Timeline: Sendable {
    private var shift: Int?
    private var last = 0
    public init() {}

    /// The time to use for a packet stamped `dts`, in milliseconds from the start.
    public mutating func place(_ dts: Int) -> Int {
        guard let shift else {
            self.shift = -dts
            last = 0
            return 0
        }
        var time = dts + shift
        if time > last + 3000 || time < last - 1500 {
            self.shift = shift + last + 20 - time
            time = last + 20
        }
        last = max(last, time)
        return time
    }
}
