import Testing
import UIKit
import PDFKit
@testable import ManabiManga

@MainActor
struct ColloquialRecognitionTests {
    @Test(arguments: [("ついていっちゃ", "ついていく", "follow"), ("食べちゃ", "食べる", "eat"),
                      ("読んじゃ", "読む", "read"), ("行っちゃ", "行く", "go"),
                      ("食べちゃった", "食べる", "eat"), ("読んじゃった", "読む", "read")])
    func contractionsResolveToValidatedVerbs(_ example: (String, String, String)) async throws {
        let result = try #require(await DictionaryServiceImpl().lookup(example.0, lemma: nil))
        #expect(result.word == example.1)
        #expect(result.glosses.contains { $0.definition.contains(example.2) })
        #expect(result.grammarNotes.isEmpty == false)
    }

    @Test func wordCrossesVerticalColumnsInReadingOrder() async throws {
        // Draw left first to reproduce PDFs whose source order opposes reading order.
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 500, height: 700)).pdfData { context in
            context.beginPage()
            for (x, text) in [(200, "いっちゃダメだぞ"), (240, "知らない人について")] {
                for (i, glyph) in text.enumerated() {
                    (String(glyph) as NSString).draw(at: CGPoint(x: x, y: 80 + i * 28), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
                }
            }
        }
        let document = try #require(PDFDocument(data: data))
        let page = try #require(document.page(at: 0))
        let source = try #require(page.string) as NSString
        let service = TokenizerServiceImpl()
        var taps = 0
        for offset in 0..<source.length {
            let character = source.substring(with: NSRange(location: offset, length: 1))
            guard character.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else { continue }
            let bounds = try #require(page.selection(for: NSRange(location: offset, length: 1))).bounds(for: page)
            guard bounds.width > 0, bounds.height > 0 else { continue }
            let isTarget = (bounds.midX < 235 && "いっちゃ".contains(character) && bounds.midY > 500)
                || (bounds.midX > 235 && bounds.midY < 460)
            guard isTarget else { continue }
            taps += 1
            let word = try #require(await service.tokenizeWord(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page))
            #expect(word.surface == "ついていっちゃ")
            #expect(word.dictionaryResult?.word == "ついていく")
            #expect(word.dictionaryResult?.glosses.contains { $0.definition.contains("follow") } == true)
            let reconstructed = word.sourceRanges.map { source.substring(with: $0) }.joined()
            #expect(TokenizerServiceImpl.normalizedSelection(reconstructed) == word.surface)
        }
        #expect(taps == 7)
    }

    @Test(arguments: [("その人は", "その", "that"), ("その人は", "人", "person"),
                      ("その人は", "は", "topic"), ("悪い人かもしれないぞ", "かも", "may"),
                      ("これが", "これ", "this"), ("たぶんそれ", "それ", "that"),
                      ("うん", "うん", "yes"), ("はい", "はい", "yes"),
                      ("きのうのお隣さん", "きのう", "yesterday"), ("今日は遊びに行く", "今日", "today"),
                      ("田んぼからきました", "から", "from"), ("今日はいい", "いい", "good"),
                      ("外にでて", "でて", "out")])
    func grammarBeatsUnrelatedKanaHomophones(_ example: (String, String, String)) async throws {
        let document = try EmbeddedTextRegressionTests.pdf([example.0])
        let page = try #require(document.page(at: 0))
        let source = try #require(page.string) as NSString
        let range = source.range(of: example.1)
        let bounds = try #require(page.selection(for: NSRange(location: range.location, length: 1))).bounds(for: page)
        let result = try #require(await TokenizerServiceImpl().tokenizeWord(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page))
        #expect(result.dictionaryResult?.glosses.contains { $0.definition.localizedCaseInsensitiveContains(example.2) } == true)
    }

    @Test(arguments: [("あうちの姉と妹です", "あ", "ah"), ("あうちの姉と妹です", "うち", "family"),
                      ("あいす", "あいす", "love"), ("らじお", "らじお", "radio"),
                      ("ろぼっと", "ろぼっと", "robot")])
    func scriptConversionPreservesNativeWordBoundaries(_ example: (String, String, String)) async throws {
        let document = try EmbeddedTextRegressionTests.pdf([example.0])
        let page = try #require(document.page(at: 0))
        let source = try #require(page.string) as NSString
        let range = source.range(of: example.1)
        let service = TokenizerServiceImpl()
        for offset in range.location..<NSMaxRange(range) {
            let bounds = try #require(page.selection(for: NSRange(location: offset, length: 1))).bounds(for: page)
            let word = try #require(await service.tokenizeWord(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page))
            #expect(word.surface == example.1)
            #expect(word.dictionaryResult?.glosses.contains { $0.definition.localizedCaseInsensitiveContains(example.2) } == true)
        }
    }

    @Test(arguments: ["これはおんだんかの影響だ", "おんだんかが進む"])
    func nominalizingKaStaysWithItsDictionaryNounInSentence(_ text: String) async throws {
        let document = try EmbeddedTextRegressionTests.pdf([text])
        let page = try #require(document.page(at: 0))
        let source = try #require(page.string) as NSString
        let range = source.range(of: "おんだんか")
        let tokenizer = TokenizerServiceImpl()
        for offset in range.location..<NSMaxRange(range) {
            let bounds = try #require(page.selection(for: NSRange(location: offset, length: 1))).bounds(for: page)
            let word = try #require(await tokenizer.tokenizeWord(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page))
            #expect(word.surface == "おんだんか")
            #expect(word.dictionaryResult?.word == "温暖化")
        }
    }

    @Test func standaloneGreetingKeepsItsMeaning() async throws {
        let document = try EmbeddedTextRegressionTests.pdf(["今日は"])
        let page = try #require(document.page(at: 0))
        let bounds = try #require(page.selection(for: NSRange(location: 0, length: 1))).bounds(for: page)
        let word = try #require(await TokenizerServiceImpl().tokenizeWord(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page))
        #expect(word.dictionaryResult?.reading == "こんにちは")
    }

    @Test func scriptFallbackCannotJoinAdjacentColumns() async throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 500, height: 700)).pdfData { context in
            context.beginPage()
            for (x, text) in [(240, "よつばちゃん"), (200, "じゃない")] {
                for (i, glyph) in text.enumerated() {
                    (String(glyph) as NSString).draw(at: CGPoint(x: x, y: 80 + i * 28), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
                }
            }
        }
        let document = try #require(PDFDocument(data: data))
        let page = try #require(document.page(at: 0))
        let source = try #require(page.string) as NSString
        let range = source.range(of: "ち")
        let bounds = try #require(page.selection(for: range)).bounds(for: page)
        let word = try #require(await TokenizerServiceImpl().tokenizeWord(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page))
        #expect(word.surface == "ちゃん")
        #expect(word.dictionaryResult?.reading != "チャンジャ")
        for range in word.sourceRanges {
            let highlight = try #require(page.selection(for: range)).bounds(for: page)
            #expect(highlight.minX >= 240)
        }
    }

    @Test func exactKanaHeadwordCannotAbsorbTopicParticleAcrossColumns() async throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 500, height: 700)).pdfData { context in
            context.beginPage()
            for (x, text) in [(240, "他には"), (200, "ないかな")] {
                for (i, glyph) in text.enumerated() {
                    (String(glyph) as NSString).draw(at: CGPoint(x: x, y: 80 + i * 28), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
                }
            }
        }
        let document = try #require(PDFDocument(data: data))
        let page = try #require(document.page(at: 0))
        let source = try #require(page.string) as NSString
        let service = TokenizerServiceImpl()
        var checked = 0
        var negativeTaps = 0
        for offset in 0..<source.length {
            let character = source.substring(with: NSRange(location: offset, length: 1))
            guard character.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else { continue }
            let bounds = try #require(page.selection(for: NSRange(location: offset, length: 1))).bounds(for: page)
            let word = try #require(await service.tokenizeWord(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page))
            #expect(word.surface != "はないか")
            #expect(word.sourceRanges.contains { NSLocationInRange(offset, $0) })
            if character == "は" {
                #expect(word.surface == "は")
                #expect(word.dictionaryResult?.glosses.contains { $0.definition.contains("topic") } == true)
            }
            if character == "い" || (character == "な" && bounds.midY > 560) {
                #expect(word.surface == "ない")
                #expect(word.dictionaryResult?.glosses.contains { $0.definition.contains("not") } == true)
                negativeTaps += 1
            }
            checked += 1
        }
        #expect(checked == 7)
        #expect(negativeTaps == 2)
    }

    @Test func topicParticleAndFollowingAdjectiveKeepTheirSourceRanges() async throws {
        let document = try EmbeddedTextRegressionTests.pdf(["今日はいい"])
        let page = try #require(document.page(at: 0))
        let source = try #require(page.string) as NSString
        let service = TokenizerServiceImpl()
        for expected in ["今日", "は", "いい"] {
            let range = source.range(of: expected)
            for offset in range.location..<NSMaxRange(range) {
                let bounds = try #require(page.selection(for: NSRange(location: offset, length: 1))).bounds(for: page)
                let word = try #require(await service.tokenizeWord(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page))
                #expect(word.surface == expected)
                #expect(word.sourceRanges == [range])
                if expected == "いい" {
                    #expect(word.dictionaryResult?.glosses.contains { $0.definition.contains("good") } == true)
                }
            }
        }
    }

    @Test(arguments: ["はな", "のど", "からだ", "ともだち", "かもめ", "おんだんか", "なんで", "なにか", "がおー"])
    func nativeWordsStartingWithParticleKanaStayWhole(_ text: String) async throws {
        let document = try EmbeddedTextRegressionTests.pdf([text])
        let page = try #require(document.page(at: 0))
        let service = TokenizerServiceImpl()
        for offset in 0..<text.utf16.count {
            let bounds = try #require(page.selection(for: NSRange(location: offset, length: 1))).bounds(for: page)
            let word = try #require(await service.tokenizeWord(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page))
            #expect(word.surface == text)
        }
    }

    @Test(arguments: ["おもちゃ", "かぼちゃ", "じゃがいも"])
    func ordinaryWordsAreNotTreatedAsContractions(_ text: String) async throws {
        let result = try #require(await DictionaryServiceImpl().lookup(text, lemma: nil))
        #expect(result.grammarNotes.isEmpty)
    }
}
