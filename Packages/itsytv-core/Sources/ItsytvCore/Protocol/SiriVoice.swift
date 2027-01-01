import AVFoundation

/// Companion Siri audio, as the iPhone's own Apple TV remote sends it. tvOS 27 ignores the
/// plain Siri button. Protocol details: https://github.com/JayBeavers/swift-atv (MIT).
enum SiriVoice {
    static let packetsPerEvent = 5

    /// The button is held, without a "Hey Siri" trigger.
    static let hold = OPACK.Value.dictionary([("_vtDurMs", .int(0)), ("_vtTwoShotSec", .int(0))])

    /// `_siA` content: 3 = packets back to back, 4 = linear gain, 5 = size and offset of each.
    static func content(_ packets: [Data]) -> OPACK.Value {
        var audio = Data()
        var sizes: [OPACK.Value] = []
        for packet in packets {
            sizes.append(.dict([
                (key: .int(1), value: .int(Int64(packet.count))),
                (key: .int(2), value: .int(Int64(audio.count))),
            ]))
            audio.append(packet)
        }
        return .dict([
            (key: .int(3), value: .data(audio)),
            (key: .int(4), value: .float64(1)),
            (key: .int(5), value: .array(sizes)),
        ])
    }
}

/// Encodes 16 kHz mono 16-bit PCM into 20 ms Opus packets.
public final class SiriEncoder {
    public static let sampleRate = 16_000.0
    private static let frames = 320
    private let input: AVAudioFormat
    private let output: AVAudioFormat
    private let converter: AVAudioConverter
    private var pending = Data()

    public init?() {
        var opus = AudioStreamBasicDescription(
            mSampleRate: Self.sampleRate, mFormatID: kAudioFormatOpus, mFormatFlags: 0, mBytesPerPacket: 0,
            mFramesPerPacket: UInt32(Self.frames), mBytesPerFrame: 0, mChannelsPerFrame: 1,
            mBitsPerChannel: 0, mReserved: 0
        )
        guard let input = AVAudioFormat(
                  commonFormat: .pcmFormatInt16, sampleRate: Self.sampleRate, channels: 1, interleaved: true
              ),
              let output = AVAudioFormat(streamDescription: &opus),
              let converter = AVAudioConverter(from: input, to: output) else { return nil }
        converter.bitRate = 24_000
        self.input = input
        self.output = output
        self.converter = converter
    }

    /// Adds PCM and returns the packets completed so far.
    public func encode(_ pcm: Data) -> [Data] {
        pending.append(pcm)
        let size = Self.frames * 2
        var packets: [Data] = []
        while pending.count >= size {
            packets += convert(Data(pending.prefix(size)))
            pending = Data(pending.dropFirst(size))
        }
        return packets
    }

    /// Pads the rest with silence and pushes out the encoder's delay.
    public func flush() -> [Data] {
        let size = Self.frames * 2
        return encode(Data(count: size - pending.count % size + size * 2))
    }

    private func convert(_ frame: Data) -> [Data] {
        guard let source = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: AVAudioFrameCount(Self.frames)),
              let samples = source.int16ChannelData?[0] else { return [] }
        source.frameLength = AVAudioFrameCount(Self.frames)
        frame.withUnsafeBytes { UnsafeMutableRawPointer(samples).copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
        var consumed = false
        var packets: [Data] = []
        while true {
            let result = AVAudioCompressedBuffer(
                format: output, packetCapacity: 1, maximumPacketSize: max(1500, converter.maximumOutputPacketSize)
            )
            var error: NSError?
            let status = converter.convert(to: result, error: &error) { _, state in
                guard !consumed else { state.pointee = .noDataNow; return nil }
                consumed = true
                state.pointee = .haveData
                return source
            }
            guard status != .error, result.packetCount > 0, result.byteLength > 0 else { return packets }
            packets.append(Data(bytes: result.data, count: Int(result.byteLength)))
            guard status == .haveData else { return packets }
        }
    }
}
