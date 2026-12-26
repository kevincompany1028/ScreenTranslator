import Foundation

/// Metadata-only discovery: never runs or downloads models while building the list.
@MainActor
struct OllamaModelCatalogService: ModelCatalogService {
    private enum CatalogError: Error { case invalidResponse, httpStatus(Int) }

    private struct Details: Decodable {
        let parameterSize: String?
        let quantizationLevel: String?
        enum CodingKeys: String, CodingKey {
            case parameterSize = "parameter_size"
            case quantizationLevel = "quantization_level"
        }
    }

    private struct Entry: Decodable {
        let name: String?
        let model: String?
        let digest: String?
        let modifiedAt: String?
        let size: Int64?
        let details: Details?
        let remoteModel: String?
        let remoteHost: String?
        enum CodingKeys: String, CodingKey {
            case name, model, digest, size, details
            case modifiedAt = "modified_at"
            case remoteModel = "remote_model"
            case remoteHost = "remote_host"
        }
    }

    private struct ListResponse: Decodable { let models: [Entry] }
    private struct ShowRequest: Encodable { let model: String }
    private struct ShowResponse: Decodable {
        let capabilities: [String]?
        let details: Details?
        let remoteModel: String?
        let remoteHost: String?
        enum CodingKeys: String, CodingKey {
            case capabilities, details
            case remoteModel = "remote_model"
            case remoteHost = "remote_host"
        }
    }

    private let baseURL: URL
    private let send: (URLRequest) async throws -> (Data, URLResponse)

    init(baseURL: URL = URL(string: "http://127.0.0.1:11434")!,
         send: @escaping (URLRequest) async throws -> (Data, URLResponse) = {
             try await URLSession.shared.data(for: $0)
         }) {
        self.baseURL = baseURL
        self.send = send
    }

    func listModels() async throws -> ModelCatalogResult {
        let response: ListResponse = try await request(path: "tags")
        var result: [TranslationModel] = []
        var unverifiedCount = 0
        var seen = Set<String>()

        // Sequential metadata requests avoid loading any LLM and keep the local server responsive.
        for entry in response.models {
            try Task.checkCancellation()
            guard let name = entry.name ?? entry.model, !name.isEmpty,
                  seen.insert(name).inserted else { continue }
            guard !isRemote(name: name, remoteModel: entry.remoteModel, remoteHost: entry.remoteHost)
            else { continue }

            do {
                let body = try JSONEncoder().encode(ShowRequest(model: name))
                let info: ShowResponse = try await request(path: "show", body: body)
                guard !isRemote(name: name, remoteModel: info.remoteModel, remoteHost: info.remoteHost)
                else { continue }
                // Old Ollama versions may omit capabilities. Do not claim those models are verified.
                guard let capabilities = info.capabilities else { unverifiedCount += 1; continue }
                guard capabilities.contains("completion") else { continue }

                let details = info.details ?? entry.details
                result.append(TranslationModel(
                    name: name,
                    digest: entry.digest ?? entry.modifiedAt ?? "",
                    sizeBytes: entry.size ?? 0,
                    parameterSize: details?.parameterSize,
                    quantizationLevel: details?.quantizationLevel,
                    supportsThinking: capabilities.contains("thinking")
                ))
            } catch {
                try Task.checkCancellation()
                // A deleted or unreadable model must not hide other usable models.
                unverifiedCount += 1
            }
        }
        return ModelCatalogResult(models: result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending },
                                  unverifiedCount: unverifiedCount)
    }

    private func isRemote(name: String, remoteModel: String?, remoteHost: String?) -> Bool {
        let normalized = name.lowercased()
        let tag = normalized.split(separator: ":").last.map(String.init) ?? ""
        return !(remoteModel ?? "").isEmpty || !(remoteHost ?? "").isEmpty ||
            tag == "cloud" || tag.hasSuffix("-cloud") || normalized.hasSuffix("-cloud:latest")
    }

    private func request<T: Decodable>(path: String, body: Data? = nil) async throws -> T {
        var request = URLRequest(url: baseURL.appendingPathComponent("api").appendingPathComponent(path))
        request.timeoutInterval = 10
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        let (data, response) = try await send(request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw CatalogError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw CatalogError.httpStatus(http.statusCode) }
        return try JSONDecoder().decode(T.self, from: data)
    }
}
