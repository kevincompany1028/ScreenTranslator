import AppKit

@MainActor
struct SubtitleConfiguration {
    static let defaultFontSize: CGFloat = 24
    static let minimumFontSize: CGFloat = 12
    static let maximumFontSize: CGFloat = 72

    private static let fontSizeKey = "subtitleFontSize"

    static var fontSize: CGFloat {
        get {
            guard UserDefaults.standard.object(forKey: fontSizeKey) != nil else {
                return defaultFontSize
            }
            return clamped(CGFloat(UserDefaults.standard.double(forKey: fontSizeKey)))
        }
        set {
            UserDefaults.standard.set(Double(clamped(newValue)), forKey: fontSizeKey)
        }
    }

    static func clamped(_ size: CGFloat) -> CGFloat {
        guard size.isFinite else { return defaultFontSize }
        return min(maximumFontSize, max(minimumFontSize, size))
    }
}
