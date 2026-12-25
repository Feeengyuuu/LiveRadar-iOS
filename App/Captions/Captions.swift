import Foundation
import Observation
import RadarKit
import Speech
@preconcurrency import Translation

enum CaptionTarget: String, Codable, CaseIterable, Identifiable {
    case none = "不翻译", chinese = "中文", english = "英语"
    var id: Self { self }
    var code: String? { switch self { case .none: nil; case .chinese: "zh-Hans"; case .english: "en" } }
}

struct CaptionOptions: Codable, Equatable {
    var on = false
    var target = CaptionTarget.chinese
    /// Shows what was said below its translation.
    var original = true
    var size = 20.0
    /// Languages chosen by hand, by room.
    var languages: [String: SpokenLanguage] = [:]
}

/// Live captions for one room: listens to its sound, on the device, and keeps the words in step with the picture.
@Observable final class Captions {
    struct Shown: Equatable { var line: String, below: String? }
    private(set) var shown: Shown?
    private(set) var note: String?
    /// Said for a moment beside the captions.
    private(set) var hint: String? { didSet { if let hint { Task { try? await Task.sleep(for: .seconds(6)); if self.hint == hint { self.hint = nil } } } } }
    /// Set while the system has to fetch a translation first. The screen passes it on, because only a view may ask.
    private(set) var request: TranslationSession.Configuration?

    /// Where the sound comes from and where the picture stands.
    struct Feed {
        let id: String
        /// `true` after the sound was lost: its address may have changed.
        let packets: (Bool) -> AsyncThrowingStream<[SoundPacket], any Error>
        let position: () -> Double?
    }
    private struct Setup: Equatable { let feed: String, language: SpokenLanguage, target: String? }
    @ObservationIgnored private var setup: Setup?
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var lines = CaptionLines()
    @ObservationIgnored private var translated: [Int: (from: String, text: String)] = [:]
    @ObservationIgnored private var trail = Trail()
    /// Told every few words how late they come, and nil once nothing listens any more. The picture can then wait a little for them.
    @ObservationIgnored var onLate: ((Double?) -> Void)?
    /// Pairs of languages the system was already asked to fetch in this room.
    @ObservationIgnored private var asked = Set<String>()
    @ObservationIgnored private var lost: (any Error)?
    /// The question about a language pack that is on the screen now. The system shows only one, so the other rooms wait.
    private static var asking: String?

    /// How many rooms can have captions at once.
    static var most: Int { if #available(iOS 26, *) { SpeechListener.most } else { 1 } }

    /// `crowded` while other rooms have captions as well.
    func follow(_ feed: Feed, _ language: SpokenLanguage, _ options: CaptionOptions, crowded: Bool) {
        #if DEBUG
        // `-caption "one|two"` shows a fixed caption, to look at its place.
        if let sample = UserDefaults.standard.string(forKey: "caption")?.split(separator: "|").map(String.init), let first = sample.first {
            shown = options.on ? Shown(line: first, below: sample.count > 1 ? sample[1] : nil) : nil
            return
        }
        #endif
        guard options.on else { return stop() }
        let next = Setup(feed: feed.id, language: language, target: options.target.code == language.written ? nil : options.target.code)
        guard next != setup else { return }
        let waiting = request
        stop()
        // The same question may still be on screen; the next job takes it over or replaces it.
        request = waiting
        setup = next
        guard #available(iOS 26, *), SpeechListener.available else { note = "这台设备不支持本地语音识别"; return }
        job = Task { [weak self] in await self?.keep(feed, next, crowded) }
    }

    /// Also for rooms whose sound cannot be reached.
    func stop(_ why: String? = nil) {
        job?.cancel()
        job = nil
        setup = nil
        shown = nil
        note = why
        hint = nil
        request = nil
        lines = CaptionLines()
        translated = [:]
        trail = Trail()
        onLate?(nil)
    }

    /// The system finished asking about, or fetching, a translation.
    func requestDone(_ done: TranslationSession.Configuration?) { if request == done { request = nil } }

    /// Starts again by itself when the sound or the recogniser fails, for example while the network is away.
    @available(iOS 26, *) private func keep(_ feed: Feed, _ setup: Setup, _ crowded: Bool) async {
        let pauses = [2, 5, 15, 30]
        var tries = 0, again = false
        while !Task.isCancelled {
            let began = ContinuousClock.now
            do { try await run(feed, setup, again, crowded) } catch {
                if Task.isCancelled { return }
                note = (error as? SFSpeechError)?.code == .insufficientResources ? "系统同时识别不了这么多路字幕" : error.localizedDescription
                // Nothing will change that.
                if case LiveError.unsupported = error { return }
            }
            shown = nil
            if ContinuousClock.now - began > .seconds(60) { tries = 0 }
            // A reload of the room may then start them again.
            guard tries < pauses.count else { if self.setup == setup { self.setup = nil }; return }
            try? await Task.sleep(for: .seconds(pauses[tries]))
            tries += 1
            again = true
            if !Task.isCancelled { lines = CaptionLines(); translated = [:] }
        }
    }

    @available(iOS 26, *) private func run(_ feed: Feed, _ setup: Setup, _ again: Bool, _ crowded: Bool) async throws {
        let listener = SpeechListener(setup.language, crowded: crowded), name = setup.language.rawValue
        note = "正在准备字幕"
        lost = nil
        do {
            let heard = try await listener.start { part in
                Task { @MainActor [weak self] in if self?.setup == setup, self?.shown == nil { self?.note = "正在下载\(name)识别 \(Int(part * 100))%" } }
            }
            try Task.checkCancellation()
            note = "正在听"
            let sound = feed.packets(again)
            let feeding = Task { [weak self] in
                do { for try await some in sound { await listener.hear(some) } } catch {
                    if Task.isCancelled { return }
                    // Without sound the recogniser would wait for ever.
                    self?.lost = error
                    await listener.stop()
                }
            }
            let showing = Task { [weak self] in
                while !Task.isCancelled {
                    self?.show(at: feed.position(), setup)
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
            let translating = Task { [weak self] in if let target = setup.target { await self?.translate(setup.language.written, target, feed.position) } }
            var broken: (any Error)?
            await withTaskCancellationHandler {
                do { for try await words in heard { if Task.isCancelled { break }; lines.take(words); note = nil; time(words, feed.position()) } } catch { broken = error }
            } onCancel: { feeding.cancel(); showing.cancel(); translating.cancel(); Task { await listener.stop() } }
            feeding.cancel()
            showing.cancel()
            translating.cancel()
            // The old stream lets go of the sound before a new one asks for it.
            await feeding.value
            if Task.isCancelled { return await listener.stop() }
            if let lost { throw LiveError.unreadable("声音，\(lost.localizedDescription)") }
            if let broken { throw broken }
        } catch {
            await listener.stop()
            throw error
        }
        await listener.stop()
    }

    private func time(_ heard: Heard, _ position: Double?) {
        guard !heard.final, let end = heard.words.last?.end, let position, let late = trail.heard(end, at: position) else { return }
        onLate?(late)
    }

    private func show(at position: Double?, _ setup: Setup) {
        guard let position else { return }
        // Recognition is usually ahead of the picture; its words wait for the voice.
        let now = position + 0.2
        var next: Shown?
        if let line = lines.line(at: now) {
            let said = line.text(until: now)
            if setup.target == nil { next = Shown(line: said, below: nil) } else if let ready = translated[line.id] { next = Shown(line: ready.text, below: Preferences.shared.options.captions.original ? said : nil) } else {
                // The last translation stays for a moment while the next one is on its way.
                if let old = lines.lines.last(where: { $0.id < line.id }), now - old.end < 1.2, let ready = translated[old.id] { next = Shown(line: ready.text, below: Preferences.shared.options.captions.original ? old.text : nil) }
                else { next = Shown(line: said, below: nil) }
            }
        }
        if next != shown { shown = next }
    }

    @available(iOS 26, *) private func translate(_ from: String, _ to: String, _ position: () -> Double?) async {
        let source = Locale.Language(identifier: from), target = Locale.Language(identifier: to)
        switch await LanguageAvailability().status(from: source, to: target) {
        case .installed: break
        case .supported:
            // Asked for once per room; without it the captions stay in the language spoken.
            let pair = from + ">" + to, wanted = TranslationSession.Configuration(source: source, target: target)
            guard !asked.contains(pair) else { hint = "没有下载翻译语言包，先显示原文"; return }
            while let other = Self.asking {
                // The answer to the same question counts for this room too.
                if other == pair { asked.insert(pair) }
                try? await Task.sleep(for: .milliseconds(300))
                if Task.isCancelled { return }
            }
            if !asked.contains(pair) {
                Self.asking = pair
                defer { Self.asking = nil }
                if request != wanted { request = wanted }
                while request == wanted { try? await Task.sleep(for: .milliseconds(300)); if Task.isCancelled { return } }
                asked.insert(pair)
            }
            guard await LanguageAvailability().status(from: source, to: target) == .installed else { hint = "没有下载翻译语言包，先显示原文"; return }
        default: hint = "系统不支持这两种语言之间的翻译"; return
        }
        nonisolated(unsafe) let session = TranslationSession(installedSource: source, target: target)
        while !Task.isCancelled {
            let now = position() ?? 0
            // What is on screen comes first, then what is about to be.
            let open = lines.lines.filter { $0.end > now - 3 && !$0.text.isEmpty && translated[$0.id]?.from != $0.text }
            guard let line = open.first else { try? await Task.sleep(for: .milliseconds(120)); continue }
            let text = line.text
            if let answer = try? await session.translate(text) { translated[line.id] = (text, answer.targetText) } else { try? await Task.sleep(for: .milliseconds(500)) }
            if translated.count > 60 { translated = translated.filter { $0.key > line.id - 20 } }
        }
    }
}
