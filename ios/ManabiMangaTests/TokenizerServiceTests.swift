import Testing
import UIKit
import PDFKit
@testable import ManabiManga

@MainActor
struct TokenizerServiceTests {
    @Test func verticalGlyphsAndSmallRubyStaySeparate() async throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 500, height: 700)).pdfData { context in
            context.beginPage()
            for (i, glyph) in Array("日本語").enumerated() {
                (String(glyph) as NSString).draw(at: CGPoint(x: 200, y: 80 + i * 28), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
            }
            for (i, glyph) in Array("にほんご").enumerated() {
                (String(glyph) as NSString).draw(at: CGPoint(x: 228, y: 80 + i * 13), withAttributes: [.font: UIFont.systemFont(ofSize: 10)])
            }
        }
        let document = try #require(PDFDocument(data: data))
        let page = try #require(document.page(at: 0))
        let source = try #require(page.string) as NSString
        let service = TokenizerServiceImpl()
        for glyph in ["日", "本", "語"] {
            let range = source.range(of: glyph)
            let bounds = try #require(page.selection(for: range)).bounds(for: page)
            let result = try #require(await service.tokenizeWord(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page))
            #expect(result.surface == "日本語")
            #expect(TokenizerServiceImpl.normalizedSelection(result.selection.string ?? "") == "日本語")
            #expect(result.bounds.maxX < 228)
        }
    }

    @Test func repeatedWordUsesTappedOccurrence() async throws {
        let document = try EmbeddedTextRegressionTests.pdf(["漫画。漫画。"])
        let page = try #require(document.page(at: 0))
        let source = try #require(page.string) as NSString
        let range = source.range(of: "漫画", options: .backwards)
        let bounds = try #require(page.selection(for: range)).bounds(for: page)
        let result = try #require(await TokenizerServiceImpl().tokenizeWord(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page))
        #expect(result.surface == "漫画")
        #expect(result.sourceRanges == [range])
        #expect(abs(result.bounds.midX - bounds.midX) < 0.1)
    }

    @Test(arguments: ["猫。犬", "ABC 日本語", "😀 日本語", "か\u{3099}。日本語", "𠮷。日本語"])
    func sourceOffsetsSurviveMixedScripts(_ text: String) async throws {
        let document = try EmbeddedTextRegressionTests.pdf([text])
        let page = try #require(document.page(at: 0))
        let source = try #require(page.string) as NSString
        let word = text.contains("日本語") ? "日本語" : "犬"
        let range = source.range(of: word)
        let bounds = try #require(page.selection(for: range)).bounds(for: page)
        let result = try #require(await TokenizerServiceImpl().tokenizeWord(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page))
        #expect(result.surface == word)
        #expect(result.sourceRanges == [range])
        #expect(result.selection.string == word)
    }

    @Test(arguments: [
        ("帰ってきた", "帰ってきた", "帰ってきた"),
        ("読んで", "読んで", "読んで"),
        ("新しい本", "新しい", "新しい"),
        ("新しい本", "本", "本"),
        ("おかない", "おかない", "おかない"),
        ("学校には猫がいる", "学校", "学校"),
        ("学校には猫がいる", "に", "に"),
        ("学校には猫がいる", "は", "は"),
        ("学校には猫がいる", "猫", "猫"),
        ("日本語を勉強した", "日本語", "日本語"),
        ("日本語を勉強した", "を", "を"),
        ("お母さん。読んだ。食べました", "お母さん", "お母さん"),
        ("お母さん。読んだ。食べました", "読んだ", "読んだ"),
        ("お母さん。読んだ。食べました", "食べました", "食べました")
    ])
    func compoundsAndParticles(_ example: (String, String, String)) async throws {
        let document = try EmbeddedTextRegressionTests.pdf([example.0])
        let page = try #require(document.page(at: 0))
        let source = try #require(page.string) as NSString
        let range = source.range(of: example.1)
        let service = TokenizerServiceImpl()
        for index in range.location..<NSMaxRange(range) {
            let bounds = try #require(page.selection(for: NSRange(location: index, length: 1))).bounds(for: page)
            let result = try #require(await service.tokenizeWord(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page))
            #expect(result.surface == example.2)
            #expect(result.selection.string == example.2)
        }
    }

    @Test func imageOnlyPageDoesNotInventText() async throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 500, height: 700)).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 500, height: 700))
            ("日本語" as NSString).draw(at: CGPoint(x: 100, y: 100), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
        }
        let page = try #require(PDFPage(image: image))
        let result = await TokenizerServiceImpl().tokenizeWord(at: CGPoint(x: 110, y: 590), on: page)
        #expect(result == nil)
    }

    @Test func interleavedRubyDoesNotSplitTheBodyWord() async throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 500, height: 700)).pdfData { context in
            context.beginPage()
            for (index, glyph) in ["日", "本", "語"].enumerated() {
                let y = 80 + index * 30
                (glyph as NSString).draw(at: CGPoint(x: 200, y: y), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
                let ruby = ["に", "ほん", "ご"][index]
                (ruby as NSString).draw(at: CGPoint(x: 228, y: y), withAttributes: [.font: UIFont.systemFont(ofSize: 10)])
            }
        }
        let document = try #require(PDFDocument(data: data))
        let page = try #require(document.page(at: 0))
        let source = try #require(page.string) as NSString
        let service = TokenizerServiceImpl()
        for glyph in ["日", "本", "語"] {
            let range = source.range(of: glyph)
            let bounds = try #require(page.selection(for: range)).bounds(for: page)
            let result = try #require(await service.tokenizeWord(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page))
            #expect(result.surface == "日本語")
            #expect(TokenizerServiceImpl.normalizedSelection(result.selection.string ?? "") == "日本語")
            #expect(result.bounds.maxX < 228)
        }
    }

    @Test(arguments: [("勉強した", "勉強"), ("説明しました", "説明"), ("運動する", "運動"), ("した", "する")])
    func suruVerbDefinitionsStayWithTheSelectedSurface(_ example: (String, String)) async throws {
        let document = try EmbeddedTextRegressionTests.pdf([example.0])
        let page = try #require(document.page(at: 0))
        let source = try #require(page.string) as NSString
        let service = TokenizerServiceImpl()
        for index in 0..<source.length {
            let bounds = try #require(page.selection(for: NSRange(location: index, length: 1))).bounds(for: page)
            let result = try #require(await service.tokenizeWord(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page))
            #expect(result.surface == example.0)
            #expect(result.dictionaryResult?.word == example.1)
        }
    }

    @Test func shortHorizontalRowsAreNotReadAsVerticalColumns() async throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 500, height: 700)).pdfData { context in
            context.beginPage()
            for (i, word) in ["学校", "漫画", "日本"].enumerated() {
                (word as NSString).draw(at: CGPoint(x: 40, y: 80 + i * 28), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
            }
        }
        let pdf = try #require(PDFDocument(data: data))
        let page = try #require(pdf.page(at: 0))
        let source = try #require(page.string) as NSString
        let service = TokenizerServiceImpl()
        for word in ["学校", "漫画", "日本"] {
            let range = source.range(of: word)
            for i in range.location..<NSMaxRange(range) {
                let bounds = try #require(page.selection(for: NSRange(location: i, length: 1))).bounds(for: page)
                let result = try #require(await service.tokenizeWord(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page))
                #expect(result.surface == word)
            }
        }
    }

    @Test(arguments: ["翻訳家", "もうすぐ", "〇", "Ｔシャツ"])
    func dictionaryWordsKeepEveryConstituentGlyph(_ word: String) async throws {
        let pdf = try EmbeddedTextRegressionTests.pdf([word])
        let page = try #require(pdf.page(at: 0))
        let source = try #require(page.string) as NSString
        let range = source.range(of: word)
        #expect(range.location != NSNotFound)
        let tokenizer = TokenizerServiceImpl()
        for offset in range.location..<NSMaxRange(range) {
            let bounds = try #require(page.selection(for: NSRange(location: offset, length: 1))).bounds(for: page)
            let result = try #require(await tokenizer.tokenizeWord(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page))
            #expect(result.surface == word)
            #expect(result.selection.string == word)
        }
    }

    @Test(arguments: [("お買い物", "買い物"), ("お電話", "お電話"), ("ご質問", "質問"), ("おはなみ", "花見")])
    func honorificNounsStayTogetherInReadingContext(_ example: (String, String)) async throws {
        let pdf = try EmbeddedTextRegressionTests.pdf([example.0])
        let page = try #require(pdf.page(at: 0))
        let text = try #require(page.string) as NSString
        let tokenizer = TokenizerServiceImpl()
        for offset in 0..<text.length {
            let bounds = try #require(page.selection(for: NSRange(location: offset, length: 1))).bounds(for: page)
            let word = try #require(await tokenizer.tokenizeWord(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page))
            #expect(word.surface == example.0)
            #expect(word.dictionaryResult?.word == example.1)
        }
    }

    @Test(arguments: ["お前", "お礼"])
    func honorificCompositionPreservesExactEntries(_ surface: String) async throws {
        let pdf = try EmbeddedTextRegressionTests.pdf([surface])
        let page = try #require(pdf.page(at: 0))
        let text = try #require(page.string) as NSString
        let range = text.range(of: surface)
        let bounds = try #require(page.selection(for: range)).bounds(for: page)
        let word = try #require(await TokenizerServiceImpl().tokenizeWord(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page))
        #expect(word.surface == surface)
        #expect(word.dictionaryResult?.word == surface)
    }

    @Test func sentenceFinalParticleIsNotAbsorbedIntoTheVerb() async throws {
        let pdf = try EmbeddedTextRegressionTests.pdf(["おぼえてよー"])
        let page = try #require(pdf.page(at: 0))
        let source = try #require(page.string) as NSString
        let range = source.range(of: "おぼえて")
        let tokenizer = TokenizerServiceImpl()
        for offset in range.location..<NSMaxRange(range) {
            let bounds = try #require(page.selection(for: NSRange(location: offset, length: 1))).bounds(for: page)
            let word = try #require(await tokenizer.tokenizeWord(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page))
            #expect(word.surface == "おぼえて")
            #expect(word.dictionaryResult?.word == "覚える")
        }
    }

    @Test(arguments: [false, true])
    func unreadableGlyphDoesNotJoinItsNeighborsIntoAnotherWord(enclosedBubble: Bool) async throws {
        let document: PDFDocument
        if enclosedBubble {
            let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 500, height: 700)).pdfData { renderer in
                renderer.beginPage()
                UIColor.black.setStroke()
                renderer.cgContext.stroke(CGRect(x: 20, y: 50, width: 180, height: 100))
                ("日本語" as NSString).draw(at: CGPoint(x: 40, y: 80), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
            }
            document = try #require(PDFDocument(data: data))
        } else { document = try EmbeddedTextRegressionTests.pdf(["日本語"]) }
        let delegate = UnreadablePageDelegate()
        document.delegate = delegate
        let page = try withExtendedLifetime(delegate) {
            try #require(document.page(at: 0) as? UnreadableSelectionPage)
        }
        let source = try #require(page.string) as NSString
        page.unreadableRange = source.range(of: "本")
        #expect(page.selection(for: page.unreadableRange) == nil)
        let tokenizer = TokenizerServiceImpl()
        for surface in ["日", "語"] {
            let range = source.range(of: surface)
            let bounds = try #require(page.selection(for: range)).bounds(for: page)
            let word = try #require(await tokenizer.tokenizeWord(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page))
            #expect(word.surface == surface)
            #expect(word.sourceRanges == [range])
            #expect(word.selection.string == surface)
        }
    }

    @Test(arguments: [false, true])
    func unreadableRubyUsesFontEvidenceWithoutInventingBodyText(hideRubyFont: Bool) async throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 500, height: 700)).pdfData { context in
            context.beginPage()
            ("日" as NSString).draw(at: CGPoint(x: 200, y: 100), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
            ("に" as NSString).draw(at: CGPoint(x: 228, y: 100), withAttributes: [.font: UIFont.systemFont(ofSize: 10)])
            ("本" as NSString).draw(at: CGPoint(x: 200, y: 128), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
            ("語" as NSString).draw(at: CGPoint(x: 200, y: 156), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
        }
        let document = try #require(PDFDocument(data: data))
        let delegate = UnreadablePageDelegate()
        document.delegate = delegate
        let page = try withExtendedLifetime(delegate) {
            try #require(document.page(at: 0) as? UnreadableSelectionPage)
        }
        let text = try #require(page.string) as NSString
        page.unreadableRange = text.range(of: "に")
        page.hideUnreadableFont = hideRubyFont
        #expect(text.range(of: "日").location < page.unreadableRange.location)
        #expect(page.unreadableRange.location < text.range(of: "本").location)
        #expect(page.selection(for: page.unreadableRange) == nil)
        let tokenizer = TokenizerServiceImpl()
        if hideRubyFont {
            // No location or font evidence: conservatively keep a source boundary.
            let bounds = try #require(page.selection(for: text.range(of: "日"))).bounds(for: page)
            let word = try #require(await tokenizer.tokenizeWord(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page))
            #expect(word.surface == "日")
        } else {
            try await Self.assertJapaneseWord(on: page, tokenizer: tokenizer)
        }
    }

    @Test(arguments: [0, 90, 180, 270], [false, true])
    func rotatedUprightWordsPreserveSourceHighlights(rotation: Int, vertical: Bool) async throws {
        let document = try Self.rotationFixture(contentRotation: rotation, vertical: vertical)
        let page = try #require(document.page(at: 0))
        page.rotation = rotation
        // A nonzero crop origin must not shift the source hit geometry.
        page.setBounds(CGRect(x: 120, y: 220, width: 260, height: 260), for: .cropBox)
        try await Self.assertJapaneseWord(on: page, tokenizer: TokenizerServiceImpl())
    }

    @Test(arguments: [false, true])
    func changingRotationOfCachedPageKeepsWordAndSourceGeometry(vertical: Bool) async throws {
        let document = try Self.rotationFixture(contentRotation: 90, vertical: vertical)
        let page = try #require(document.page(at: 0))
        let tokenizer = TokenizerServiceImpl()
        // Metadata-only changes do not change PDFSelection's source coordinates.
        for rotation in [90, 180, 270, 0, 90] {
            page.rotation = rotation
            try await Self.assertJapaneseWord(on: page, tokenizer: tokenizer)
        }
        page.setBounds(CGRect(x: 120, y: 220, width: 260, height: 260), for: .cropBox)
        try await Self.assertJapaneseWord(on: page, tokenizer: tokenizer)
        #expect(await tokenizer.tokenizeWord(at: CGPoint(x: 50, y: 50), on: page) == nil)
    }

    private static func rotationFixture(contentRotation: Int, vertical: Bool) throws -> PDFDocument {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 500, height: 700)).pdfData { context in
            context.beginPage()
            context.cgContext.translateBy(x: 250, y: 350)
            // UIKit has a downward y axis; this produces counterclockwise source
            // text that PDF /Rotate turns back into upright displayed text.
            context.cgContext.rotate(by: -CGFloat(contentRotation) * .pi / 180)
            for (i, glyph) in Array("日本語").enumerated() {
                let point = vertical ? CGPoint(x: 0, y: i * 28) : CGPoint(x: i * 28, y: 0)
                (String(glyph) as NSString).draw(at: point, withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
            }
            if vertical {
                for (i, glyph) in Array("にほんご").enumerated() {
                    (String(glyph) as NSString).draw(at: CGPoint(x: 28, y: i * 13), withAttributes: [.font: UIFont.systemFont(ofSize: 10)])
                }
            }
        }
        return try #require(PDFDocument(data: data))
    }

    private static func assertJapaneseWord(on page: PDFPage, tokenizer: TokenizerServiceImpl) async throws {
        let text = try #require(page.string) as NSString
        let ranges = ["日", "本", "語"].map { text.range(of: $0) }
        var expectedBounds = CGRect.null
        for range in ranges {
            #expect(range.location != NSNotFound)
            expectedBounds = expectedBounds.union(try #require(page.selection(for: range)).bounds(for: page))
        }
        for range in ranges {
            let glyphBounds = try #require(page.selection(for: range)).bounds(for: page)
            let point = CGPoint(x: glyphBounds.midX, y: glyphBounds.midY)
            let word = try #require(await tokenizer.tokenizeWord(at: point, on: page))
            #expect(word.surface == "日本語")
            #expect(word.dictionaryResult?.word == "日本語")
            #expect(TokenizerServiceImpl.normalizedSelection(word.selection.string ?? "") == "日本語")
            #expect(word.sourceRanges.flatMap { Array($0.location..<NSMaxRange($0)) } == ranges.flatMap { Array($0.location..<NSMaxRange($0)) })
            #expect(abs(word.bounds.minX - expectedBounds.minX) < 0.01)
            #expect(abs(word.bounds.minY - expectedBounds.minY) < 0.01)
            #expect(abs(word.bounds.width - expectedBounds.width) < 0.01)
            #expect(abs(word.bounds.height - expectedBounds.height) < 0.01)
        }
    }

}

/// Keep real PDFKit text, fonts, source ranges and selections, while simulating a
/// single range whose PDF text mapping is unusable on every OS version.
private final class UnreadableSelectionPage: PDFPage {
    var unreadableRange = NSRange(location: NSNotFound, length: 0)
    var hideUnreadableFont = false

    override func selection(for range: NSRange) -> PDFSelection? {
        if NSIntersectionRange(range, unreadableRange).length > 0 { return nil }
        return super.selection(for: range)
    }

    override var attributedString: NSAttributedString? {
        guard let value = super.attributedString else { return nil }
        guard hideUnreadableFont else { return value }
        let result = NSMutableAttributedString(attributedString: value)
        result.removeAttribute(.font, range: unreadableRange)
        return result
    }
}

private final class UnreadablePageDelegate: NSObject, PDFDocumentDelegate {
    func classForPage() -> AnyClass { UnreadableSelectionPage.self }
}
