import Foundation

nonisolated struct TranslationSessionState: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        case idle
        case selectingRegion
        case starting
        case running
        case reconfiguring
        case stopping
    }

    var phase: Phase = .idle
    var configuration: TranslationConfiguration
    var hasSelectedRegion = false

    var isActive: Bool {
        phase == .starting || phase == .running || phase == .reconfiguring
    }

    var canChangeCaptureOptions: Bool { phase == .idle }
    var canStart: Bool { phase == .idle }
    var needsRegion: Bool {
        configuration.scope == .selectedRegion && !hasSelectedRegion
    }
}
