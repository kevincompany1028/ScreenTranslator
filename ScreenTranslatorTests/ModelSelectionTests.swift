import XCTest
import Foundation
@testable import ScreenTranslator

@MainActor
final class OllamaModelCatalogServiceTests: XCTestCase {
    func testListsCompletionModelsAndExcludesRemoteAndEmbeddingModels() async throws {
        let base = URL(string: "http://127.0.0.1:11434")!
        var inspected: [String] = []
        let catalog = OllamaModelCatalogService(baseURL: base) { request in
            XCTAssertEqual(request.url?.host, "127.0.0.1")
            let json: String
            var status = 200
            if request.url?.path == "/api/tags" {
                XCTAssertEqual(request.httpMethod, "GET")
                json = #"{"models":[{"name":"gemma4:latest","digest":"g1","size":100},{"model":"qwen:8b","digest":"q1","size":200},{"name":"embedding:latest"},{"name":"remote-alias:latest","remote_model":"remote-model","remote_host":"https://ollama.com"},{"name":"qwen:cloud"},{"name":"remote-show:latest"},{"name":"missing-capabilities:latest"},{"name":"deleted:latest"}]}"#
            } else {
                XCTAssertEqual(request.url?.path, "/api/show")
                XCTAssertEqual(request.httpMethod, "POST")
                let body = try XCTUnwrap(request.httpBody)
                let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: String])
                let name = try XCTUnwrap(object["model"])
                inspected.append(name)
                switch name {
                case "gemma4:latest":
                    json = #"{"capabilities":["completion","thinking"],"details":{"parameter_size":"8B","quantization_level":"Q4_K_M"}}"#
                case "qwen:8b": json = #"{"capabilities":["completion"]}"#
                case "embedding:latest": json = #"{"capabilities":["embedding"]}"#
                case "remote-show:latest":
                    json = #"{"capabilities":["completion"],"remote_host":"https://ollama.com"}"#
                case "missing-capabilities:latest": json = #"{}"#
                default:
                    status = 404
                    json = #"{"error":"Model not found"}"#
                }
            }
            let response = try XCTUnwrap(HTTPURLResponse(url: try XCTUnwrap(request.url),
                                                        statusCode: status, httpVersion: nil, headerFields: nil))
            return (Data(json.utf8), response)
        }
        let result = try await catalog.listModels()
        XCTAssertEqual(result.models.map(\.name), ["gemma4:latest", "qwen:8b"])
        XCTAssertEqual(result.unverifiedCount, 2)
        XCTAssertEqual(result.models.first?.digest, "g1")
        XCTAssertEqual(result.models.first?.parameterSize, "8B")
        XCTAssertEqual(result.models.first?.supportsThinking, true)
        XCTAssertFalse(inspected.contains("remote-alias:latest"))
        XCTAssertFalse(inspected.contains("qwen:cloud"))
    }

    func testProviderSendsSelectedModelAndOmitsThinkForOrdinaryModel() async throws {
        let url = URL(string: "http://127.0.0.1:11434/api/chat")!
        let provider = OllamaTranslationProvider(endpoint: url, model: "qwen:8b", think: nil) { request in
            let body = try XCTUnwrap(request.httpBody)
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertEqual(object["model"] as? String, "qwen:8b")
            XCTAssertNil(object["think"])
            let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
            return (Data(#"{"message":{"role":"assistant","content":"translated"}}"#.utf8), response)
        }
        let result = try await provider.translate("Hello", targetLanguage: "ja")
        XCTAssertEqual(result, "translated")
    }
}

@MainActor
final class ModelSelectionStoreTests: XCTestCase {
    private final class Catalog: ModelCatalogService {
        var models: [TranslationModel] = []
        var unavailable = false
        func listModels() async throws -> ModelCatalogResult {
            if unavailable { throw URLError(.cannotConnectToHost) }
            return ModelCatalogResult(models: models, unverifiedCount: 0)
        }
    }

    private final class Preferences: ModelSelectionPreferences {
        var saved: String?
        func loadModelName() -> String? { saved }
        func saveModelName(_ name: String) { saved = name }
    }

    private func model(_ name: String, digest: String = "1") -> TranslationModel {
        TranslationModel(name: name, digest: digest, sizeBytes: 100, parameterSize: nil,
                         quantizationLevel: nil, supportsThinking: false)
    }

    func testDefaultCanBeChangedAndRestoredAfterRefresh() async throws {
        let catalog = Catalog()
        let preferences = Preferences()
        let gemma = model("gemma4:latest")
        let qwen = model("qwen:8b")
        catalog.models = [gemma, qwen]
        var applied: [TranslationModel?] = []
        let store = ModelSelectionStore(catalog: catalog, preferences: preferences) { applied.append($0) }

        XCTAssertThrowsError(try store.validateSelection())
        await store.refresh()
        XCTAssertEqual(store.state.phase, .ready)
        XCTAssertEqual(store.state.selectedModel, gemma)
        XCTAssertEqual(preferences.saved, gemma.name)
        store.selectModel(named: qwen.name)
        XCTAssertEqual(preferences.saved, qwen.name)
        XCTAssertEqual(applied, [gemma, qwen])
        try store.validateSelection()
        store.selectModel(named: "not-in-catalog")
        XCTAssertEqual(applied.count, 2)

        catalog.models = [gemma, model(qwen.name, digest: "2")]
        await store.refresh()
        XCTAssertEqual(store.state.selectedModel?.digest, "2")
        XCTAssertEqual(applied.count, 3)
    }

    func testMissingOrUnavailableModelDoesNotSilentlyChooseAnother() async {
        let catalog = Catalog()
        let preferences = Preferences()
        let gemma = model("gemma4:latest")
        let qwen = model("qwen:8b")
        preferences.saved = qwen.name
        catalog.models = [gemma, qwen]
        var applied: [TranslationModel?] = []
        let store = ModelSelectionStore(catalog: catalog, preferences: preferences) { applied.append($0) }
        await store.refresh()
        XCTAssertEqual(store.state.selectedModel, qwen)

        catalog.models = [gemma]
        await store.refresh()
        XCTAssertNil(store.state.selectedModel)
        XCTAssertEqual(preferences.saved, qwen.name)
        XCTAssertThrowsError(try store.validateSelection())
        XCTAssertEqual(applied, [qwen, nil])

        catalog.models = [gemma, qwen]
        await store.refresh()
        XCTAssertEqual(store.state.selectedModel, qwen)
        catalog.unavailable = true
        await store.refresh()
        XCTAssertEqual(store.state.phase, .failed)
        XCTAssertNil(store.state.selectedModel)
        XCTAssertThrowsError(try store.validateSelection())
    }

    func testMultipleNewCandidatesRequireExplicitSelection() async {
        let catalog = Catalog()
        catalog.models = [model("x:latest"), model("y:latest")]
        let store = ModelSelectionStore(catalog: catalog, preferences: Preferences()) { _ in }
        await store.refresh()
        XCTAssertNil(store.state.selectedModel)
        XCTAssertThrowsError(try store.validateSelection())
        store.selectModel(named: "y:latest")
        XCTAssertEqual(store.state.selectedModel?.name, "y:latest")
    }
}
