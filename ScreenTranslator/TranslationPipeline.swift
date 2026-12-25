//
//  TranslationPipeline.swift
//  ScreenTranslator
//
//  Created by K on 2026/12/23.
//

import Foundation

import NaturalLanguage

enum TranslationTarget: String, CaseIterable {
    case traditionalChinese = "zh-Hant"
    case simplifiedChinese = "zh-Hans"
    case english = "en"
    case japanese = "ja"
    case korean = "ko"
    case spanish = "es"
    case french = "fr"
    case german = "de"
    case portuguese = "pt"
    case italian = "it"

    var names: (String, String) {
        switch self {
        case .traditionalChinese: return ("繁體中文", "Traditional Chinese")
        case .simplifiedChinese: return ("简体中文", "Simplified Chinese")
        case .english: return ("English", "English")
        case .japanese: return ("日本語", "Japanese")
        case .korean: return ("한국어", "Korean")
        case .spanish: return ("Español", "Spanish")
        case .french: return ("Français", "French")
        case .german: return ("Deutsch", "German")
        case .portuguese: return ("Português", "Portuguese")
        case .italian: return ("Italiano", "Italian")
        }
    }
    var displayName: String { names.0 }
    var promptName: String { names.1 }
    static var selected: TranslationTarget {
        get { TranslationTarget(rawValue: UserDefaults.standard.string(forKey: "targetLanguage") ?? "") ?? .traditionalChinese }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "targetLanguage") }
    }
}

enum SourceLanguageMatcher {
    static func isAlreadyTarget(_ text: String, target: TranslationTarget) -> Bool {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        let hypotheses = recognizer.languageHypotheses(withMaximum: 2)
        return (hypotheses[NLLanguage(rawValue: target.rawValue)] ?? 0) >= 0.9
    }
}


@MainActor struct MockTranslationProvider: TranslationProvider {
    func translate(_ text: String, targetLanguage: String) async throws -> String {
        let normalized = text.lowercased().split { $0.isWhitespace }.joined(separator: " ")
        let dictionary = ["hello": "你好（模擬）", "sample pdf": "範例 PDF（模擬）"]
        return targetLanguage == "zh-Hant" ? (dictionary[normalized] ?? "【模擬】" + normalized) : "【模擬 \(targetLanguage)】" + normalized
    }
}

@MainActor final class TranslationCache {
    struct Key: Hashable { let text: String; let target: String; let version: String }
    private let provider: any TranslationProvider
    private var values: [Key: String] = [:]
    private var pending: [Key: Task<String, Error>] = [:]
    init(provider: any TranslationProvider) { self.provider = provider }
    func translate(_ text: String, target: String, version: String) async throws -> String {
        let normalized = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let key = Key(text: normalized, target: target, version: version)
        if let value = values[key] { return value }
        if let task = pending[key] { return try await task.value }
        let provider = provider
        let task = Task { try await provider.translate(text, targetLanguage: target) }
        pending[key] = task
        do {
            let value = try await task.value
            values[key] = value
            pending[key] = nil
            return value
        } catch {
            pending[key] = nil
            throw error
        }
    }
}


@MainActor final class TranslationCoordinator {
    private let cache: TranslationCache
    private let version: String
    private let targetLanguage: () -> TranslationTarget
    private let shouldSkip: (String, TranslationTarget) -> Bool
    private let render: ([RecognizedText]) -> Void
    private var latestItems: [RecognizedText] = []
    private var currentTarget: TranslationTarget?
    private var recentIDs: [UUID] = []
    private var completed: [UUID: (text: String, target: TranslationTarget, value: String)] = [:]
    private var failed: [UUID: String] = [:]
    private var workerRunning = false
    init(cache: TranslationCache, version: String = "mock-1", targetLanguage: @escaping () -> TranslationTarget = { .traditionalChinese }, shouldSkip: @escaping (String, TranslationTarget) -> Bool = { SourceLanguageMatcher.isAlreadyTarget($0, target: $1) }, render: @escaping ([RecognizedText]) -> Void) {
        self.cache = cache
        self.version = version
        self.targetLanguage = targetLanguage
        self.shouldSkip = shouldSkip
        self.render = render
    }
    func targetLanguageDidChange() { update(latestItems) }
    func update(_ items: [RecognizedText]) {
        let target = targetLanguage()
        if currentTarget != target { completed.removeAll(); failed.removeAll(); currentTarget = target }
        let changed = items.filter { item in !latestItems.contains { $0.id == item.id && $0.text == item.text } }.map(\.id)
        recentIDs.removeAll { id in changed.contains(id) || !items.contains { $0.id == id } }
        if !latestItems.isEmpty { recentIDs.insert(contentsOf: changed, at: 0) }
        latestItems = items
        completed = completed.filter { id, result in items.contains { $0.id == id && isSameOrExtended($0.text, from: result.text) } }
        failed = failed.filter { id, source in items.contains { $0.id == id && $0.text == source } }
        renderCurrent()
        startWorker()
    }
    private func isSameOrExtended(_ current: String, from previous: String) -> Bool { let old = previous.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " "); let new = current.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " "); return !old.isEmpty && new.hasPrefix(old) }
    private func renderCurrent() {
        let target = targetLanguage()
        let visible = latestItems.compactMap { item -> RecognizedText? in
            guard let result = completed[item.id], isSameOrExtended(item.text, from: result.text), result.target == target else { return nil }
            var copy = item
            copy.translation = result.value
            return copy
        }
        render(visible)
    }
    private func startWorker() {
        guard !workerRunning else { return }
        workerRunning = true
        Task { [weak self] in
            guard let self else { return }
            while true {
                let target = self.targetLanguage()
                let prioritized = self.recentIDs.compactMap { id in self.latestItems.first { $0.id == id } }
                guard let item = (prioritized + self.latestItems).first(where: { self.completed[$0.id]?.text != $0.text && self.failed[$0.id] != $0.text && !self.shouldSkip($0.text, target) }) else { break }
                let started = ProcessInfo.processInfo.systemUptime
                do {
                    let value = try await self.cache.translate(item.text, target: target.rawValue, version: self.version)
                    if self.targetLanguage() == target && self.latestItems.contains(where: { $0.id == item.id && self.isSameOrExtended($0.text, from: item.text) }) {
                        self.completed[item.id] = (item.text, target, value)
                        self.renderCurrent()
                        LatencyMetrics.shared.record(text: item.text, duration: ProcessInfo.processInfo.systemUptime - started)
                    }
                } catch {
                    if self.targetLanguage() == target && self.latestItems.contains(where: { $0.id == item.id && $0.text == item.text }) { self.failed[item.id] = item.text }
                    print("Translation failed: \(error)")
                }
            }
            self.workerRunning = false
            if self.completed.isEmpty { LatencyMetrics.shared.noTranslation() } else { LatencyMetrics.shared.finishAll() }
        }
    }
}

@MainActor struct OllamaTranslationProvider: TranslationProvider {
    enum ProviderError: Error { case unsupportedLanguage, invalidResponse, httpStatus(Int), emptyResponse }
    private struct Message: Codable { let role: String; let content: String }
    private struct RequestBody: Encodable {
        let model: String
        let stream = false
        let think = false
        let messages: [Message]
    }
    private struct ResponseBody: Decodable { let message: Message }
    private let endpoint: URL
    private let send: (URLRequest) async throws -> (Data, URLResponse)
    private let model: String
    init(endpoint: URL = URL(string: "http://localhost:11434/api/chat")!,
         model: String = "gemma4:latest",
         send: @escaping (URLRequest) async throws -> (Data, URLResponse) = { try await URLSession.shared.data(for: $0) }) {
        self.endpoint = endpoint
        self.send = send
        self.model = model
    }
    func translate(_ text: String, targetLanguage: String) async throws -> String {
        guard let target = TranslationTarget(rawValue: targetLanguage) else { throw ProviderError.unsupportedLanguage }
        let body = RequestBody(model: model, messages: [
            Message(role: "system", content: "Translate the user text into \(target.promptName). Output only the translation."),
            Message(role: "user", content: text)
        ])
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        request.timeoutInterval = 120
        let (data, response) = try await send(request)
        guard let http = response as? HTTPURLResponse else { throw ProviderError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw ProviderError.httpStatus(http.statusCode) }
        let result = try JSONDecoder().decode(ResponseBody.self, from: data).message.content
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.isEmpty else { throw ProviderError.emptyResponse }
        return result
    }
}
