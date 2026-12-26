import Foundation

@MainActor struct MockTranslationProvider: TranslationProvider {
    func translate(_ text: String, targetLanguage: String) async throws -> String {
        let normalized = text.lowercased().split { $0.isWhitespace }.joined(separator: " ")
        let dictionary = ["hello": "你好（模擬）", "sample pdf": "範例 PDF（模擬）"]
        return targetLanguage == "zh-Hant" ? (dictionary[normalized] ?? "【模擬】" + normalized) : "【模擬 \(targetLanguage)】" + normalized
    }
}
