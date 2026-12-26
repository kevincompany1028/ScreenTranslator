import Foundation

nonisolated struct TranslationSessionState: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        case idle
        case selectingRegion
        case selectingRegionWhileRunning
        case starting
        case running
        case reconfiguring
        case stopping
    }

    var phase: Phase = .idle
    var configuration: TranslationConfiguration
    var hasSelectedRegion = false

    var isActive: Bool {
        phase == .starting || phase == .running || phase == .reconfiguring ||
        phase == .selectingRegionWhileRunning
    }

    var isSelectingRegion: Bool {
        phase == .selectingRegion || phase == .selectingRegionWhileRunning
    }

    var canChangeCaptureOptions: Bool { phase == .idle }
    var canChangeTranslationMode: Bool { phase == .idle || phase == .running }
    var canStart: Bool { phase == .idle }
    var needsRegion: Bool {
        configuration.scope == .selectedRegion && !hasSelectedRegion
    }
}
