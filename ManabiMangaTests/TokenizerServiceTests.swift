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

    @Test(arguments: [("お買い物", "買い物"), ("お電話", "電話"), ("ご質問", "質問")])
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

}
