import Foundation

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
    private let metrics: LatencyMetrics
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
    init(cache: TranslationCache, version: String = "mock-1", metrics: LatencyMetrics? = nil, targetLanguage: @escaping () -> TranslationTarget = { .traditionalChinese }, shouldSkip: @escaping (String, TranslationTarget) -> Bool = { SourceLanguageMatcher.isAlreadyTarget($0, target: $1) }, render: @escaping ([RecognizedText]) -> Void) {
        self.cache = cache
        self.metrics = metrics ?? LatencyMetrics()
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
                        self.metrics.record(text: item.text, duration: ProcessInfo.processInfo.systemUptime - started)
                    }
                } catch {
                    if self.targetLanguage() == target && self.latestItems.contains(where: { $0.id == item.id && $0.text == item.text }) { self.failed[item.id] = item.text }
                    print("Translation failed: \(error)")
                }
            }
            self.workerRunning = false
            if self.completed.isEmpty { self.metrics.noTranslation() } else { self.metrics.finishAll() }
        }
    }
}
