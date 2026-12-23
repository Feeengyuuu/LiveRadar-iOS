import Foundation
import Observation
import RadarKit
@preconcurrency import Translation

struct TalkOptions: Codable, Equatable {
    /// What comments are translated into.
    var target = CaptionTarget.none
    /// The chat shows what was written above its translation. A flying comment has room for one of them.
    var original = true
}

/// Translates the comments of one room on the device, with the system's own translator.
@Observable final class Interpreter {
    /// Set while the system has to fetch a language first. The screen passes it on, because only a view may ask.
    private(set) var request: TranslationSession.Configuration?
    private(set) var hint: String?
    static var available: Bool { if #available(iOS 26, *) { true } else { false } }

    private struct Job { let words: String, since: Date, done: (String) -> Void }
    @ObservationIgnored private var jobs: [String: [Job]] = [:]
    @ObservationIgnored private var workers: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var ready: [String: String] = [:]
    @ObservationIgnored private var refused = Set<String>()
    @ObservationIgnored private var seen: [String: Int] = [:]
    @ObservationIgnored private var target: String?

    /// Whether a translation of this comment can be hoped for. `done` is called once it is there, which may be at once.
    func translate(_ message: ChatMessage, into target: String, expected: String, done: @escaping (String) -> Void) -> Bool {
        guard #available(iOS 26, *) else { return false }
        if self.target != target { stop(); self.target = target }
        let words = Tongue.words(message)
        guard words.count < 400, let from = Tongue.of(words, expected: expected), from != target else { return false }
        if let known = ready[words] { done(known); return true }
        #if DEBUG
        // `-fakeTalk YES`: the simulator has no translator.
        if UserDefaults.standard.bool(forKey: "fakeTalk") { Task { try? await Task.sleep(for: .milliseconds(300)); done("这是译文：\(words.count) 个字符") }; return true }
        #endif
        guard !refused.contains(from) else { return false }
        seen[from, default: 0] += 1
        // A stray comment in another language is no reason to ask for a download.
        guard from == expected || seen[from]! >= 5 || workers[from] != nil else { return false }
        jobs[from, default: []].append(Job(words: words, since: .now, done: done))
        if workers[from] == nil { workers[from] = Task { [weak self] in await self?.work(from, target) } }
        return true
    }

    func stop() {
        guard target != nil else { return }
        workers.values.forEach { $0.cancel() }
        (workers, jobs, ready, refused, seen) = ([:], [:], [:], [], [:])
        (request, hint, target) = (nil, nil, nil)
    }

    /// The system finished asking about, or fetching, a language.
    func requestDone(_ done: TranslationSession.Configuration?) { if request == done { request = nil } }

    @available(iOS 26, *) private func work(_ from: String, _ to: String) async {
        let source = Locale.Language(identifier: from), target = Locale.Language(identifier: to)
        guard await prepared(source, target) else {
            guard !Task.isCancelled else { return }
            refused.insert(from)
            jobs[from] = nil
            workers[from] = nil
            return
        }
        nonisolated(unsafe) let session = TranslationSession(installedSource: source, target: target)
        while !Task.isCancelled {
            // In a room that writes faster than this works, the newest count.
            let some = (jobs[from] ?? []).filter { $0.since.timeIntervalSinceNow > -8 }.suffix(24)
            jobs[from] = nil
            guard !some.isEmpty else { try? await Task.sleep(for: .milliseconds(120)); continue }
            let each = Array(Set(some.map(\.words)))
            let answers = try? await session.translations(from: Self.requests(each))
            guard !Task.isCancelled else { return }
            guard let answers else { try? await Task.sleep(for: .milliseconds(500)); continue }
            if ready.count > 600 { ready = [:] }
            for answer in answers { if let at = answer.clientIdentifier.flatMap(Int.init), each.indices.contains(at) { ready[each[at]] = answer.targetText } }
            for one in some { if let text = ready[one.words], text != one.words { one.done(text) } }
        }
    }

    nonisolated private static func requests(_ each: [String]) -> sending [TranslationSession.Request] { each.enumerated().map { .init(sourceText: $0.element, clientIdentifier: String($0.offset)) } }

    @available(iOS 26, *) private func prepared(_ source: Locale.Language, _ target: Locale.Language) async -> Bool {
        switch await LanguageAvailability().status(from: source, to: target) {
        case .installed: return true
        case .supported:
            let wanted = TranslationSession.Configuration(source: source, target: target)
            // One question at a time.
            while request != nil { try? await Task.sleep(for: .milliseconds(300)); if Task.isCancelled { return false } }
            request = wanted
            while request == wanted { try? await Task.sleep(for: .milliseconds(300)); if Task.isCancelled { return false } }
            if await LanguageAvailability().status(from: source, to: target) == .installed { return true }
            say("没有下载翻译语言包，弹幕显示原文")
            return false
        default: return false
        }
    }

    private func say(_ text: String) {
        hint = text
        Task { try? await Task.sleep(for: .seconds(5)); if hint == text { hint = nil } }
    }
}
