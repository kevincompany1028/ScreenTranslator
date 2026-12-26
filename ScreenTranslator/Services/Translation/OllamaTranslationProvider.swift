import Foundation

@MainActor struct OllamaTranslationProvider: TranslationProvider {
    enum ProviderError: Error { case unsupportedLanguage, invalidResponse, httpStatus(Int), emptyResponse }
    private struct Message: Codable { let role: String; let content: String }
    private struct RequestBody: Encodable {
        let model: String
        let stream = false
        let think: Bool?
        let messages: [Message]
    }
    private struct ResponseBody: Decodable { let message: Message }
    private let endpoint: URL
    private let send: (URLRequest) async throws -> (Data, URLResponse)
    private let model: String
    private let think: Bool?
    init(endpoint: URL = URL(string: "http://127.0.0.1:11434/api/chat")!,
         model: String = "gemma4:latest",
         think: Bool? = false,
         send: @escaping (URLRequest) async throws -> (Data, URLResponse) = { try await URLSession.shared.data(for: $0) }) {
        self.endpoint = endpoint
        self.send = send
        self.model = model
        self.think = think
    }
    func translate(_ text: String, targetLanguage: String) async throws -> String {
        guard let target = TranslationTarget(rawValue: targetLanguage) else { throw ProviderError.unsupportedLanguage }
        let body = RequestBody(model: model, think: think, messages: [
            Message(role: "system", content: "Translate the user text into \(target.promptName). Output only the translation."),
            Message(role: "user", content: text)
        ])
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        request.timeoutInterval = 120
        try Task.checkCancellation()
        let (data, response) = try await send(request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw ProviderError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw ProviderError.httpStatus(http.statusCode) }
        let result = try JSONDecoder().decode(ResponseBody.self, from: data).message.content
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.isEmpty else { throw ProviderError.emptyResponse }
        return result
    }
}
