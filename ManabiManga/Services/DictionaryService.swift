import Foundation
import SQLite3

protocol DictionaryService {
    func lookup(_ word: String, lemma: String?) async -> DictionaryResult?
    func lexicalCandidates(in text: String) async -> [LexicalCandidate]
}

extension DictionaryService {
    func lexicalCandidates(in text: String) async -> [LexicalCandidate] { [] }
}

struct DictionaryResult: Sendable {
    let word: String
    let reading: String
    let glosses: [Gloss]
    let source: DictionarySource
    var alternatives: [DictionaryResult] = []
    var status: DictionaryStatus = .found
    var entryID: Int? = nil
}

struct Gloss: Sendable {
    let definition: String
    let partOfSpeech: [String]
    var labels: [String] = []
    var senseID: Int? = nil
}

enum DictionarySource: Sendable { case system, local }
enum DictionaryStatus: Sendable { case found, notFound, unavailable }

/// A dictionary match for an exact UTF-16 range of the unmodified input.
/// Keep `result` with the selection: looking its lemma up again can choose a
/// different homograph and discard the grammatical check used here.
struct LexicalCandidate: Sendable {
    let range: NSRange
    let result: DictionaryResult
    let priority: Int
    let isInflected: Bool
    let isExpression: Bool
}

/// The SQLite connection, prepared statement and caches are owned by this actor.
/// Opening occurs synchronously inside the first isolated operation, so the first
/// lookup cannot race database initialization. No PDF/UI objects cross this actor.
actor DictionaryServiceImpl: DictionaryService {
    static let shared = DictionaryServiceImpl()

    private let databaseURL: URL?
    private var database: DictionaryDatabase?
    private var attemptedOpen = false
    private var terms = Set<String>()
    private var entryCache: [Int: DictionaryEntry] = [:]
    private var entryOrder: [Int] = []
    private var matchCache: [String: [ResolvedMatch]] = [:]
    private var matchOrder: [String] = []
    private var runCache: [String: [LexicalCandidate]] = [:]
    private var runOrder: [String] = []

    init(databaseURL: URL? = Bundle.main.url(forResource: "jmdict", withExtension: "db")) {
        self.databaseURL = databaseURL
    }

    func lookup(_ word: String, lemma: String?) async -> DictionaryResult? {
        let normalized = Self.normalize(word)
        guard Self.isLookupText(normalized) else { return nil }
        guard prepareDatabase() else {
            return DictionaryResult(word: word, reading: "", glosses: [], source: .local, status: .unavailable)
        }
        let deinflections = JapaneseDeinflector.forms(for: normalized)
        var matches: [ResolvedMatch] = []
        // Prefer an explicitly supplied base form only when morphology supports
        // it. This resolves した -> する without blindly trusting an unrelated lemma.
        if let lemma = lemma.map(Self.normalize), lemma != normalized,
           let form = deinflections.first(where: { $0.term == lemma }) {
            matches.append(contentsOf: resolveLexeme(lemma, requiredPOS: form.partsOfSpeech))
        }
        matches.append(contentsOf: resolveLexeme(normalized))
        for form in deinflections {
            matches.append(contentsOf: resolveLexeme(form.term, requiredPOS: form.partsOfSpeech))
        }
        // No prefix or fuzzy fallback: unknown words must stay unknown.
        return combine(matches)
    }

    func lexicalCandidates(in text: String) async -> [LexicalCandidate] {
        guard !text.isEmpty, text.count <= 160, prepareDatabase(), !Task.isCancelled else { return [] }
        if let cached = runCache[text] { return cached }
        let characters = Array(text)
        var offsets = [0]
        for character in characters { offsets.append(offsets.last! + String(character).utf16.count) }
        var candidates: [LexicalCandidate] = []
        for start in characters.indices {
            if Task.isCancelled { return [] }
            var surface = ""
            for end in start..<min(start + 24, characters.count) {
                let character = characters[end]
                guard Self.isWordCharacter(character) else { break }
                surface.append(character)
                let normalized = Self.normalize(surface)
                let range = NSRange(location: offsets[start], length: offsets[end + 1] - offsets[start])
                let exact = resolveLexeme(normalized)
                if let result = combine(exact), let first = exact.first {
                    candidates.append(LexicalCandidate(range: range, result: result,
                        priority: first.priority, isInflected: false, isExpression: first.isExpression))
                }
                // Single-character fragments provide little grammatical evidence.
                guard end > start else { continue }
                var seen = Set<String>()
                for form in JapaneseDeinflector.forms(for: normalized) {
                    let matches = resolveLexeme(form.term, requiredPOS: form.partsOfSpeech)
                    guard let result = combine(matches), let first = matches.first else { continue }
                    let identity = "\(result.entryID ?? 0):\(result.word):\(result.reading)"
                    guard seen.insert(identity).inserted else { continue }
                    candidates.append(LexicalCandidate(range: range, result: result,
                        priority: first.priority, isInflected: true, isExpression: first.isExpression))
                }
            }
        }
        // FIFO caches are intentionally bounded. The immutable term index avoids
        // thousands of failed SQL queries while exploring a text run.
        if runOrder.count >= 64 { runCache.removeValue(forKey: runOrder.removeFirst()) }
        runOrder.append(text)
        runCache[text] = candidates
        return candidates
    }

    private func prepareDatabase() -> Bool {
        if attemptedOpen { return database != nil }
        attemptedOpen = true
        guard let databaseURL, let opened = DictionaryDatabase(url: databaseURL) else { return false }
        guard let indexedTerms = opened.allTerms() else { return false }
        database = opened
        terms = indexedTerms
        return true
    }

    private func resolve(_ term: String, requiredPOS: Set<String>? = nil) -> [ResolvedMatch] {
        guard terms.contains(term), let database else { return [] }
        let cacheKey = term + "|" + (requiredPOS?.sorted().joined(separator: ",") ?? "")
        if let cached = matchCache[cacheKey] { return cached }
        var matches: [ResolvedMatch] = []
        for (id, priority, json) in database.rows(for: term) {
            let entry: DictionaryEntry
            if let cached = entryCache[id] {
                entry = cached
            } else {
                guard let decoded = try? JSONDecoder().decode(DictionaryEntry.self, from: Data(json.utf8)) else { continue }
                entry = decoded
                if entryOrder.count >= 512 { entryCache.removeValue(forKey: entryOrder.removeFirst()) }
                entryOrder.append(id)
                entryCache[id] = decoded
            }
            matches.append(contentsOf: entry.matches(term: term, priority: priority, requiredPOS: requiredPOS))
        }
        matches.sort {
            if $0.priority != $1.priority { return $0.priority > $1.priority }
            if $0.isPrimarySpelling != $1.isPrimarySpelling { return $0.isPrimarySpelling }
            if $0.readingPriority != $1.readingPriority { return $0.readingPriority > $1.readingPriority }
            if $0.result.entryID != $1.result.entryID { return ($0.result.entryID ?? 0) < ($1.result.entryID ?? 0) }
            if $0.result.word != $1.result.word { return $0.result.word < $1.result.word }
            return $0.result.reading < $1.result.reading
        }
        if matchOrder.count >= 2048 { matchCache.removeValue(forKey: matchOrder.removeFirst()) }
        matchOrder.append(cacheKey)
        matchCache[cacheKey] = matches
        return matches
    }

    private func resolveLexeme(_ term: String, requiredPOS: Set<String>? = nil) -> [ResolvedMatch] {
        let exact = resolve(term, requiredPOS: requiredPOS)
        if !exact.isEmpty { return exact }
        // JMdict stores many noun + suru verbs under the noun (勉強, 運動).
        // Accept the combined surface only when that entry explicitly has vs.
        let suru: Set<String> = ["vs", "vs-i", "vs-s"]
        guard term.hasSuffix("する"), term.count > 2,
              requiredPOS == nil || !suru.isDisjoint(with: requiredPOS!) else { return [] }
        return resolve(String(term.dropLast(2)), requiredPOS: ["vs"])
    }

    private func combine(_ matches: [ResolvedMatch]) -> DictionaryResult? {
        var seen = Set<String>()
        let distinct = matches.filter {
            let result = $0.result
            return seen.insert("\(result.entryID ?? 0):\(result.word):\(result.reading)").inserted
        }
        guard var first = distinct.first?.result else { return nil }
        first.alternatives = distinct.dropFirst().map(\.result)
        return first
    }

    private static func normalize(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCompatibilityMapping
    }

    private static func isLookupText(_ text: String) -> Bool {
        !text.isEmpty && text.count <= 160 && text.contains(where: isWordCharacter)
            && !text.contains("%") && !text.contains("_")
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy {
            CharacterSet.letters.contains($0) || CharacterSet.decimalDigits.contains($0)
                || CharacterSet.nonBaseCharacters.contains($0) || "々〆ヶー".unicodeScalars.contains($0)
        }
    }
}

private struct ResolvedMatch {
    let result: DictionaryResult
    let priority: Int
    let isExpression: Bool
    let isPrimarySpelling: Bool
    let readingPriority: Int
}

private struct DictionaryEntry: Decodable {
    struct Spelling: Decodable {
        let text: String
        let priority: Int
        let info: [String]
    }
    struct Reading: Decodable {
        let text: String
        let priority: Int
        let restrictions: [String]
        let noKanji: Bool
        let info: [String]
    }
    struct Sense: Decodable {
        let glosses: [String]
        let pos: [String]
        let restrictedKanji: [String]
        let restrictedReadings: [String]
        let labels: [String]
    }
    let id: Int
    let spellings: [Spelling]
    let readings: [Reading]
    let senses: [Sense]

    func matches(term: String, priority: Int, requiredPOS: Set<String>?) -> [ResolvedMatch] {
        let exactSpellings = spellings.filter { $0.text.precomposedStringWithCompatibilityMapping == term }
        let isSpelling = !exactSpellings.isEmpty
        var results: [ResolvedMatch] = []
        var seen = Set<String>()
        for reading in readings where isSpelling || reading.text.precomposedStringWithCompatibilityMapping == term {
            if isSpelling && reading.noKanji { continue }
            let validSpellings = (isSpelling ? exactSpellings : spellings).filter {
                !reading.noKanji && (reading.restrictions.isEmpty || reading.restrictions.contains($0.text))
            }.sorted { $0.priority > $1.priority }
            let variants: [Spelling?] = validSpellings.isEmpty ? [nil] : validSpellings.map { $0 }
            for spelling in variants {
                if isSpelling && spelling == nil { continue }
                let eligible = senses.enumerated().filter { _, sense in
                    (sense.restrictedReadings.isEmpty || sense.restrictedReadings.contains(reading.text))
                    && (sense.restrictedKanji.isEmpty || spelling.map { sense.restrictedKanji.contains($0.text) } == true)
                    && (requiredPOS == nil || !Set(sense.pos).isDisjoint(with: requiredPOS!))
                }
                guard !eligible.isEmpty else { continue }
                // Alternate spellings with identical reading/senses are one
                // result; different restricted meanings remain inspectable.
                let identity = reading.text + ":" + eligible.map { String($0.offset) }.joined(separator: ",")
                guard seen.insert(identity).inserted else { continue }
                let glosses = eligible.map { index, sense in
                    Gloss(definition: sense.glosses.joined(separator: "; "),
                          partOfSpeech: sense.pos.map(Self.displayPartOfSpeech),
                          labels: Array(Set(sense.labels + (spelling?.info ?? []) + reading.info)).sorted(),
                          senseID: index)
                }
                let prefersKana = !isSpelling && eligible.allSatisfy {
                    $0.element.labels.contains("word usually written using kana alone")
                }
                let result = DictionaryResult(word: prefersKana ? reading.text : (spelling?.text ?? reading.text),
                    reading: reading.text, glosses: glosses, source: .local, entryID: id)
                results.append(ResolvedMatch(result: result,
                    priority: isSpelling ? (spelling?.priority ?? priority) : reading.priority,
                    isExpression: eligible.allSatisfy { $0.element.pos.contains("exp") },
                    isPrimarySpelling: spelling == nil || spelling?.text == spellings.first?.text,
                    readingPriority: reading.priority))
            }
        }
        return results
    }

    private static func displayPartOfSpeech(_ code: String) -> String {
        switch code {
        case "n": return "noun"
        case "n-adv": return "adverbial noun"
        case "n-t": return "temporal noun"
        case "n-pr": return "proper noun"
        case "adj-i", "adj-ix": return "い-adjective"
        case "adj-na": return "な-adjective"
        case "adj-no": return "の-adjective"
        case "adv", "adv-to": return "adverb"
        case "v1", "v1-s": return "ichidan verb"
        case "vk": return "くる verb"
        case "vs", "vs-i", "vs-s": return "する verb"
        case "vi": return "intransitive"
        case "vt": return "transitive"
        case "exp": return "expression"
        case "prt": return "particle"
        case "int": return "interjection"
        case "conj": return "conjunction"
        case "pref": return "prefix"
        case "suf": return "suffix"
        case "ctr": return "counter"
        default: return code.hasPrefix("v5") ? "godan verb" : code
        }
    }
}

/// Only accessed from DictionaryServiceImpl; deinit closes its connection and
/// prepared statements together, avoiding non-Sendable pointer escape from actor
/// deinitialization under newer Swift concurrency checking.
private final class DictionaryDatabase {
    private var handle: OpaquePointer?
    private var lookupStatement: OpaquePointer?
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init?(url: URL) {
        guard sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            if let handle { sqlite3_close(handle) }
            handle = nil
            return nil
        }
        var versionStatement: OpaquePointer?
        defer { sqlite3_finalize(versionStatement) }
        guard sqlite3_prepare_v2(handle, "PRAGMA user_version", -1, &versionStatement, nil) == SQLITE_OK,
              sqlite3_step(versionStatement) == SQLITE_ROW,
              sqlite3_column_int(versionStatement, 0) == 2,
              sqlite3_prepare_v2(handle, "SELECT e.id, t.priority, e.data FROM terms t JOIN entries e ON e.id = t.entry_id WHERE t.term = ? ORDER BY t.priority DESC, e.id", -1, &lookupStatement, nil) == SQLITE_OK else {
            sqlite3_finalize(lookupStatement)
            lookupStatement = nil
            sqlite3_close_v2(handle)
            handle = nil
            return nil
        }
    }

    deinit {
        sqlite3_finalize(lookupStatement)
        sqlite3_close(handle)
    }

    func allTerms() -> Set<String>? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, "SELECT DISTINCT term FROM terms", -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }
        var result = Set<String>()
        var step = sqlite3_step(statement)
        while step == SQLITE_ROW {
            guard let value = sqlite3_column_text(statement, 0) else { return nil }
            result.insert(String(cString: value))
            step = sqlite3_step(statement)
        }
        return step == SQLITE_DONE && !result.isEmpty ? result : nil
    }

    func rows(for term: String) -> [(Int, Int, String)] {
        guard let statement = lookupStatement else { return [] }
        sqlite3_reset(statement)
        sqlite3_clear_bindings(statement)
        guard sqlite3_bind_text(statement, 1, term, -1, transient) == SQLITE_OK else { return [] }
        var result: [(Int, Int, String)] = []
        var step = sqlite3_step(statement)
        while step == SQLITE_ROW {
            if let json = sqlite3_column_text(statement, 2) {
                result.append((Int(sqlite3_column_int64(statement, 0)), Int(sqlite3_column_int(statement, 1)), String(cString: json)))
            }
            step = sqlite3_step(statement)
        }
        return step == SQLITE_DONE ? result : []
    }
}
