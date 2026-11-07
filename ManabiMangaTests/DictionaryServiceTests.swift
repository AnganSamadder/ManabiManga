import Foundation
import SQLite3
import Testing
@testable import ManabiManga

struct DictionaryServiceTests {
    private let service = DictionaryServiceImpl.shared

    @Test func firstLookupWaitsForDatabase() async throws {
        let fresh = DictionaryServiceImpl()
        let result = try #require(await fresh.lookup("本", lemma: nil))
        #expect(result.status == .found)
        #expect(result.word == "本")
        #expect(result.reading == "ほん")
        #expect(result.glosses.first?.definition.contains("book") == true)
        #expect(result.alternatives.contains { $0.reading == "もと" })
    }

    @Test(arguments: [
        ("読んだ", "読む"), ("読んで", "読む"), ("飲みます", "飲む"),
        ("行った", "行く"), ("行って", "行く"), ("食べました", "食べる"),
        ("食べていました", "食べる"), ("食べなかった", "食べる"),
        ("勉強した", "勉強"), ("勉強して", "勉強"), ("勉強します", "勉強"),
        ("下さった", "下さる"), ("なさった", "なさる"), ("問いました", "問う"),
        ("話しました", "話す"), ("泳いだ", "泳ぐ"), ("高かった", "高い")
    ])
    func inflectionsRequireTheCorrectVerbClass(pair: (String, String)) async throws {
        let result = try #require(await service.lookup(pair.0, lemma: nil))
        #expect(result.word == pair.1)
        #expect(result.status == .found)
    }

    @Test(arguments: [
        ("見つけたら", "みつける", "to find"),
        ("すずしく", "すずしい", "cool"),
        ("鳴きやんだら", "なきやむ", "stop chirping"),
        ("ものすごく", "ものすごい", "tremendous"),
        ("なくなったら", "なくなる", "be lost"),
        ("濡らさず", "ぬらす", "to wet"),
        ("小さく", "ちいさい", "small")
    ])
    func reviewedMangaInflectionsKeepTheirFullSurface(pair: (String, String, String)) async throws {
        let result = try #require(await service.lookup(pair.0, lemma: nil))
        #expect(([result] + result.alternatives).contains {
            $0.reading == pair.1 && $0.glosses.contains { $0.definition.contains(pair.2) }
        })
        let text = "𠮷" + pair.0
        let candidates = await service.lexicalCandidates(in: text)
        let candidate = try #require(candidates.first {
            $0.range == NSRange(location: 2, length: pair.0.utf16.count)
        })
        #expect(candidate.isInflected)
        #expect((text as NSString).substring(with: candidate.range) == pair.0)
        #expect(([candidate.result] + candidate.result.alternatives).contains {
            $0.reading == pair.1 && $0.glosses.contains { $0.definition.contains(pair.2) }
        })
        // なくなる also means "to die" with a different kanji spelling.
        // The other reviewed forms have an unambiguous lexical reading here.
        if pair.0 != "なくなったら" {
            #expect(result.reading == pair.1)
            #expect(result.glosses.contains { $0.definition.contains(pair.2) })
            #expect(candidate.result.reading == pair.1)
            #expect(candidate.result.glosses.contains { $0.definition.contains(pair.2) })
        }
    }

    @Test(arguments: [
        ("したら", "する"), ("せず", "する"), ("来たら", "来る"), ("来ず", "来る"),
        ("きたら", "来る"), ("こず", "来る"), ("行ったら", "行く"),
        ("問うたら", "問う"), ("食べず", "食べる"), ("高かったら", "高い")
    ])
    func relatedConditionalAndNegativeClassesAreSupported(pair: (String, String)) async throws {
        let result = try #require(await service.lookup(pair.0, lemma: nil))
        #expect(([result] + result.alternatives).contains { $0.word == pair.1 })
    }

    @Test(arguments: ["あじさく", "帰たら", "寝らず", "読いたら", "ぬょぬょく", "ぬょぬょたら", "ぬょぬょず"])
    func newInflectionsRejectNounsWrongVerbClassesAndUnknownStems(surface: String) async {
        #expect(await service.lookup(surface, lemma: nil) == nil)
        let candidates = await service.lexicalCandidates(in: surface)
        #expect(candidates.contains { $0.range == NSRange(location: 0, length: surface.utf16.count) } == false)
    }

    @Test(arguments: ["", " ", "%", "_", "ひらが", "カタカ", "これは辞書にない造語ぬょ"])
    func unknownInputNeverReturnsAnArbitraryPrefix(word: String) async {
        #expect(await service.lookup(word, lemma: nil) == nil)
    }

    @Test(arguments: [("マンガ", "manga"), ("コンピューター", "computer"), ("奇麗", "beautiful")])
    func alternateFormsKeepTheirMeanings(pair: (String, String)) async throws {
        let result = try #require(await service.lookup(pair.0, lemma: nil))
        #expect(result.glosses.contains { $0.definition.contains(pair.1) })
    }

    @Test(arguments: [("ＣＤ", "CD"), ("Ｔシャツ", "Tシャツ"), ("ＣＧアニメ", "CGアニメ")])
    func widthNormalizationPreservesDictionaryAccess(pair: (String, String)) async throws {
        let original = try #require(await service.lookup(pair.0, lemma: nil))
        let normalized = try #require(await service.lookup(pair.1, lemma: nil))
        #expect(original.entryID == normalized.entryID)
        #expect(original.glosses.map(\.definition) == normalized.glosses.map(\.definition))
        #expect(original.status == .found)
    }

    @Test func contextualLemmaCannotBeReplacedByAnUnrelatedHomograph() async throws {
        let result = try #require(await service.lookup("した", lemma: "する"))
        #expect(result.word == "する")
        #expect(result.glosses.contains { $0.definition.contains("to do") })
    }

    @Test func competingInflectedRootsRemainInspectable() async throws {
        let went = try #require(await service.lookup("いった", lemma: nil))
        let readings = [went] + went.alternatives
        #expect(readings.contains { $0.word == "行く" })
        #expect(readings.contains { $0.word == "言う" })
        let did = try #require(await service.lookup("した", lemma: nil))
        #expect(([did] + did.alternatives).contains { $0.word == "する" })
    }

    @Test(arguments: [("いっぱい", "一杯", "一敗"), ("きらい", "嫌い", "機雷")])
    func generalVocabularyEvidenceRanksKanaHomographs(pair: (String, String, String)) async throws {
        let result = try #require(await service.lookup(pair.0, lemma: nil))
        #expect(result.word == pair.1)
        #expect(result.alternatives.contains { $0.word == pair.2 })
    }

    @Test(arguments: ["わかったー", "わかったーー", "いったー"])
    func emphaticEndingsPreserveTheFullCandidateRange(surface: String) async throws {
        let text = "𠮷" + surface
        let candidates = await service.lexicalCandidates(in: text)
        let candidate = try #require(candidates.first {
            $0.range == NSRange(location: 2, length: surface.utf16.count)
        })
        #expect((text as NSString).substring(with: candidate.range) == surface)
        #expect(candidate.result.status == .found)
        let result = try #require(await service.lookup(surface, lemma: nil))
        let meanings = [result] + result.alternatives
        if surface.hasPrefix("いった") {
            #expect(meanings.contains { $0.word == "行く" })
            #expect(meanings.contains { $0.word == "言う" })
        } else {
            #expect(meanings.contains { $0.reading == "わかる" })
        }
    }

    @Test func emphaticFallbackIsBoundedAndProtectsLexicalLongVowels() async throws {
        let coffee = try #require(await service.lookup("コーヒー", lemma: nil))
        #expect(coffee.glosses.contains { $0.definition.contains("coffee") })
        let candidates = await service.lexicalCandidates(in: "コーヒー")
        let full = try #require(candidates.first { $0.range == NSRange(location: 0, length: 4) })
        #expect(full.result.entryID == coffee.entryID)
        #expect(full.isInflected == false)
        #expect(await service.lookup("ぬょぬょー", lemma: nil) == nil)
        #expect(await service.lookup("わかったーーー", lemma: nil) == nil)
        #expect(await service.lookup("ーー", lemma: nil) == nil)
    }

    @Test func unknownLexicalLongVowelDoesNotBecomeAnUnrelatedNoun() async {
        #expect(await service.lookup("ハリー", lemma: nil) == nil)
        let candidates = await service.lexicalCandidates(in: "ハリー")
        #expect(candidates.contains { $0.range == NSRange(location: 0, length: 3) } == false)
        // A known noun underneath a final mark is not grammatical evidence.
        #expect(await service.lookup("いっぱいー", lemma: nil) == nil)
    }

    @Test func japaneseNumericMarkCanBeMatched() async throws {
        let result = try #require(await service.lookup("〇", lemma: nil))
        #expect(result.status == .found)
        let candidates = await service.lexicalCandidates(in: "〇")
        #expect(candidates.contains { $0.range == NSRange(location: 0, length: 1) })
    }

    @Test func adverbsWithAnExpressionTagAreStillLexicalWords() async throws {
        let candidates = await service.lexicalCandidates(in: "もうすぐ")
        let candidate = try #require(candidates.first { $0.range == NSRange(location: 0, length: 4) })
        #expect(candidate.isExpression == false)
        #expect(candidate.result.glosses.contains { $0.partOfSpeech.contains("adverb") })
    }

    @Test(arguments: ["には", "てよ"])
    func particleExpressionsRetainThePhrasePenalty(text: String) async throws {
        let candidates = await service.lexicalCandidates(in: text)
        let full = try #require(candidates.first { $0.range == NSRange(location: 0, length: text.utf16.count) })
        #expect(full.isExpression)
    }

    @Test func inflectedHomographsUseTheSameEvidenceAndKeepAlternatives() async throws {
        let result = try #require(await service.lookup("わかった", lemma: nil))
        #expect(result.reading == "わかる")
        #expect(result.alternatives.contains { $0.reading == "わかつ" })
        let candidates = await service.lexicalCandidates(in: "わかった")
        let full = try #require(candidates.first { $0.range == NSRange(location: 0, length: 4) })
        #expect(full.result.reading == "わかる")
        #expect(full.result.alternatives.contains { $0.reading == "わかつ" })
    }

    @Test(arguments: [("くれた", "くれる"), ("暮れた", "暮れる"), ("くれる", "くれる"), ("暮れる", "暮れる")])
    func preferredKanaSpellingRanksKanaInputWithoutOverridingKanji(pair: (String, String)) async throws {
        let result = try #require(await service.lookup(pair.0, lemma: nil))
        #expect(result.word == pair.1)
        let candidates = await service.lexicalCandidates(in: pair.0)
        let full = try #require(candidates.first { $0.range == NSRange(location: 0, length: pair.0.utf16.count) })
        #expect(full.result.word == pair.1)
        if pair.0.hasPrefix("く") {
            #expect(result.alternatives.contains { $0.word == "暮れる" })
        }
    }

    @Test func everySenseAndHomographRemainsAvailable() async throws {
        let book = try #require(await service.lookup("本", lemma: nil))
        #expect(book.glosses.count > 5)
        #expect(book.glosses.contains { $0.definition.contains("telephone calls") })
        let popularity = try #require(await service.lookup("人気", lemma: nil))
        #expect(popularity.reading == "にんき")
        #expect(popularity.alternatives.contains { $0.reading == "ひとけ" })
        let japanese = try #require(await service.lookup("日本語", lemma: nil))
        #expect(japanese.reading == "にほんご")
        #expect(japanese.alternatives.contains { $0.reading == "にっぽんご" })
    }

    @Test func grammaticalLabelsStayWithTheirSenses() async throws {
        let result = try #require(await service.lookup("とても", lemma: nil))
        #expect(result.glosses.allSatisfy { $0.partOfSpeech.contains("adverb") })
        #expect(result.glosses.allSatisfy { $0.partOfSpeech.contains("verb") == false })
        let pretty = try #require(await service.lookup("綺麗", lemma: nil))
        #expect(pretty.glosses.first?.partOfSpeech.contains("な-adjective") == true)
    }

    @Test func candidateOffsetsReferToTheOriginalUTF16Input() async throws {
        let text = "𠮷日本語を読んだ"
        let candidates = await service.lexicalCandidates(in: text)
        let japanese = try #require(candidates.first { $0.result.word == "日本語" })
        #expect(japanese.range == NSRange(location: 2, length: 3))
        let read = try #require(candidates.first {
            (text as NSString).substring(with: $0.range) == "読んだ" && $0.result.word == "読む"
        })
        #expect(read.isInflected)
        #expect(read.result.glosses.first?.definition.contains("to read") == true)
        #expect(await service.lexicalCandidates(in: String(repeating: "日", count: 161)).isEmpty)
    }

    @Test func concurrentLookupsShareSafeInitializationAndCaches() async {
        await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<24 {
                group.addTask {
                    let result = await service.lookup("漫画", lemma: nil)
                    return result?.status == .found && result?.glosses.first?.definition.contains("manga") == true
                }
            }
            for await succeeded in group { #expect(succeeded) }
        }
    }

    @Test func unavailableDatabaseIsNotReportedAsAMissingWord() async throws {
        let missing = DictionaryServiceImpl(databaseURL: URL(fileURLWithPath: "/missing-manabi-dictionary.db"))
        let result = try #require(await missing.lookup("本", lemma: nil))
        #expect(result.status == .unavailable)
        #expect(result.glosses.isEmpty)
    }

    @Test func readingAndSenseRestrictionsAreAppliedTogether() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".db")
        defer { try? FileManager.default.removeItem(at: url) }
        var db: OpaquePointer?
        #expect(sqlite3_open(url.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        let data = """
        {"id":1,"spellings":[{"text":"甲","priority":100,"info":[]},{"text":"乙","priority":100,"info":[]}],
        "readings":[{"text":"こう","priority":100,"restrictions":["甲"],"noKanji":false,"info":[]},{"text":"おつ","priority":100,"restrictions":["乙"],"noKanji":false,"info":[]}],
        "senses":[{"glosses":["alpha only"],"pos":["n"],"restrictedKanji":["甲"],"restrictedReadings":["こう"],"labels":[]},{"glosses":["beta only"],"pos":["n"],"restrictedKanji":["乙"],"restrictedReadings":["おつ"],"labels":[]}]}
        """
        #expect(sqlite3_exec(db, "PRAGMA user_version=2; CREATE TABLE entries(id INTEGER PRIMARY KEY, data TEXT); CREATE TABLE terms(term TEXT, entry_id INTEGER, priority INTEGER);", nil, nil, nil) == SQLITE_OK)
        var statement: OpaquePointer?
        #expect(sqlite3_prepare_v2(db, "INSERT INTO entries VALUES(1, ?)", -1, &statement, nil) == SQLITE_OK)
        #expect(sqlite3_bind_text(statement, 1, data, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK)
        #expect(sqlite3_step(statement) == SQLITE_DONE)
        sqlite3_finalize(statement)
        #expect(sqlite3_exec(db, "INSERT INTO terms VALUES('甲',1,100),('乙',1,100),('こう',1,100),('おつ',1,100);", nil, nil, nil) == SQLITE_OK)
        let restricted = DictionaryServiceImpl(databaseURL: url)
        let first = try #require(await restricted.lookup("甲", lemma: nil))
        #expect(first.reading == "こう")
        #expect(first.glosses.map(\.definition) == ["alpha only"])
        #expect(first.alternatives.isEmpty)
        let second = try #require(await restricted.lookup("おつ", lemma: nil))
        #expect(second.word == "乙")
        #expect(second.glosses.map(\.definition) == ["beta only"])
    }
}
