// swiftc -parse-as-library ManabiManga/Services/{DictionaryService,JapaneseDeinflector,TokenizerService}.swift scripts/check_manga_semantics.swift -o /tmp/check-manga-semantics
// /tmp/check-manga-semantics --database ManabiManga/Resources/jmdict.db --goldens docs/manga-semantic-goldens.json --pdf-directory /path/to/private/pdfs --output /tmp/semantic-results.json
import Foundation
import PDFKit
import CryptoKit

private struct Manifest: Decodable {
    let documents: [DocumentGolden]
}
private struct DocumentGolden: Decodable {
    let filename: String
    let sha256: String
    let goldens: [WordGolden]
}
private struct WordGolden: Decodable {
    enum ExpectedStatus: String, Decodable { case found, likelyName }
    let page: Int
    let surface: String
    let sourceRanges: [[Int]]
    let headwords: [String]
    let reading: String
    let glossContains: String
    let requirePrimary: Bool
    let expectedStatus: ExpectedStatus?
    let partOfSpeech: String?
}

@main
private struct SemanticCheck {
    static func main() async {
        do { try await run() }
        catch { fputs("Semantic check failed: \(error.localizedDescription)\n", stderr); exit(2) }
    }
    @MainActor private static func run() async throws {
        var args = Array(CommandLine.arguments.dropFirst())
        func option(_ key: String) throws -> String {
            guard let i = args.firstIndex(of: key), i + 1 < args.count else {
                throw NSError(domain: "SemanticCheck", code: 1, userInfo: [NSLocalizedDescriptionKey: "Missing \(key)"])
            }
            let value = args[i + 1]
            args.removeSubrange(i...i + 1)
            return value
        }
        let database = try option("--database")
        let goldenPath = try option("--goldens")
        let directory = URL(fileURLWithPath: try option("--pdf-directory"))
        let output = URL(fileURLWithPath: try option("--output"))
        let manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: URL(fileURLWithPath: goldenPath)))
        let dictionary = DictionaryServiceImpl(databaseURL: URL(fileURLWithPath: database))
        let tokenizer = TokenizerServiceImpl(dictionary: dictionary)
        var reports: [[String: Any]] = []
        var totalTaps = 0, totalFailures = 0, wordCount = 0
        for source in manifest.documents {
            let url = directory.appendingPathComponent(source.filename)
            let hash = SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
            guard hash == source.sha256, let pdf = PDFDocument(url: url) else {
                throw NSError(domain: "SemanticCheck", code: 2, userInfo: [NSLocalizedDescriptionKey: "Missing or changed PDF \(source.filename)"])
            }
            for golden in source.goldens {
                wordCount += 1
                guard let page = pdf.page(at: golden.page - 1), let text = page.string else {
                    throw NSError(domain: "SemanticCheck", code: 3, userInfo: [NSLocalizedDescriptionKey: "Missing page text"])
                }
                let ns = text as NSString
                guard golden.sourceRanges.allSatisfy({ $0.count == 2 && $0[0] >= 0 && $0[1] > 0
                    && $0[0] <= ns.length && $0[1] <= ns.length - $0[0] }) else {
                    throw NSError(domain: "SemanticCheck", code: 4, userInfo: [NSLocalizedDescriptionKey: "Invalid golden source range"])
                }
                let ranges = golden.sourceRanges.map { NSRange(location: $0[0], length: $0[1]) }
                let reconstructed = ranges.map { ns.substring(with: $0) }.joined()
                guard normalized(reconstructed) == normalized(golden.surface) else {
                    throw NSError(domain: "SemanticCheck", code: 4, userInfo: [NSLocalizedDescriptionKey: "Golden source ranges changed for \(golden.surface)"])
                }
                var issues: [String] = []
                var matchedPrimary = 0, matchedAlternative = 0, reorderedSelections = 0
                for range in ranges {
                    totalTaps += 1
                    guard let seed = page.selection(for: range) else { issues.append("No glyph selection at \(range.location)"); continue }
                    let bounds = seed.bounds(for: page)
                    guard let word = await tokenizer.tokenizeWord(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page) else {
                        issues.append("No word at \(range.location)"); continue
                    }
                    if word.surface != golden.surface { issues.append("Wrong surface at \(range.location): \(word.surface)"); continue }
                    let actualRanges = word.sourceRanges.flatMap { Array($0.location..<NSMaxRange($0)) }
                    let expectedRanges = ranges.flatMap { Array($0.location..<NSMaxRange($0)) }
                    if actualRanges != expectedRanges { issues.append("Wrong source ranges at \(range.location)") }
                    let mappingIssues = sourcePositionIssues(for: word, on: page, in: text)
                    issues += mappingIssues.map { "\($0) at \(range.location)" }
                    if mappingIssues.isEmpty, normalized(word.selection.string ?? "") != normalized(word.surface) {
                        reorderedSelections += 1
                    }
                    var result: DictionaryResult?
                    if let resolved = word.dictionaryResult { result = resolved }
                    else { result = await dictionary.lookup(word.surface, lemma: word.lemma) }
                    if result == nil || result?.status == .notFound {
                        result = JapaneseNameEvidence.likelyName(surface: word.surface,
                            annotationReading: word.annotationReading, context: word.context) ?? result
                    }
                    if golden.expectedStatus == .likelyName {
                        guard let result, result.status == .likelyName,
                              golden.headwords.contains(result.word), result.reading == golden.reading,
                              result.glosses.isEmpty, result.alternatives.isEmpty, result.entryID == nil else {
                            issues.append("Missing or overstated name hint at \(range.location)"); continue
                        }
                        if golden.reading.isEmpty && (word.annotationReading != nil || !word.annotationSourceRanges.isEmpty) {
                            issues.append("Unexpected source ruby or guessed reading at \(range.location)"); continue
                        }
                        matchedPrimary += 1
                        continue
                    }
                    guard let result, result.status == .found else { issues.append("No definition at \(range.location)"); continue }
                    func matches(_ entry: DictionaryResult) -> Bool {
                        golden.headwords.contains(entry.word) && entry.reading == golden.reading
                            && entry.glosses.contains { $0.definition.localizedCaseInsensitiveContains(golden.glossContains) }
                            && (golden.partOfSpeech == nil || entry.glosses.contains { $0.partOfSpeech.contains(golden.partOfSpeech!) })
                    }
                    if matches(result) { matchedPrimary += 1 }
                    else if golden.requirePrimary == false && result.alternatives.contains(where: matches) { matchedAlternative += 1 }
                    else { issues.append("Wrong meaning at \(range.location): primary \(result.word)/\(result.reading)") }
                }
                totalFailures += issues.count
                reports.append(["filename": source.filename, "pdfSHA256": hash, "page": golden.page, "surface": golden.surface,
                                "glyphTaps": ranges.count, "primaryMatches": matchedPrimary, "alternativeMatches": matchedAlternative,
                                "requiresPrimary": golden.requirePrimary, "expectedStatus": golden.expectedStatus?.rawValue ?? "found",
                                "reorderedSelections": reorderedSelections, "failures": issues])
            }
        }
        let report: [String: Any] = ["scope": "Independent visually selected words, exact source ranges, readings and contextual senses", "wordCount": wordCount,
                                     "glyphTaps": totalTaps, "failures": totalFailures, "words": reports]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: output)
        print("Semantic goldens: \(wordCount) words, \(totalTaps) glyph taps, \(totalFailures) failures")
        if totalFailures > 0 { exit(1) }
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
}
