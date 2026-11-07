import Foundation
import Testing
@testable import ManabiManga

struct DictionaryKanaScriptTests {
    private let service = DictionaryServiceImpl.shared

    @Test(arguments: [
        ("らじお", "ラジオ", "radio"),
        ("ろぼっと", "ロボット", "robot"),
        ("こーひー", "コーヒー", "coffee")
    ])
    func hiraganaLoanwordsResolveTheCompleteKatakanaEntry(pair: (String, String, String)) async throws {
        let expected = try #require(await service.lookup(pair.1, lemma: nil))
        let result = try #require(await service.lookup(pair.0, lemma: nil))
        #expect(result.entryID == expected.entryID)
        #expect(result.reading == pair.1)
        #expect(result.glosses.contains { $0.definition.contains(pair.2) })
        let text = "𠮷「" + pair.0 + "」"
        let candidates = await service.lexicalCandidates(in: text)
        let full = try #require(candidates.first {
            $0.range == NSRange(location: 3, length: pair.0.utf16.count)
        })
        #expect((text as NSString).substring(with: full.range) == pair.0)
        #expect(full.isInflected == false)
        #expect(full.result.entryID == expected.entryID)
        #expect(full.result.reading == expected.reading)
        #expect(full.result.glosses.map(\.definition) == expected.glosses.map(\.definition))
    }

    @Test func exactHiraganaHomographsKeepPrecedence() async throws {
        let result = try #require(await service.lookup("あい", lemma: nil))
        #expect(result.word == "愛")
        let katakana = try #require(await service.lookup("アイ", lemma: nil))
        let katakanaIDs = Set(([katakana] + katakana.alternatives).filter {
            $0.glosses.contains { $0.definition == "eye" }
        }.compactMap(\.entryID))
        #expect(katakanaIDs.isEmpty == false)
        #expect(([result] + result.alternatives).contains { katakanaIDs.contains($0.entryID ?? 0) } == false)
        let candidates = await service.lexicalCandidates(in: "あい")
        let full = candidates.filter { $0.range == NSRange(location: 0, length: 2) }
        #expect(full.contains { katakanaIDs.contains($0.result.entryID ?? 0) } == false)
    }

    @Test(arguments: ["かった", "かったー"])
    func validatedInflectionKeepsItsMeaning(surface: String) async throws {
        let result = try #require(await service.lookup(surface, lemma: nil))
        #expect(([result] + result.alternatives).contains { $0.word == "買う" })
        // カッター is a real dictionary word, but the grammatical original wins.
        #expect(([result] + result.alternatives).contains { $0.reading == "カッター" } == false)
        let candidates = await service.lexicalCandidates(in: surface)
        let full = try #require(candidates.first { $0.range == NSRange(location: 0, length: surface.utf16.count) })
        #expect(full.isInflected)
        #expect(([full.result] + full.result.alternatives).contains { $0.word == "買う" })
    }

    @Test(arguments: ["はりー", "ハリー", "らじおー", "らじおぬょ", "ろぼっ", "ぬょぬょ", "らジお", "ーー"])
    func scriptFallbackDoesNotStripOrGuessUnknownWords(surface: String) async {
        #expect(await service.lookup(surface, lemma: nil) == nil)
        let candidates = await service.lexicalCandidates(in: surface)
        #expect(candidates.contains { $0.range == NSRange(location: 0, length: surface.utf16.count) } == false)
    }

    @Test func elongatedNativeAdverbDoesNotBecomeAnUnrelatedLoanword() async throws {
        let native = try #require(await service.lookup("よく", lemma: nil))
        #expect(([native] + native.alternatives).contains {
            $0.glosses.contains { $0.definition.contains("well") && $0.partOfSpeech.contains("adverb") }
        })
        let loanword = try #require(await service.lookup("ヨーク", lemma: nil))
        #expect(loanword.glosses.contains { $0.definition == "yoke" })
        // The script alias alone cannot distinguish emphatic よく from ヨーク.
        #expect(await service.lookup("よーく", lemma: nil) == nil)
        let candidates = await service.lexicalCandidates(in: "よーく")
        #expect(candidates.contains { $0.range == NSRange(location: 0, length: 3) } == false)
    }

    @Test func singleKanaDoesNotAcquireKatakanaMeanings() async throws {
        let result = try #require(await service.lookup("ぱ", lemma: nil))
        let katakana = try #require(await service.lookup("パ", lemma: nil))
        let katakanaIDs = Set(([katakana] + katakana.alternatives).compactMap(\.entryID))
        #expect(([result] + result.alternatives).contains { katakanaIDs.contains($0.entryID ?? 0) } == false)
    }
}
