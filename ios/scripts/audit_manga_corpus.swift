// Compile with the production services, then supply local PDFs or an extraction manifest:
// swiftc -parse-as-library ManabiManga/Services/{DictionaryService,JapaneseDeinflector,TokenizerService}.swift \
//   scripts/audit_manga_corpus.swift -o /tmp/audit-manga
// /tmp/audit-manga --database ManabiManga/Resources/jmdict.db \
//   --manifest /tmp/manabi-corpus-fixtures/manifest.json --output docs/manga-corpus-validation.json
// Manga PDFs stay outside the repository. Reports contain filenames, page numbers,
// offsets and aggregate measurements, never page text or private absolute paths.
import Foundation
import PDFKit
import CryptoKit

private struct Input: Decodable {
    let file: String
    let source: String
    let originalPages: [Int]?
}
private struct Timing: Codable {
    let count: Int
    let medianMilliseconds: Double
    let p95Milliseconds: Double
    let maxMilliseconds: Double
    init(_ samples: [Double]) {
        let values = samples.sorted()
        count = values.count
        medianMilliseconds = values.isEmpty ? 0 : values[values.count / 2]
        p95Milliseconds = values.isEmpty ? 0 : values[min(values.count - 1, Int(Double(values.count) * 0.95))]
        maxMilliseconds = values.last ?? 0
    }
}
private struct Failure: Codable {
    let page: Int
    let sourceOffset: Int?
    let reason: String
}
private struct PageReport: Codable {
    let page: Int
    var hasEmbeddedText = false
    var japaneseCharacters = 0
    var invalidSourceGeometry = 0
    var invalidSourceOffsets: [Int] = []
    var ambiguousCenters = 0
    var resolvedTaps = 0
    var unresolvedTaps = 0
    var unresolvedSourceOffsets: [Int] = []
    var dictionaryBackedTaps = 0
    var dictionaryMissTaps = 0
    var lookupOccurrences = 0
    var dictionaryMissOccurrences = 0
    var blankTaps = 0
    var punctuationTaps = 0
    var ambiguousPunctuationCenters = 0
    var ambiguousPunctuationSelections = 0
    var reorderedSelectionTaps = 0
    var failures: [Failure] = []
    var coldMilliseconds: Double = 0
    var warmTiming = Timing([])
}
private struct DocumentReport: Codable {
    let filename: String
    let scope: String
    let availablePageCount: Int
    let inputFingerprint: ArtifactFingerprint?
    let pages: [PageReport]
    let error: String?
}
private struct ArtifactFingerprint: Codable, Equatable {
    let filename: String
    let sha256: String
    let byteCount: Int
}
private struct Report: Codable {
    let artifacts: [ArtifactFingerprint]
    let generatedAt: String
    let environment: String
    let scope: String
    let limitations: [String]
    let documents: [DocumentReport]
    let totalPages: Int
    let embeddedTextPages: Int
    let japaneseCharacters: Int
    let invalidSourceGeometry: Int
    let ambiguousCenters: Int
    let resolvedTaps: Int
    let unresolvedTaps: Int
    let dictionaryBackedTaps: Int
    let dictionaryMissTaps: Int
    let lookupOccurrences: Int
    let dictionaryMissOccurrences: Int
    let blankTaps: Int
    let punctuationTaps: Int
    let ambiguousPunctuationCenters: Int
    let ambiguousPunctuationSelections: Int
    let reorderedSelectionTaps: Int
    let invariantFailures: Int
    let coldPageTiming: Timing
    let warmTapTiming: Timing
}
private struct Glyph {
    let range: NSRange
    let bounds: CGRect
    let japanese: Bool
    let punctuation: Bool
}

/// Optional private review queue, not semantic ground truth. Keep its output
/// outside Git: it contains the selected manga words and dictionary senses.
private struct LookupReview: Encodable {
    let filename: String
    let page: Int
    let sourceRangesUTF16: [[Int]]
    let surface: String
    let headword: String?
    let reading: String?
    let definitions: [String]
    let alternativeHeadwords: [String]
    let status: String
}

@main
private struct CorpusAudit {
    @MainActor static func main() async throws {
        var args = Array(CommandLine.arguments.dropFirst())
        func option(_ name: String) -> String? {
            guard let index = args.firstIndex(of: name), index + 1 < args.count else { return nil }
            let value = args[index + 1]
            args.removeSubrange(index...index + 1)
            return value
        }
        guard let database = option("--database"), let output = option("--output") else {
            fputs("Required: --database PATH --output PATH [--manifest PATH] [PDF ...]\n", stderr)
            exit(2)
        }
        let manifest = option("--manifest")
        let reviewOutput = option("--lookup-review-output")
        let reviewHandle: FileHandle?
        if let reviewOutput {
            guard FileManager.default.createFile(atPath: reviewOutput, contents: nil) else {
                throw NSError(domain: "CorpusAudit", code: 4,
                              userInfo: [NSLocalizedDescriptionKey: "Cannot create private lookup review output"])
            }
            reviewHandle = try FileHandle(forWritingTo: URL(fileURLWithPath: reviewOutput))
        } else { reviewHandle = nil }
        defer { try? reviewHandle?.close() }
        let reviewEncoder = JSONEncoder()
        reviewEncoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let sourceDirectory = URL(fileURLWithPath: option("--source-directory") ?? "ManabiManga/Services")
        let artifactURLs = ["DictionaryService.swift", "JapaneseDeinflector.swift", "TokenizerService.swift"]
            .map { sourceDirectory.appendingPathComponent($0) } + [URL(fileURLWithPath: database)]
        let fingerprints = try artifactURLs.map(fingerprint)
        var inputs: [Input] = []
        if let manifest {
            let manifestURL = URL(fileURLWithPath: manifest).standardizedFileURL
            let decoded = try JSONDecoder().decode([Input].self, from: Data(contentsOf: manifestURL))
            inputs = decoded.map {
                let file = URL(fileURLWithPath: $0.file, relativeTo: manifestURL.deletingLastPathComponent()).standardizedFileURL.path
                return Input(file: file, source: $0.source, originalPages: $0.originalPages)
            }
        }
        inputs += args.map { Input(file: $0, source: $0, originalPages: nil) }
        guard !inputs.isEmpty else {
            fputs("Supply a manifest or one or more local PDFs.\n", stderr)
            exit(2)
        }
        let dictionary = DictionaryServiceImpl(databaseURL: URL(fileURLWithPath: database))
        // Initialization errors must fail the audit instead of becoming thousands of misses.
        guard let reference = await dictionary.lookup("本", lemma: nil),
              reference.status == .found, !reference.glosses.isEmpty else {
            fputs("Dictionary unavailable or missing the 本 reference entry.\n", stderr)
            exit(2)
        }
        let tokenizer = TokenizerServiceImpl(dictionary: dictionary)
        var documents: [DocumentReport] = []
        var allCold: [Double] = []
        var allWarm: [Double] = []
        for input in inputs {
            let filename = URL(fileURLWithPath: input.source).lastPathComponent
            let inputURL = URL(fileURLWithPath: input.file)
            let inputFingerprint = try? fingerprint(inputURL)
            guard let inputFingerprint, let document = PDFDocument(url: inputURL) else {
                documents.append(DocumentReport(filename: filename, scope: "unreadable", availablePageCount: 0,
                                                inputFingerprint: inputFingerprint, pages: [], error: "PDF unavailable or invalid"))
                continue
            }
            if let originals = input.originalPages, originals.count != document.pageCount {
                throw NSError(domain: "CorpusAudit", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "Manifest page count does not match \(filename)"])
            }
            var pageReports: [PageReport] = []
            for pageIndex in 0..<document.pageCount {
                guard let page = document.page(at: pageIndex) else { continue }
                let originalPage = input.originalPages?[pageIndex] ?? pageIndex + 1
                var report = PageReport(page: originalPage)
                let source = page.string ?? ""
                report.hasEmbeddedText = !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                var glyphs: [Glyph] = []
                source.enumerateSubstrings(in: source.startIndex..<source.endIndex,
                                           options: .byComposedCharacterSequences) { value, range, _, _ in
                    guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                    let japanese = containsJapanese(value)
                    if japanese { report.japaneseCharacters += 1 }
                    let nsRange = NSRange(range, in: source)
                    guard let selection = page.selection(for: nsRange),
                          normalized(selection.string ?? "") == normalized(value) else {
                        if japanese {
                            report.invalidSourceGeometry += 1
                            report.invalidSourceOffsets.append(nsRange.location)
                        }
                        return
                    }
                    let bounds = selection.bounds(for: page)
                    guard !bounds.isEmpty, !bounds.isNull, !bounds.isInfinite else {
                        if japanese {
                            report.invalidSourceGeometry += 1
                            report.invalidSourceOffsets.append(nsRange.location)
                        }
                        return
                    }
                    let punctuation = !japanese && value.unicodeScalars.contains { CharacterSet.punctuationCharacters.contains($0) }
                    glyphs.append(Glyph(range: nsRange, bounds: bounds, japanese: japanese, punctuation: punctuation))
                }
                var warm: [Double] = []
                var first = true
                var reviewedSelections = Set<String>()
                for glyph in glyphs where glyph.japanese {
                    let point = CGPoint(x: glyph.bounds.midX, y: glyph.bounds.midY)
                    let overlapping = glyphs.filter { $0.japanese && $0.bounds.contains(point) }
                    let ambiguous = overlapping.count > 1
                    if ambiguous { report.ambiguousCenters += 1 }
                    let start = ProcessInfo.processInfo.systemUptime
                    let word = await tokenizer.tokenizeWord(at: point, on: page)
                    let elapsed = (ProcessInfo.processInfo.systemUptime - start) * 1_000
                    if first {
                        report.coldMilliseconds = elapsed
                        allCold.append(elapsed)
                        first = false
                    } else { warm.append(elapsed); allWarm.append(elapsed) }
                    guard let word else {
                        report.unresolvedTaps += 1
                        report.unresolvedSourceOffsets.append(glyph.range.location)
                        continue
                    }
                    report.resolvedTaps += 1
                    var lookupResult = word.dictionaryResult
                    if lookupResult?.status != .found || lookupResult?.glosses.isEmpty != false {
                        lookupResult = await dictionary.lookup(word.surface, lemma: word.lemma)
                    }
                    let found = lookupResult?.status == .found && lookupResult?.glosses.isEmpty == false
                    if found { report.dictionaryBackedTaps += 1 }
                    else { report.dictionaryMissTaps += 1 }
                    let selectionKey = word.sourceRanges.map { "\($0.location):\($0.length)" }.joined(separator: ",")
                    if reviewedSelections.insert(selectionKey).inserted {
                        report.lookupOccurrences += 1
                        if !found { report.dictionaryMissOccurrences += 1 }
                        if let reviewHandle {
                            let review = LookupReview(filename: filename, page: originalPage,
                                                      sourceRangesUTF16: word.sourceRanges.map { [$0.location, $0.length] },
                                                      surface: word.surface, headword: lookupResult?.word,
                                                      reading: lookupResult?.reading,
                                                      definitions: lookupResult?.glosses.map(\.definition) ?? [],
                                                      alternativeHeadwords: lookupResult?.alternatives.map(\.word) ?? [],
                                                      status: lookupResult.map { String(describing: $0.status) } ?? "noResult")
                            var line = try reviewEncoder.encode(review)
                            line.append(0x0A)
                            try reviewHandle.write(contentsOf: line)
                        }
                    }
                    func fail(_ reason: String) {
                        report.failures.append(Failure(page: originalPage, sourceOffset: glyph.range.location, reason: reason))
                    }
                    let sourceIssues = sourcePositionIssues(for: word, on: page, in: source)
                    sourceIssues.forEach(fail)
                    if sourceIssues.isEmpty, normalized(word.selection.string ?? "") != normalized(word.surface) {
                        // PDFKit exposes drawing order, which need not be a bubble's reading order.
                        report.reorderedSelectionTaps += 1
                    }
                    let allowedHits = ambiguous ? overlapping : [glyph]
                    if !allowedHits.contains(where: { hit in
                        (word.sourceRanges + word.annotationSourceRanges).contains { NSIntersectionRange($0, hit.range).length == hit.range.length }
                    }) { fail("Selection excludes the tapped glyph") }
                    if !([word.bounds] + word.annotationBounds).contains(where: { $0.insetBy(dx: -0.01, dy: -0.01).contains(point) }) {
                        fail("Highlight bounds exclude the tapped point")
                    }
                    if let result = word.dictionaryResult, result.glosses.isEmpty {
                        fail("Dictionary-backed selection has no definitions")
                    }
                }
                // Punctuation is a negative target, unlike Latin letters or digits that
                // can belong to mixed Japanese words. Overlapping OCR boxes make some
                // centers ambiguous; exercise them but report them separately from
                // unambiguous punctuation. A returned word must include a Japanese
                // glyph whose actual bounds contain the point, not just a nearby word.
                for glyph in glyphs where glyph.punctuation {
                    let point = CGPoint(x: glyph.bounds.midX, y: glyph.bounds.midY)
                    let overlapping = glyphs.filter { $0.japanese && $0.bounds.contains(point) }
                    report.punctuationTaps += 1
                    if !overlapping.isEmpty { report.ambiguousPunctuationCenters += 1 }
                    guard let word = await tokenizer.tokenizeWord(at: point, on: page) else { continue }
                    if overlapping.isEmpty {
                        report.failures.append(Failure(page: originalPage, sourceOffset: glyph.range.location,
                                                       reason: "Unambiguous punctuation center selected a word"))
                    } else {
                        report.ambiguousPunctuationSelections += 1
                        if !overlapping.contains(where: { hit in
                            (word.sourceRanges + word.annotationSourceRanges).contains { NSIntersectionRange($0, hit.range).length == hit.range.length }
                        }) {
                            report.failures.append(Failure(page: originalPage, sourceOffset: glyph.range.location,
                                                           reason: "Ambiguous punctuation selection excludes overlapping Japanese glyphs"))
                        }
                    }
                }
                // Probe a reproducible page grid, excluding all visible source glyphs and
                // a margin larger than the reader's permitted hit tolerance.
                let bounds = page.bounds(for: .cropBox)
                for xFraction in [0.02, 0.25, 0.5, 0.75, 0.98] {
                    for yFraction in [0.02, 0.25, 0.5, 0.75, 0.98] {
                        let point = CGPoint(x: bounds.minX + bounds.width * xFraction,
                                            y: bounds.minY + bounds.height * yFraction)
                        guard !glyphs.contains(where: { $0.bounds.insetBy(dx: -3, dy: -3).contains(point) }) else { continue }
                        report.blankTaps += 1
                        if await tokenizer.tokenizeWord(at: point, on: page) != nil {
                            report.failures.append(Failure(page: originalPage, sourceOffset: nil,
                                                           reason: "Blank page point selected a word"))
                        }
                    }
                }
                report.warmTiming = Timing(warm)
                pageReports.append(report)
            }
            guard try fingerprint(inputURL) == inputFingerprint else {
                throw NSError(domain: "CorpusAudit", code: 3,
                              userInfo: [NSLocalizedDescriptionKey: "Input PDF changed during the audit: \(filename)"])
            }
            documents.append(DocumentReport(filename: filename,
                                            scope: input.originalPages == nil ? "all pages" : "extracted pages listed below",
                                            availablePageCount: document.pageCount, inputFingerprint: inputFingerprint,
                                            pages: pageReports, error: nil))
            fputs("Audited \(filename): \(pageReports.count) pages\n", stderr)
        }
        let pages = documents.flatMap(\.pages)
        func total(_ key: KeyPath<PageReport, Int>) -> Int { pages.reduce(0) { $0 + $1[keyPath: key] } }
        let failures = pages.reduce(0) { $0 + $1.failures.count }
        guard try artifactURLs.map(fingerprint) == fingerprints else {
            throw NSError(domain: "CorpusAudit", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "Production sources or dictionary changed during the audit; rebuild and rerun."])
        }
        let report = Report(artifacts: fingerprints, generatedAt: ISO8601DateFormatter().string(from: Date()),
                            environment: ProcessInfo.processInfo.operatingSystemVersionString,
                            scope: "Production tokenizer and dictionary, direct PDF-coordinate glyph-center taps; UI gestures are verified separately.",
                            limitations: [
                                "Source-range invariants verify mapping, not Japanese segmentation or definition semantics.",
                                "Exact selected source positions and reading-order reconstruction are checked independently; only source whitespace is ignored when PDFKit coalesces ranges.",
                                "Furigana taps may resolve to their body word; annotation source ranges remain separate from body selection ranges.",
                                "Lookup occurrences count distinct source-range selections, not independently labeled Japanese words. Optional lookup review output is an unverified private queue.",
                                "Embedded OCR errors remain source errors; dictionary misses include names, colloquialisms and malformed text.",
                                "Only listed pages were audited. Extracted-page input is not whole-volume coverage.",
                                "Overlapping glyph centers may validly resolve to another glyph containing the same point.",
                                "Punctuation centers overlapping Japanese glyph bounds are reported separately; they may dismiss or select the overlapping glyph.",
                                "Latin letters and digits are not negative targets because they may belong to mixed Japanese terms.",
                                "Unresolved Japanese glyph taps and invalid Japanese source geometry fail this audit; there are no implicit exceptions.",
                                "Input fingerprints identify the exact audited PDF, including an extracted PDF when a manifest supplies original page numbers.",
                                "Cold timing is the first Japanese tap per page; subsequent taps can still initialize other text runs."
                            ], documents: documents, totalPages: pages.count,
                            embeddedTextPages: pages.filter(\.hasEmbeddedText).count,
                            japaneseCharacters: total(\.japaneseCharacters), invalidSourceGeometry: total(\.invalidSourceGeometry),
                            ambiguousCenters: total(\.ambiguousCenters), resolvedTaps: total(\.resolvedTaps),
                            unresolvedTaps: total(\.unresolvedTaps), dictionaryBackedTaps: total(\.dictionaryBackedTaps),
                            dictionaryMissTaps: total(\.dictionaryMissTaps),
                            lookupOccurrences: total(\.lookupOccurrences), dictionaryMissOccurrences: total(\.dictionaryMissOccurrences),
                            blankTaps: total(\.blankTaps),
                            punctuationTaps: total(\.punctuationTaps),
                            ambiguousPunctuationCenters: total(\.ambiguousPunctuationCenters),
                            ambiguousPunctuationSelections: total(\.ambiguousPunctuationSelections),
                            reorderedSelectionTaps: total(\.reorderedSelectionTaps),
                            invariantFailures: failures, coldPageTiming: Timing(allCold), warmTapTiming: Timing(allWarm))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(report).write(to: URL(fileURLWithPath: output), options: .atomic)
        print("Pages: \(pages.count); Japanese characters: \(report.japaneseCharacters); resolved: \(report.resolvedTaps); unresolved: \(report.unresolvedTaps); invalid geometry: \(report.invalidSourceGeometry); invariant failures: \(failures); punctuation taps: \(report.punctuationTaps); ambiguous punctuation centers: \(report.ambiguousPunctuationCenters)")
        if failures > 0 || report.unresolvedTaps > 0 || report.invalidSourceGeometry > 0
            || documents.contains(where: { $0.error != nil }) { exit(1) }
    }

    private static func fingerprint(_ url: URL) throws -> ArtifactFingerprint {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        return ArtifactFingerprint(filename: url.lastPathComponent,
                                   sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(),
                                   byteCount: data.count)
    }

    private static func normalized(_ text: String) -> String {
        text.components(separatedBy: .whitespacesAndNewlines).joined().precomposedStringWithCanonicalMapping
    }

    /// Independent audit of PDFKit's selected positions, not its drawing-order string.
    /// Do not replace this with the production tokenizer's selection helper.
    @MainActor private static func sourcePositionIssues(for word: TokenizedWord, on page: PDFPage, in text: String) -> [String] {
        guard word.selection.pages.count == 1, word.selection.pages.first === page else {
            return ["Selection does not contain exactly the intended page"]
        }
        let source = text as NSString
        func valid(_ range: NSRange) -> Bool {
            range.location != NSNotFound && range.location >= 0 && range.length > 0
                && range.location <= source.length && range.length <= source.length - range.location
        }
        var body = Set<Int>(), reconstructed = ""
        for range in word.sourceRanges {
            guard valid(range), source.rangeOfComposedCharacterSequences(for: range) == range else {
                return ["Invalid or incomplete body source range"]
            }
            let positions = Set(range.location..<NSMaxRange(range))
            guard body.isDisjoint(with: positions) else { return ["Overlapping body source ranges"] }
            body.formUnion(positions)
            reconstructed += source.substring(with: range)
        }
        guard !body.isEmpty, normalized(reconstructed) == normalized(word.surface) else {
            return ["Reading-order source ranges differ from surface"]
        }
        var annotations = Set<Int>()
        for range in word.annotationSourceRanges {
            guard valid(range), source.rangeOfComposedCharacterSequences(for: range) == range else {
                return ["Invalid or incomplete annotation source range"]
            }
            let positions = Set(range.location..<NSMaxRange(range))
            guard positions.isDisjoint(with: body), positions.isDisjoint(with: annotations) else {
                return ["Annotation source ranges overlap body or another annotation"]
            }
            annotations.formUnion(positions)
        }
        var selected = Set<Int>()
        for index in 0..<word.selection.numberOfTextRanges(on: page) {
            let range = word.selection.range(at: index, on: page)
            guard valid(range) else { return ["Invalid PDFSelection source range"] }
            selected.formUnion(range.location..<NSMaxRange(range))
        }
        // Ignore only whitespace actually present at these source offsets. Identical
        // characters elsewhere on the page can never substitute for the intended glyphs.
        let whitespace = Set((0..<source.length).filter { offset in
            UnicodeScalar(source.character(at: offset)).map(CharacterSet.whitespacesAndNewlines.contains) == true
        })
        let expected = body.subtracting(whitespace)
        guard !expected.isEmpty, selected.subtracting(whitespace) == expected else {
            return ["PDFSelection source positions differ from intended body ranges"]
        }
        let extractionOrder = word.sourceRanges.sorted { $0.location < $1.location }
            .map { source.substring(with: $0) }.joined()
        guard normalized(word.selection.string ?? "") == normalized(extractionOrder) else {
            return ["PDFSelection text differs from extraction-order source text"]
        }
        return []
    }
    private static func containsJapanese(_ text: String) -> Bool {
        text.unicodeScalars.contains {
            [0x3005, 0x3006, 0x3007, 0x303B].contains($0.value)
                || (CharacterSet.letters.contains($0) && ((0x3040...0x30ff).contains($0.value)
                || (0x3400...0x9fff).contains($0.value) || (0xff66...0xff9f).contains($0.value)
                || (0x20000...0x323af).contains($0.value)))
        }
    }
}
