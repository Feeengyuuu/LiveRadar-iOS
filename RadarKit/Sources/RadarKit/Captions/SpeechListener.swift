import AVFoundation
import Foundation
import Speech
import Synchronization

public enum SpokenLanguage: String, Codable, Sendable, CaseIterable, Identifiable {
    case mandarin = "普通话", cantonese = "粤语", english = "英语", japanese = "日语", korean = "韩语"
    public var id: Self { self }
    public var locale: Locale {
        let code = switch self { case .mandarin: "zh-CN"; case .cantonese: "yue-CN"; case .english: "en-US"; case .japanese: "ja-JP"; case .korean: "ko-KR" }
        return Locale(identifier: code)
    }
    /// For translation, where Cantonese is written Chinese already.
    public var written: String { switch self { case .mandarin, .cantonese: "zh-Hans"; case .english: "en"; case .japanese: "ja"; case .korean: "ko" } }

    /// From what a platform says about a room, such as `EN`, `zh-hk` or `English`.
    public init?(_ code: String) {
        let low = code.lowercased()
        switch low {
        case "chinese", "mandarin": self = .mandarin
        case "cantonese": self = .cantonese
        case _ where low.hasPrefix("zh-hk") || low.hasPrefix("yue"): self = .cantonese
        case _ where low.hasPrefix("zh"): self = .mandarin
        case _ where low.hasPrefix("en"): self = .english
        case _ where low.hasPrefix("ja"): self = .japanese
        case _ where low.hasPrefix("ko"): self = .korean
        default: return nil
        }
    }
}

/// Turns the sound of a stream into words, on the device.
@available(iOS 26, macOS 26, *)
public actor SpeechListener {
    public static var available: Bool { SpeechTranscriber.isAvailable }
    /// How many can listen at once. The system stops at about two, and only from version 27 on may an app go further.
    public static var most: Int { if #available(iOS 27, macOS 27, *) { Mosaic.most } else { 2 } }
    /// The languages that are being listened to, once for every listener.
    private static let busy = Mutex<[Locale]>([])

    private let language: SpokenLanguage
    /// Others listen at the same time.
    private let crowded: Bool
    private var held: Locale?
    private var analyzer: SpeechAnalyzer?
    private var decoder: SoundDecoder?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var reader: Task<Void, Never>?
    private var rate = 16000.0, fed = 0.0
    /// Where the recogniser's own clock, which only counts sound, stands on the stream's clock.
    private var marks = [(fed: Double, time: Double)]()

    public init(_ language: SpokenLanguage, crowded: Bool = false) { self.language = language; self.crowded = crowded }

    private var options: SpeechAnalyzer.Options {
        if #available(iOS 27, macOS 27, *) { return .init(priority: .userInitiated, modelRetention: .whileInUse, ignoresResourceLimits: crowded) }
        return .init(priority: .userInitiated, modelRetention: .whileInUse)
    }

    private static func transcriber(_ locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [.audioTimeRange])
    }

    /// `progress` is called while the system fetches the language, which happens once.
    public func start(progress: @escaping @Sendable (Double) -> Void) async throws -> AsyncThrowingStream<Heard, any Error> {
        guard Self.available, let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language.locale) else { throw LiveError.unsupported("\(language.rawValue)的语音识别") }
        held = locale
        Self.busy.withLock { $0.append(locale) }
        let words = Self.transcriber(locale)
        if let fetch = try await AssetInventory.assetInstallationRequest(supporting: [words]) {
            progress(0)
            // The system keeps only a few languages for each app. Those of the other rooms stay.
            let kept = await AssetInventory.reservedLocales
            if kept.count >= AssetInventory.maximumReservedLocales {
                let used = Set(Self.busy.withLock { $0.map { $0.identifier(.bcp47) } })
                for old in kept where !used.contains(old.identifier(.bcp47)) { await AssetInventory.release(reservedLocale: old) }
            }
            let watch = Task { while !Task.isCancelled { progress(fetch.progress.fractionCompleted); try? await Task.sleep(for: .milliseconds(500)) } }
            defer { watch.cancel() }
            try await fetch.downloadAndInstall()
        }
        try Task.checkCancellation()
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [words]) else { throw LiveError.unsupported("\(language.rawValue)的语音识别") }
        rate = format.sampleRate
        decoder = SoundDecoder(output: format)
        let analyzer = SpeechAnalyzer(modules: [words], options: options)
        try await analyzer.prepareToAnalyze(in: format)
        let (sound, input) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingNewest(600))
        try await analyzer.start(inputSequence: sound)
        self.analyzer = analyzer
        self.input = input
        let (out, give) = AsyncThrowingStream<Heard, any Error>.makeStream()
        reader = Task { [weak self] in
            do {
                for try await result in words.results {
                    guard let self else { break }
                    give.yield(Heard(await self.place(result.text, result.range), final: result.isFinal))
                }
                give.finish()
            } catch { give.finish(throwing: error) }
        }
        return out
    }

    public func hear(_ packets: [SoundPacket]) {
        guard let input, let decoder else { return }
        for packet in packets {
            guard let sound = decoder.decode(packet) else { continue }
            let time = packet.time
            if marks.last.map({ abs(time - ($0.time + fed - $0.fed)) > 0.15 }) ?? true {
                marks.append((fed, time))
                if marks.count > 40 { marks.removeFirst(20) }
            }
            fed += Double(sound.frameLength) / rate
            input.yield(AnalyzerInput(buffer: sound))
        }
    }

    public func stop() async {
        if let held { Self.busy.withLock { if let index = $0.firstIndex(of: held) { $0.remove(at: index) } } }
        held = nil
        input?.finish()
        input = nil
        reader?.cancel()
        await analyzer?.cancelAndFinishNow()
        analyzer = nil
    }

    private func time(_ fed: Double) -> Double {
        let mark = marks.last { $0.fed <= fed + 0.001 } ?? marks.first ?? (0, 0)
        return mark.time + fed - mark.fed
    }

    private func place(_ text: AttributedString, _ range: CMTimeRange) -> [Spoken] {
        var words = [Spoken]()
        for run in text.runs {
            let part = String(text[run.range].characters)
            if let when = run.audioTimeRange { words.append(Spoken(part, time(when.start.seconds), time(when.end.seconds))) }
            else if words.isEmpty { words.append(Spoken(part, time(range.start.seconds), time(range.start.seconds))) }
            else { words[words.count - 1].text += part }
        }
        return words
    }
}
