import XCTest
@testable import ScreenTranslator

@available(macOS 26.0, *)
final class DocumentOCRServiceTests: XCTestCase {
    private func part(_ text: String, x: CGFloat = 100, y: CGFloat, width: CGFloat = 300, lines: Int = 2, confidence: Float = 0.9) -> (item: RecognizedText, lines: Int) {
        (RecognizedText(text: text, bounds: CGRect(x: x, y: y, width: width, height: 30), confidence: confidence), lines)
    }

    func testJoinsAlignedUnfinishedContinuation() {
        let first = part("The sentence continues", y: 200, confidence: 0.9)
        let next = part("on another line.", y: 165, confidence: 0.8)
        let result = DocumentOCRService.joinContinuations([first, next], screenWidth: 1000)
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].text, "The sentence continues on another line.")
        XCTAssertEqual(result[0].bounds, first.item.bounds.union(next.item.bounds))
        XCTAssertEqual(result[0].confidence, 0.8)
    }

    func testDoesNotJoinDistinctBlocks() {
        let first = part("A complete sentence.", y: 200)
        let next = part("another paragraph", y: 165)
        XCTAssertEqual(DocumentOCRService.joinContinuations([first, next], screenWidth: 1000).count, 2)
        XCTAssertEqual(DocumentOCRService.joinContinuations([part("Unfinished", y: 200), part("A new heading", y: 165)], screenWidth: 1000).count, 2)
        XCTAssertEqual(DocumentOCRService.joinContinuations([part("Unfinished", y: 200), part("far away", y: 130)], screenWidth: 1000).count, 2)
        XCTAssertEqual(DocumentOCRService.joinContinuations([part("Unfinished", y: 200), part("other column", x: 450, y: 165)], screenWidth: 1000).count, 2)
        XCTAssertEqual(DocumentOCRService.joinContinuations([part("Unfinished", y: 200, lines: 1), next], screenWidth: 1000).count, 2)
    }
}
