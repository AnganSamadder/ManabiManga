import Testing
import UIKit
import PDFKit
@testable import ManabiManga

@MainActor
struct BubbleContextTests {
    @Test(arguments: ["いいとこにきた", "学校にきた", "ここにきた"])
    func caseParticleDoesNotAbsorbTheFollowingVerb(_ text: String) async throws {
        let pdf = try EmbeddedTextRegressionTests.pdf([text])
        let page = try #require(pdf.page(at: 0))
        let source = try #require(page.string) as NSString
        let tokenizer = TokenizerServiceImpl()
        for (surface, headword) in [("に", "に"), ("きた", "来る")] {
            let range = source.range(of: surface, options: .backwards)
            #expect(range.location != NSNotFound)
            for index in range.location..<NSMaxRange(range) {
                let bounds = try #require(page.selection(for: NSRange(location: index, length: 1))).bounds(for: page)
                let word = try #require(await tokenizer.tokenizeWord(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page))
                #expect(word.surface == surface)
                #expect(word.dictionaryResult?.word == headword)
            }
        }
    }

    @Test func adjacentVerticalColumnsSupplyWholeBubbleContext() async throws {
        let pdf = try bubble()
        let page = try #require(pdf.page(at: 0))
        let source = try #require(page.string) as NSString
        let name = source.range(of: "恵")
        let bounds = try #require(page.selection(for: name)).bounds(for: page)
        let word = try #require(await TokenizerServiceImpl().tokenizeWord(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page))
        #expect(word.surface == "恵那")
        #expect(word.context == "あ恵那 いいとこにきた")
    }

    @Test(arguments: [0, 90, 180, 270])
    func rubyTapsSelectTheBodyWordAndShareItsHighlight(_ rotation: Int) async throws {
        let pdf = try bubble(ruby: true)
        let page = try #require(pdf.page(at: 0))
        page.rotation = rotation
        let source = try #require(page.string) as NSString
        let body = try #require(page.selection(for: source.range(of: "恵"))).bounds(for: page)
        let ruby = try #require(page.selection(for: source.range(of: "え"))).bounds(for: page)
        let tokenizer = TokenizerServiceImpl()
        for bounds in [body, ruby] {
            let word = try #require(await tokenizer.tokenizeWord(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page))
            #expect(word.surface == "恵那")
            #expect(word.annotationReading == "えな")
            #expect(TokenizerServiceImpl.normalizedSelection(word.selection.string ?? "") == "恵那")
            #expect(word.bounds.contains(body))
            #expect(word.highlightBounds.contains { $0.contains(ruby) && $0.intersects(body) })
        }
    }

    @Test(arguments: [0, 90, 180, 270])
    func wrappedWordUsesReadingOrderRatherThanPDFDrawingOrder(_ rotation: Int) async throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 500, height: 700)).pdfData { renderer in
            renderer.beginPage()
            UIColor.black.setStroke()
            renderer.cgContext.stroke(CGRect(x: 150, y: 50, width: 140, height: 160))
            // Store the left column first, opposite to Japanese reading order.
            for (i, glyph) in "本語".enumerated() {
                (String(glyph) as NSString).draw(at: CGPoint(x: 185, y: 80 + CGFloat(i) * 28), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
            }
            ("日" as NSString).draw(at: CGPoint(x: 220, y: 80), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
        }
        let pdf = try #require(PDFDocument(data: data))
        let page = try #require(pdf.page(at: 0))
        page.rotation = rotation
        let source = try #require(page.string) as NSString
        let tokenizer = TokenizerServiceImpl()
        for glyph in ["日", "本", "語"] {
            let bounds = try #require(page.selection(for: source.range(of: glyph))).bounds(for: page)
            let word = try #require(await tokenizer.tokenizeWord(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page))
            #expect(word.surface == "日本語")
            #expect(word.dictionaryResult?.word == "日本語")
            #expect(word.sourceRanges.map { source.substring(with: $0) }.joined() == "日本語")
            #expect(word.highlightBounds.count == 2)
        }
    }

    @Test func punctuationExtractedBeforeItsBodyStillSeparatesVerticalColumns() async throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 500, height: 700)).pdfData { renderer in
            renderer.beginPage()
            UIColor.black.setStroke()
            renderer.cgContext.stroke(CGRect(x: 150, y: 50, width: 140, height: 160))
            let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 24)]
            for (glyph, x, y) in [("本", 185, 80), ("語", 185, 108), ("。", 220, 108), ("日", 220, 80)] {
                (glyph as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: attributes)
            }
        }
        let pdf = try #require(PDFDocument(data: data))
        let page = try #require(pdf.page(at: 0))
        let source = try #require(page.string) as NSString
        let day = source.range(of: "日")
        let period = source.range(of: "。")
        try #require(day.location != NSNotFound && period.location < day.location)
        let bounds = try #require(page.selection(for: day)).bounds(for: page)
        let word = try #require(await TokenizerServiceImpl().tokenizeWord(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page))
        #expect(word.surface == "日")
        #expect(word.context == "日。 本語")
    }

    @Test func sourceVerificationRejectsTheWrongOccurrenceEvenWithIdenticalText() throws {
        let pdf = try EmbeddedTextRegressionTests.pdf(["日本語。日本語"])
        let page = try #require(pdf.page(at: 0))
        let source = try #require(page.string) as NSString
        let first = source.range(of: "日本語"), second = source.range(of: "日本語", options: .backwards)
        let selection = try #require(page.selection(for: first))
        #expect(TokenizerServiceImpl.selection(selection, matches: [first], surface: "日本語", on: page))
        #expect(!TokenizerServiceImpl.selection(selection, matches: [second], surface: "日本語", on: page))
        #expect(!TokenizerServiceImpl.selection(selection, matches: [first, first], surface: "日本語日本語", on: page))
    }

    @Test func partialRubyDoesNotBecomeAFabricatedWholeNameReading() async throws {
        let pdf = try bubble(ruby: true, partialRuby: true)
        let page = try #require(pdf.page(at: 0))
        let source = try #require(page.string) as NSString
        let bounds = try #require(page.selection(for: source.range(of: "恵"))).bounds(for: page)
        let word = try #require(await TokenizerServiceImpl().tokenizeWord(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page))
        #expect(word.surface == "恵那")
        #expect(word.annotationReading == nil)
        #expect(!word.annotationBounds.isEmpty)
    }

    @Test func mixedEmbeddedAndRasterRubyBothRemainHighlighted() async throws {
        let pdf = try bubble(ruby: true, partialRuby: true, rasterRuby: true)
        let page = try #require(pdf.page(at: 0))
        let source = try #require(page.string) as NSString
        let bounds = try #require(page.selection(for: source.range(of: "恵"))).bounds(for: page)
        let word = try #require(await TokenizerServiceImpl().tokenizeWord(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page))
        #expect(word.surface == "恵那")
        #expect(word.annotationReading == nil)
        #expect(word.highlightBounds.contains { $0.contains(CGPoint(x: 254, y: 700 - 143)) })
    }

    @Test func sourceRubyFollowsGeometryRatherThanDrawingOrder() async throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 500, height: 700)).pdfData { renderer in
            renderer.beginPage()
            for (index, glyph) in "あ山田".enumerated() {
                (String(glyph) as NSString).draw(at: CGPoint(x: 220, y: 80 + index * 28), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
            }
            // Reverse the two kana attached to 山 in PDF drawing order.
            for (glyph, y) in [("ま", 121), ("や", 108), ("だ", 136)] {
                (glyph as NSString).draw(at: CGPoint(x: 249, y: y), withAttributes: [.font: UIFont.systemFont(ofSize: 10)])
            }
        }
        let pdf = try #require(PDFDocument(data: data))
        let page = try #require(pdf.page(at: 0))
        let source = try #require(page.string) as NSString
        let bounds = try #require(page.selection(for: source.range(of: "山"))).bounds(for: page)
        let word = try #require(await TokenizerServiceImpl().tokenizeWord(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page))
        #expect(word.surface == "山田")
        #expect(word.annotationReading == "やまだ")
    }

    @Test func rubyCenterWinsOverAnOverlappingPunctuationBox() async throws {
        let pdf = try bubble(ruby: true, overlappingPunctuation: true)
        let page = try #require(pdf.page(at: 0))
        let source = try #require(page.string) as NSString
        let ruby = try #require(page.selection(for: source.range(of: "え"))).bounds(for: page)
        let word = try #require(await TokenizerServiceImpl().tokenizeWord(at: CGPoint(x: ruby.midX, y: ruby.midY), on: page))
        #expect(word.surface == "恵那")
    }

    @Test func aStretchedSmallFontBodyGlyphIsNotClassifiedAsRuby() async throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 500, height: 700)).pdfData { renderer in
            renderer.beginPage()
            for (i, glyph) in "本を".enumerated() {
                (String(glyph) as NSString).draw(at: CGPoint(x: 200, y: 80 + CGFloat(i) * 28), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
            }
            renderer.cgContext.saveGState()
            renderer.cgContext.translateBy(x: 228, y: 80)
            renderer.cgContext.scaleBy(x: 1, y: 2.4)
            ("ま" as NSString).draw(at: .zero, withAttributes: [.font: UIFont.systemFont(ofSize: 10)])
            renderer.cgContext.restoreGState()
        }
        let pdf = try #require(PDFDocument(data: data))
        let page = try #require(pdf.page(at: 0))
        let source = try #require(page.string) as NSString
        let bounds = try #require(page.selection(for: source.range(of: "ま"))).bounds(for: page)
        let word = try #require(await TokenizerServiceImpl().tokenizeWord(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page))
        #expect(word.surface == "ま")
    }

    @Test(arguments: [("日。本語", "日"), ("お！花見", "お")])
    func sourcePunctuationPreventsAWordJoiningAcrossSentences(_ example: (String, String)) async throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 500, height: 700)).pdfData { renderer in
            renderer.beginPage()
            UIColor.black.setStroke()
            renderer.cgContext.stroke(CGRect(x: 150, y: 50, width: 200, height: 100))
            (example.0 as NSString).draw(at: CGPoint(x: 185, y: 80), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
        }
        let pdf = try #require(PDFDocument(data: data))
        let page = try #require(pdf.page(at: 0))
        let source = try #require(page.string) as NSString
        let bounds = try #require(page.selection(for: source.range(of: example.1))).bounds(for: page)
        let word = try #require(await TokenizerServiceImpl().tokenizeWord(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page))
        #expect(word.surface == example.1)
    }

    @Test(arguments: [CGFloat(10), CGFloat(24)])
    func horizontalAnnotationsDoNotEnterVerticalBodyText(_ annotationFont: CGFloat) async throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 500, height: 700)).pdfData { renderer in
            renderer.beginPage()
            UIColor.black.setStroke()
            renderer.cgContext.stroke(CGRect(x: 150, y: 50, width: 160, height: 230))
            for (i, glyph) in "恵那".enumerated() {
                (String(glyph) as NSString).draw(at: CGPoint(x: 220, y: 80 + CGFloat(i) * 28), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
            }
            ("にほん" as NSString).draw(at: CGPoint(x: 180, y: 180), withAttributes: [.font: UIFont.systemFont(ofSize: annotationFont)])
        }
        let pdf = try #require(PDFDocument(data: data))
        let page = try #require(pdf.page(at: 0))
        let source = try #require(page.string) as NSString
        let bounds = try #require(page.selection(for: source.range(of: "恵"))).bounds(for: page)
        let word = try #require(await TokenizerServiceImpl().tokenizeWord(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page))
        #expect(word.surface == "恵那")
        #expect(word.context == "恵那")
    }

    @Test func aThinWhiteLeakDoesNotMergeNeighboringBalloons() async throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 500, height: 700)).pdfData { renderer in
            renderer.beginPage()
            UIColor.black.setStroke()
            renderer.cgContext.stroke(CGRect(x: 160, y: 50, width: 58, height: 180))
            renderer.cgContext.stroke(CGRect(x: 230, y: 50, width: 64, height: 180))
            UIColor.white.setFill()
            renderer.cgContext.fill(CGRect(x: 216, y: 160, width: 17, height: 2))
            for (text, x) in [("日本", CGFloat(178)), ("語学", CGFloat(245))] {
                for (i, glyph) in text.enumerated() {
                    (String(glyph) as NSString).draw(at: CGPoint(x: x, y: 80 + CGFloat(i) * 28), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
                }
            }
        }
        let pdf = try #require(PDFDocument(data: data))
        let page = try #require(pdf.page(at: 0))
        let source = try #require(page.string) as NSString
        let bounds = try #require(page.selection(for: source.range(of: "日"))).bounds(for: page)
        let word = try #require(await TokenizerServiceImpl().tokenizeWord(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page))
        #expect(word.surface == "日本")
        #expect(word.context == "日本")
    }

    @Test(arguments: [0, 90, 180, 270], [0, 90, 180, 270])
    func squareKanjiInVerticalTextIncludesPrintedImageOnlyRuby(_ rotation: Int, _ contentRotation: Int) async throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 500, height: 700)).pdfData { renderer in
            renderer.beginPage()
            renderer.cgContext.translateBy(x: 250, y: 350)
            renderer.cgContext.rotate(by: CGFloat(contentRotation) * .pi / 180)
            renderer.cgContext.translateBy(x: -250, y: -350)
            for (i, glyph) in "本を".enumerated() {
                (String(glyph) as NSString).draw(at: CGPoint(x: 220, y: 300 + CGFloat(i) * 28), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
            }
            let image = UIGraphicsImageRenderer(size: CGSize(width: 14, height: 27)).image { _ in
                for (i, glyph) in "ほん".enumerated() {
                    (String(glyph) as NSString).draw(at: CGPoint(x: 0, y: CGFloat(i) * 12), withAttributes: [.font: UIFont.systemFont(ofSize: 10)])
                }
            }
            // Center the ruby inside the body's vertical extent; it must not
            // accidentally intersect an incorrect above-the-body search strip.
            image.draw(at: CGPoint(x: 249, y: 306))
        }
        let pdf = try #require(PDFDocument(data: data))
        let page = try #require(pdf.page(at: 0))
        let source = try #require(page.string) as NSString
        #expect(source.range(of: "ほん").location == NSNotFound)
        page.rotation = rotation
        let bounds = try #require(page.selection(for: source.range(of: "本"))).bounds(for: page)
        let word = try #require(await TokenizerServiceImpl().tokenizeWord(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page))
        #expect(word.surface == "本")
        #expect(word.annotationReading == nil)
        let angle = CGFloat(contentRotation) * .pi / 180
        let rubyCenter = CGPoint(x: 250 + cos(angle) * 4 - sin(angle) * -32,
                                 y: 700 - (350 + sin(angle) * 4 + cos(angle) * -32))
        #expect(word.highlightBounds.contains { $0.insetBy(dx: -1, dy: -1).contains(rubyCenter) })
    }

    @Test(arguments: [0, 90, 180, 270])
    func clippedBalloonBorderDoesNotExpandPrintedRubyHighlight(_ contentRotation: Int) async throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 500, height: 700)).pdfData { renderer in
            renderer.beginPage()
            let context = renderer.cgContext
            context.translateBy(x: 250, y: 350)
            context.rotate(by: CGFloat(contentRotation) * .pi / 180)
            context.translateBy(x: -250, y: -350)
            for (i, glyph) in "本を".enumerated() {
                (String(glyph) as NSString).draw(at: CGPoint(x: 220, y: 300 + CGFloat(i) * 28), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
            }
            let ruby = UIGraphicsImageRenderer(size: CGSize(width: 14, height: 27)).image { _ in
                for (i, glyph) in "ほん".enumerated() {
                    (String(glyph) as NSString).draw(at: CGPoint(x: 0, y: CGFloat(i) * 12), withAttributes: [.font: UIFont.systemFont(ofSize: 10)])
                }
            }
            ruby.draw(at: CGPoint(x: 244, y: 306))
            // A curved balloon edge can enter the annotation strip briefly.
            // Its clipped tip is small enough to resemble a kana component.
            context.setLineWidth(1)
            context.move(to: CGPoint(x: 256, y: 315))
            context.addLine(to: CGPoint(x: 270, y: 325))
            context.strokePath()
        }
        let pdf = try #require(PDFDocument(data: data))
        let page = try #require(pdf.page(at: 0))
        let source = try #require(page.string) as NSString
        let body = try #require(page.selection(for: source.range(of: "本"))).bounds(for: page)
        let word = try #require(await TokenizerServiceImpl().tokenizeWord(at: CGPoint(x: body.midX, y: body.midY), on: page))
        #expect(word.surface == "本")
        let angle = CGFloat(contentRotation) * .pi / 180
        let outsideRuby = CGPoint(x: 250 + cos(angle) * 9 - sin(angle) * -30,
                                  y: 700 - (350 + sin(angle) * 9 + cos(angle) * -30))
        #expect(!word.highlightBounds.contains { $0.contains(outsideRuby) })
        let rubyCenter = CGPoint(x: 250 + cos(angle) * -1 - sin(angle) * -32,
                                 y: 700 - (350 + sin(angle) * -1 + cos(angle) * -32))
        #expect(word.highlightBounds.contains { $0.insetBy(dx: -1, dy: -1).contains(rubyCenter) })
    }

    @Test func rowMajorExtractionDoesNotTurnVerticalColumnsIntoHorizontalWords() async throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 500, height: 700)).pdfData { renderer in
            renderer.beginPage()
            for (i, pair) in zip(Array("写真とって"), Array("おねえさん")).enumerated() {
                for (glyph, x) in [(pair.0, CGFloat(200)), (pair.1, CGFloat(241))] {
                    (String(glyph) as NSString).draw(at: CGPoint(x: x, y: 80 + CGFloat(i) * 28), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
                }
            }
        }
        let pdf = try #require(PDFDocument(data: data))
        let page = try #require(pdf.page(at: 0))
        let source = try #require(page.string) as NSString
        let tokenizer = TokenizerServiceImpl()
        for glyph in ["写", "真"] {
            let bounds = try #require(page.selection(for: source.range(of: glyph))).bounds(for: page)
            let word = try #require(await tokenizer.tokenizeWord(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page))
            #expect(word.surface == "写真")
            #expect(word.dictionaryResult?.word == "写真")
        }
    }

    @Test func aRegisteredGreetingBeatsASyntheticHonorificNoun() async throws {
        let pdf = try EmbeddedTextRegressionTests.pdf(["おかえり"])
        let page = try #require(pdf.page(at: 0))
        let source = try #require(page.string) as NSString
        let tokenizer = TokenizerServiceImpl()
        for index in 0..<source.length {
            guard !CharacterSet.whitespacesAndNewlines.contains(UnicodeScalar(source.character(at: index))!) else { continue }
            let bounds = try #require(page.selection(for: NSRange(location: index, length: 1))).bounds(for: page)
            let word = try #require(await tokenizer.tokenizeWord(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page))
            #expect(word.surface == "おかえり")
            #expect(word.dictionaryResult?.word == "お帰り")
            #expect(word.dictionaryResult?.glosses.contains { $0.definition.contains("welcome home") } == true)
        }
    }

    private func bubble(ruby: Bool = false, partialRuby: Bool = false, rasterRuby: Bool = false, overlappingPunctuation: Bool = false) throws -> PDFDocument {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 500, height: 700)).pdfData { renderer in
            renderer.beginPage()
            for (text, x) in [("あ恵那", CGFloat(220)), ("いいとこにきた", CGFloat(185))] {
                for (i, glyph) in text.enumerated() {
                    (String(glyph) as NSString).draw(at: CGPoint(x: x, y: 80 + CGFloat(i) * 28), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
                }
            }
            if ruby {
                for (i, glyph) in "えな".enumerated() {
                    if partialRuby && i > 0 { break }
                    (String(glyph) as NSString).draw(at: CGPoint(x: 249, y: 108 + CGFloat(i) * 28), withAttributes: [.font: UIFont.systemFont(ofSize: 10)])
                }
            }
            if rasterRuby {
                let image = UIGraphicsImageRenderer(size: CGSize(width: 14, height: 15)).image { _ in
                    ("な" as NSString).draw(at: .zero, withAttributes: [.font: UIFont.systemFont(ofSize: 10), .foregroundColor: UIColor.black])
                }
                image.draw(at: CGPoint(x: 249, y: 136))
            }
            if overlappingPunctuation {
                ("。" as NSString).draw(at: CGPoint(x: 248, y: 112), withAttributes: [.font: UIFont.systemFont(ofSize: 10)])
            }
        }
        return try #require(PDFDocument(data: data))
    }
}
