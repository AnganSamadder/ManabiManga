import Testing
import UIKit
import PDFKit
@testable import ManabiManga

@MainActor
struct EmbeddedTextRegressionTests {
    static func pdf(_ lines: [String]) throws -> PDFDocument {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 500, height: 700)).pdfData { context in
            context.beginPage()
            for (index, text) in lines.enumerated() {
                (text as NSString).draw(at: CGPoint(x: 40, y: 80 + index * 60), withAttributes: [
                    .font: UIFont(name: "HiraginoSans-W3", size: 24) ?? UIFont.systemFont(ofSize: 24)
                ])
            }
        }
        return try #require(PDFDocument(data: data))
    }

    @Test func everyGlyphSelectsItsWord() async throws {
        let document = try Self.pdf(["猫。犬。日本語。コンピューター。", "猫。犬。"])
        let page = try #require(document.page(at: 0))
        let source = try #require(page.string) as NSString
        let service = TokenizerServiceImpl()
        for word in ["犬", "日本語", "コンピューター"] {
            let range = source.range(of: word)
            #expect(range.location != NSNotFound)
            for index in range.location..<NSMaxRange(range) {
                let bounds = page.characterBounds(at: index)
                let result = await service.tokenizeWord(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page)
                #expect(result?.surface == word)
                #expect(result?.selection.string == word)
            }
        }
    }

    @Test func blankArtworkDoesNotSelectNearbyText() async throws {
        let document = try Self.pdf(["漫画"])
        let page = try #require(document.page(at: 0))
        let result = await TokenizerServiceImpl().tokenizeWord(at: CGPoint(x: 200, y: 620), on: page)
        #expect(result == nil)
    }

    @Test func pageZeroCacheIsScopedToDocument() async throws {
        let first = try Self.pdf(["漫画"])
        let second = try Self.pdf(["学校"])
        let service = TokenizerServiceImpl()
        for (document, expected) in [(first, "漫画"), (second, "学校")] {
            let page = try #require(document.page(at: 0))
            let bounds = page.characterBounds(at: 0)
            let result = await service.tokenizeWord(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page)
            #expect(result?.surface == expected)
            #expect(result?.selection.string == expected)
        }
    }
}
