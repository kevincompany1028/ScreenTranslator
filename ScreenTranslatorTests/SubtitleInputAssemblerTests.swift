import XCTest
@testable import ScreenTranslator

@MainActor
final class SubtitleInputAssemblerTests: XCTestCase {
    private func item(_ text: String, x: CGFloat = 10, y: CGFloat = 10) -> RecognizedText {
        RecognizedText(
            text: text,
            bounds: CGRect(x: x, y: y, width: 75, height: 20),
            confidence: 1
        )
    }

    func testSameSubtitleKeepsIdentityDespiteOCRPositionAndWhitespaceChanges() throws {
        let assembler = SubtitleInputAssembler()
        let first = try XCTUnwrap(assembler.assemble([item("Hello world")]).first)
        let next = try XCTUnwrap(assembler.assemble([item("Hello   world", x: 12, y: 11)]).first)
        XCTAssertEqual(first.id, next.id)
        XCTAssertEqual(next.text, "Hello world")
    }

    func testChangedSubtitleGetsNewIdentityEvenWhenItExtendsPreviousText() throws {
        let assembler = SubtitleInputAssembler()
        let first = try XCTUnwrap(assembler.assemble([item("Hello")]).first)
        let next = try XCTUnwrap(assembler.assemble([item("Hello world")]).first)
        XCTAssertNotEqual(first.id, next.id)
    }

    func testEmptyFrameClearsSubtitleAndResetsIdentity() throws {
        let assembler = SubtitleInputAssembler()
        let first = try XCTUnwrap(assembler.assemble([item("Hello")]).first)
        XCTAssertTrue(assembler.assemble([]).isEmpty)
        let next = try XCTUnwrap(assembler.assemble([item("Hello")]).first)
        XCTAssertNotEqual(first.id, next.id)
    }

    func testMultipleRegionsAreCombinedInReadingOrder() throws {
        let assembler = SubtitleInputAssembler()
        let result = assembler.assemble([
            item("today?", x: 10, y: 20),
            item("are you", x: 100, y: 52),
            item("How", x: 10, y: 50)
        ])
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.text, "How are you today?")
    }
}
