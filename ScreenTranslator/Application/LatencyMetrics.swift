import Foundation
import Combine

@MainActor final class LatencyMetrics {
    var startedAt: TimeInterval?
    var firstTranslation: TimeInterval?
    var lines: [(String, TimeInterval)] = []
    var totalTranslation: TimeInterval?
    private let changes = PassthroughSubject<Void, Never>()
    var publisher: AnyPublisher<Void, Never> { changes.eraseToAnyPublisher() }
    func begin(at start: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        startedAt = start
        firstTranslation = nil
        lines.removeAll()
        totalTranslation = nil
        changes.send(())
    }
    func finishOCR() { lines.removeAll(); totalTranslation = nil; if let start = startedAt { firstTranslation = ProcessInfo.processInfo.systemUptime - start; startedAt = nil }; changes.send(()) }
    func record(text: String, duration: TimeInterval) {
        lines.append((text, duration))
        changes.send(())
    }
    func finishAll() { totalTranslation = lines.reduce(0) { $0 + $1.1 }; changes.send(()) }
    func noTranslation() {
        startedAt = nil
        changes.send(())
    }
}
