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
    let page: Int
    let surface: String
    let sourceRanges: [[Int]]
    let headwords: [String]
    let reading: String
    let glossContains: String
    let requirePrimary: Bool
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
                let ranges = golden.sourceRanges.map { NSRange(location: $0[0], length: $0[1]) }
                guard let page = pdf.page(at: golden.page - 1), let text = page.string else {
                    throw NSError(domain: "SemanticCheck", code: 3, userInfo: [NSLocalizedDescriptionKey: "Missing page text"])
                }
                let ns = text as NSString
                let reconstructed = ranges.map { ns.substring(with: $0) }.joined()
                guard TokenizerServiceImpl.normalizedSelection(reconstructed) == golden.surface else {
                    throw NSError(domain: "SemanticCheck", code: 4, userInfo: [NSLocalizedDescriptionKey: "Golden source ranges changed for \(golden.surface)"])
                }
                var issues: [String] = []
                var matchedPrimary = 0, matchedAlternative = 0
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
                    if TokenizerServiceImpl.normalizedSelection(word.selection.string ?? "") != golden.surface { issues.append("Wrong highlight text at \(range.location)") }
                    let result: DictionaryResult?
                    if let resolved = word.dictionaryResult { result = resolved }
                    else { result = await dictionary.lookup(word.surface, lemma: word.lemma) }
                    guard let result, result.status == .found else { issues.append("No definition at \(range.location)"); continue }
                    func matches(_ entry: DictionaryResult) -> Bool {
                        golden.headwords.contains(entry.word) && entry.reading == golden.reading
                            && entry.glosses.contains { $0.definition.localizedCaseInsensitiveContains(golden.glossContains) }
                    }
                    if matches(result) { matchedPrimary += 1 }
                    else if golden.requirePrimary == false && result.alternatives.contains(where: matches) { matchedAlternative += 1 }
                    else { issues.append("Wrong meaning at \(range.location): primary \(result.word)/\(result.reading)") }
                }
                totalFailures += issues.count
                reports.append(["filename": source.filename, "pdfSHA256": hash, "page": golden.page, "surface": golden.surface,
                                "glyphTaps": ranges.count, "primaryMatches": matchedPrimary, "alternativeMatches": matchedAlternative,
                                "requiresPrimary": golden.requirePrimary, "failures": issues])
            }
        }
        let report: [String: Any] = ["scope": "Independent visually selected words, exact source ranges, readings and contextual senses", "wordCount": wordCount,
                                     "glyphTaps": totalTaps, "failures": totalFailures, "words": reports]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: output)
        print("Semantic goldens: \(wordCount) words, \(totalTaps) glyph taps, \(totalFailures) failures")
        if totalFailures > 0 { exit(1) }
    }
}
