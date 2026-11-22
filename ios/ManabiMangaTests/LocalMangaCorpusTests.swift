import Foundation
import Testing
import PDFKit
import UIKit
@testable import ManabiManga

/// Optional private corpus and synthetic reader fixtures. No manga is bundled or committed.
@MainActor
struct LocalMangaCorpusTests {
    nonisolated static var directory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("ValidationCorpus")
    }

    @Test(.enabled(if: FileManager.default.fileExists(atPath: directory.appendingPathComponent(".seed-library").path), "Local simulator library seeding is opt-in"))
    func seedLocalSimulatorLibrary() async throws {
        let service = DocumentServiceImpl()
        let existing = try await service.fetchAllDocuments()
        let urls = try FileManager.default.contentsOfDirectory(at: Self.directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension.lowercased() == "pdf" && $0.lastPathComponent.hasPrefix("yotsuba") }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        var titles = Set(existing.map(\.title))
        var imported = 0
        for url in urls.prefix(4) {
            let metadataTitle = PDFDocument(url: url)?.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String
            let title = metadataTitle.flatMap { $0.isEmpty ? nil : $0 } ?? url.deletingPathExtension().lastPathComponent
            guard titles.insert(title).inserted else { continue }
            let document = try await service.importDocument(from: url)
            try await service.updateReadingPosition(document.id, page: 3, zoom: 1)
            imported += 1
        }
        #expect((try await service.fetchAllDocuments()).count == existing.count + imported)
        #expect((try await service.fetchAllDocuments()).isEmpty == false)
    }

    @Test(.enabled(if: FileManager.default.fileExists(atPath: directory.appendingPathComponent(".seed-reader-ui").path), "Synthetic interaction fixture seeding is opt-in"))
    func seedReaderInteractionFixture() async throws {
        let title = "Reader interaction QA"
        let service = DocumentServiceImpl()
        if let existing = try await service.fetchAllDocuments().first(where: { $0.title == title }) {
            try await service.updateReadingPosition(existing.id, page: 0, zoom: 1)
            return
        }
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: title]
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 500, height: 700), format: format)
        let data = renderer.pdfData { context in
            for page in 0..<2 {
                context.beginPage()
                UIColor.magenta.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 500, height: 700))
                UIColor.white.setFill()
                context.fill(CGRect(x: 10, y: 10, width: 480, height: 680))
                let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 28), .foregroundColor: UIColor.black]
                if page == 0 {
                    ("日本語" as NSString).draw(at: CGPoint(x: 40, y: 120), withAttributes: attributes)
                    ("翻訳家" as NSString).draw(at: CGPoint(x: 200, y: 120), withAttributes: attributes)
                    ("かいて" as NSString).draw(at: CGPoint(x: 360, y: 120), withAttributes: attributes)
                } else {
                    // The two cyan fiducials remain visible at 2× zoom. Their combined
                    // PDF-space bounds are (200,322,100,8), independent of PDFKit APIs.
                    UIColor.cyan.setFill()
                    context.fill(CGRect(x: 200, y: 322, width: 8, height: 8))
                    context.fill(CGRect(x: 292, y: 322, width: 8, height: 8))
                    ("学校" as NSString).draw(at: CGPoint(x: 222, y: 340), withAttributes: attributes)
                }
            }
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Reader interaction QA.pdf")
        try data.write(to: url, options: .atomic)
        defer { try? FileManager.default.removeItem(at: url) }
        let document = try await service.importDocument(from: url)
        try await service.updateReadingPosition(document.id, page: 0, zoom: 1)
        #expect(document.title == title)
        #expect(PDFDocument(data: data)?.pageCount == 2)
    }

    @Test(.enabled(if: FileManager.default.fileExists(atPath: directory.appendingPathComponent(".seed-reader-ui").path), "Synthetic copy fixture seeding is opt-in"))
    func seedWordCopyFixture() async throws {
        let title = "Copy word QA"
        let service = DocumentServiceImpl()
        if try await service.fetchAllDocuments().contains(where: { $0.title == title }) { return }

        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: title]
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 500, height: 700), format: format).pdfData { context in
            context.beginPage()
            UIColor.magenta.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 500, height: 700))
            UIColor.white.setFill()
            context.fill(CGRect(x: 10, y: 10, width: 480, height: 680))
            let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 32), .foregroundColor: UIColor.black]
            for (index, word) in ["学校", "こんにちは", "食べた", "しませんでした"].enumerated() {
                (word as NSString).draw(at: CGPoint(x: 100, y: 120 + index * 115), withAttributes: attributes)
            }
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(title + ".pdf")
        try data.write(to: url, options: .atomic)
        defer { try? FileManager.default.removeItem(at: url) }
        let document = try await service.importDocument(from: url)
        #expect(document.title == title)
    }

    @Test(.enabled(if: FileManager.default.fileExists(atPath: directory.deletingLastPathComponent().appendingPathComponent(".seed-duo-ui").path), "Synthetic Duo fixture seeding is opt-in"))
    func seedDuoSpreadFixture() async throws {
        let title = "Duo spread QA"
        let service = DocumentServiceImpl()
        if let existing = try await service.fetchAllDocuments().first(where: { $0.title == title }) {
            try await service.updateReadingPosition(existing.id, page: 0, zoom: 1)
            return
        }
        let pages: [(word: String, border: UIColor)] = [
            ("漫画", .yellow),
            ("日本語", .cyan),
            ("学校", .magenta),
            ("翻訳家", .green),
            ("水", .red)
        ]
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: title]
        let bounds = CGRect(x: 0, y: 0, width: 500, height: 700)
        let data = UIGraphicsPDFRenderer(bounds: bounds, format: format).pdfData { context in
            for page in pages {
                context.beginPage()
                page.border.setFill()
                context.fill(bounds)
                UIColor.white.setFill()
                context.fill(bounds.insetBy(dx: 10, dy: 10))
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 36), .foregroundColor: UIColor.black
                ]
                (page.word as NSString).draw(at: CGPoint(x: 190, y: 180), withAttributes: attributes)
            }
        }
        let pdf = try #require(PDFDocument(data: data))
        #expect(pdf.pageCount == pages.count)
        for (index, page) in pages.enumerated() {
            #expect(pdf.page(at: index)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) == page.word)
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(title + ".pdf")
        try data.write(to: url, options: .atomic)
        defer { try? FileManager.default.removeItem(at: url) }
        let document = try await service.importDocument(from: url)
        #expect(document.title == title)
    }

    @Test(.enabled(if: FileManager.default.fileExists(atPath: directory.appendingPathComponent(".seed-reader-ui").path), "Synthetic bubble interaction fixture seeding is opt-in"))
    func seedBubbleInteractionFixture() async throws {
        let title = "Bubble interaction QA"
        let service = DocumentServiceImpl()
        if let existing = try await service.fetchAllDocuments().first(where: { $0.title == title }) {
            try await service.updateReadingPosition(existing.id, page: 0, zoom: 1)
            return
        }
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: title]
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 500, height: 700), format: format).pdfData { context in
            context.beginPage()
            UIColor.magenta.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 500, height: 700))
            UIColor.white.setFill()
            context.fill(CGRect(x: 10, y: 10, width: 480, height: 680))
            UIColor.black.setStroke()
            context.cgContext.setLineWidth(2)
            context.cgContext.stroke(CGRect(x: 160, y: 50, width: 125, height: 300))
            let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 24), .foregroundColor: UIColor.black]
            for (text, x) in [("あ恵那", CGFloat(220)), ("いいとこにきた", CGFloat(185))] {
                for (index, glyph) in text.enumerated() {
                    (String(glyph) as NSString).draw(at: CGPoint(x: x, y: 80 + CGFloat(index) * 28), withAttributes: attributes)
                }
            }
            // The real page contains printed ruby without embedded ruby text.
            // Keep it raster-only so a highlight can include its ink without
            // pretending the app has extracted or verified the name's reading.
            let rubyFormat = UIGraphicsImageRendererFormat()
            rubyFormat.scale = 3
            rubyFormat.opaque = false
            let ruby = UIGraphicsImageRenderer(size: CGSize(width: 14, height: 42), format: rubyFormat).image { _ in
                for (index, glyph) in "えな".enumerated() {
                    (String(glyph) as NSString).draw(at: CGPoint(x: 0, y: CGFloat(index) * 28), withAttributes: [.font: UIFont.systemFont(ofSize: 10), .foregroundColor: UIColor.black])
                }
            }
            ruby.draw(at: CGPoint(x: 249, y: 108))
        }
        let pdf = try #require(PDFDocument(data: data))
        let source = try #require(pdf.page(at: 0)?.string)
        #expect(source.contains("え") == false && source.contains("な") == false)
        #expect(pdf.pageCount == 1)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(title + ".pdf")
        try data.write(to: url, options: .atomic)
        defer { try? FileManager.default.removeItem(at: url) }
        let document = try await service.importDocument(from: url)
        try await service.updateReadingPosition(document.id, page: 0, zoom: 1)
        #expect(document.title == title)
    }

    @Test(.enabled(if: FileManager.default.fileExists(atPath: directory.appendingPathComponent(".seed-reader-ui").path), "Disposable library fixtures are opt-in"))
    func seedSwipeDeletionFixtures() async throws {
        let service = DocumentServiceImpl()
        let existingTitles = Set(try await service.fetchAllDocuments().map(\.title))
        for title in ["Scroll fixture Alpha", "Scroll fixture Beta", "Scroll fixture Gamma", "Keep deletion QA", "Swipe deletion QA"] where !existingTitles.contains(title) {
            let format = UIGraphicsPDFRendererFormat()
            format.documentInfo = [kCGPDFContextTitle as String: title]
            let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 500, height: 700), format: format).pdfData { context in
                context.beginPage()
                (title as NSString).draw(at: CGPoint(x: 40, y: 80), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
            }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(title + ".pdf")
            try data.write(to: url, options: .atomic)
            defer { try? FileManager.default.removeItem(at: url) }
            let document = try await service.importDocument(from: url)
            #expect(document.title == title)
        }
    }

    @Test(.enabled(if: FileManager.default.fileExists(atPath: directory.path), "Stage private PDFs with scripts/run_local_corpus.sh"))
    func everyPageGlyphMapping() async throws {
        let urls = try FileManager.default.contentsOfDirectory(at: Self.directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension.lowercased() == "pdf" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        #expect(urls.isEmpty == false)
        let service = TokenizerServiceImpl()
        var report: [[String: Any]] = []
        for url in urls {
            let document = try #require(PDFDocument(url: url))
            var glyphCount = 0, recognized = 0, defined = 0, ambiguous = 0, failures = 0, noTextPages = 0
            var latencies: [Double] = []
            for pageIndex in 0..<document.pageCount {
                let page = try #require(document.page(at: pageIndex))
                let text = page.string ?? ""
                if text.isEmpty { noTextPages += 1; continue }
                var glyphs: [(NSRange, CGRect)] = []
                text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: .byComposedCharacterSequences) { substring, range, _, _ in
                    guard let value = substring, value.range(of: "[\\p{Hiragana}\\p{Katakana}\\p{Han}]", options: .regularExpression) != nil else { return }
                    let sourceRange = NSRange(range, in: text)
                    guard let selection = page.selection(for: sourceRange) else { return }
                    let bounds = selection.bounds(for: page)
                    if bounds.isNull == false && bounds.isInfinite == false && bounds.width > 0 && bounds.height > 0 { glyphs.append((sourceRange, bounds)) }
                }
                for (range, bounds) in glyphs {
                    glyphCount += 1
                    let point = CGPoint(x: bounds.midX, y: bounds.midY)
                    if glyphs.contains(where: { $0.0 != range && $0.1.contains(point) }) { ambiguous += 1; continue }
                    let start = ContinuousClock.now
                    let result = await service.tokenizeWord(at: point, on: page)
                    let duration = start.duration(to: .now)
                    latencies.append(Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15)
                    guard let result else { failures += 1; print("CORPUS_NIL", url.lastPathComponent, pageIndex + 1, range, bounds); continue }
                    recognized += 1
                    if result.dictionaryResult != nil { defined += 1 }
                    let selectableRanges = result.sourceRanges + result.annotationSourceRanges
                    if selectableRanges.contains(where: { NSIntersectionRange($0, range).length > 0 }) == false { failures += 1; print("CORPUS_WRONG_RANGE", url.lastPathComponent, pageIndex + 1, range, selectableRanges) }
                    // Independently verify positions: PDFKit's selected string may
                    // follow drawing order rather than the bubble's reading order.
                    let source = text as NSString
                    func valid(_ candidate: NSRange) -> Bool {
                        candidate.location != NSNotFound && candidate.location >= 0 && candidate.length > 0
                            && candidate.location <= source.length && candidate.length <= source.length - candidate.location
                    }
                    func normalized(_ value: String) -> String {
                        value.components(separatedBy: .whitespacesAndNewlines).joined().precomposedStringWithCanonicalMapping
                    }
                    var body = Set<Int>(), reconstructed = "", validBody = true
                    for candidate in result.sourceRanges {
                        guard valid(candidate), source.rangeOfComposedCharacterSequences(for: candidate) == candidate else {
                            validBody = false; break
                        }
                        let positions = Set(candidate.location..<NSMaxRange(candidate))
                        guard body.isDisjoint(with: positions) else { validBody = false; break }
                        body.formUnion(positions)
                        reconstructed += source.substring(with: candidate)
                    }
                    var annotations = Set<Int>(), validAnnotations = true
                    for candidate in result.annotationSourceRanges {
                        guard valid(candidate), source.rangeOfComposedCharacterSequences(for: candidate) == candidate else {
                            validAnnotations = false; break
                        }
                        let positions = Set(candidate.location..<NSMaxRange(candidate))
                        guard body.isDisjoint(with: positions), annotations.isDisjoint(with: positions) else {
                            validAnnotations = false; break
                        }
                        annotations.formUnion(positions)
                    }
                    var selected = Set<Int>(), validSelection = true
                    if result.selection.pages.count != 1 || result.selection.pages.first !== page {
                        validSelection = false
                    } else {
                        for index in 0..<result.selection.numberOfTextRanges(on: page) {
                            let candidate = result.selection.range(at: index, on: page)
                            guard valid(candidate) else { validSelection = false; break }
                            selected.formUnion(candidate.location..<NSMaxRange(candidate))
                        }
                    }
                    let whitespace = Set((0..<source.length).filter { offset in
                        UnicodeScalar(source.character(at: offset)).map(CharacterSet.whitespacesAndNewlines.contains) == true
                    })
                    let expected = body.subtracting(whitespace)
                    if !validBody || !validAnnotations || !validSelection || expected.isEmpty
                        || normalized(reconstructed) != normalized(result.surface)
                        || selected.subtracting(whitespace) != expected {
                        failures += 1
                        print("CORPUS_SOURCE_POSITION_MISMATCH", url.lastPathComponent, pageIndex + 1, range)
                    }
                    if !([result.bounds] + result.annotationBounds).contains(where: { $0.insetBy(dx: -0.01, dy: -0.01).contains(point) }) {
                        failures += 1
                    }
                }
            }
            let sorted = latencies.sorted()
            report.append(["file": url.lastPathComponent, "pages": document.pageCount, "noTextPages": noTextPages,
                           "japaneseGlyphs": glyphCount, "ambiguousOverlaps": ambiguous, "recognizedTaps": recognized,
                           "dictionaryBackedTaps": defined, "mappingFailures": failures,
                           "medianMilliseconds": sorted.isEmpty ? 0 : sorted[sorted.count / 2],
                           "p95Milliseconds": sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]])
            #expect(failures == 0, "Mapping failures in \(url.lastPathComponent)")
        }
        let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: Self.directory.appendingPathComponent("audit-results.json"))
        print("LOCAL_CORPUS_AUDIT", String(decoding: data, as: UTF8.self))
    }
}
