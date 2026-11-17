import Foundation
import Testing
@testable import ManabiManga

struct DictionaryInflectionRankingTests {
    private let service = DictionaryServiceImpl.shared

    @Test(arguments: [
        ("思うー", "思う"), ("思うーー", "思う"), ("行くー", "行く"),
        ("高いー", "高い"), ("食べるー", "食べる")
    ])
    func writtenInflectingBasesSupportBoundedEmphasis(example: (String, String)) async throws {
        let result = try #require(await service.lookup(example.0, lemma: nil))
        #expect(result.word == example.1)
        let candidates = await service.lexicalCandidates(in: "𠮷" + example.0)
        let full = try #require(candidates.first {
            $0.range == NSRange(location: 2, length: example.0.utf16.count)
        })
        #expect(full.result.word == example.1)
        #expect(full.isInflected)
    }

    @Test(arguments: ["ハリー", "本ー", "東京ー", "思うーーー", "おもうー", "たかいー", "いっぱいー", "勉強ー", "ーー"])
    func writtenBaseEmphasisDoesNotShortenNamesNounsOrUnprovenKana(surface: String) async {
        #expect(await service.lookup(surface, lemma: nil) == nil)
        let candidates = await service.lexicalCandidates(in: surface)
        #expect(!candidates.contains {
            $0.range == NSRange(location: 0, length: surface.utf16.count)
        })
    }

    @Test func progressiveDerivationsRetainTheirShortestRuleCount() throws {
        let forms = JapaneseDeinflector.forms(for: "ぬれてる")
        let wet = try #require(forms.first { $0.term == "ぬれる" && $0.partsOfSpeech.contains("v1") })
        let paint = try #require(forms.first { $0.term == "ぬる" && $0.partsOfSpeech.contains("v5r") })
        #expect(wet.ruleCount == 2)
        #expect(paint.ruleCount == 3)
        #expect(forms.allSatisfy { (1...4).contains($0.ruleCount) })
    }

    @Test(arguments: [
        ("ぬれてる", "濡れる", "ぬれる", "wet", "塗る"),
        ("いらない", "いる", "いる", "need", "入る")
    ])
    func simplerMorphologyAndPreferredScriptRankAmbiguousKana(
        example: (String, String, String, String, String)
    ) async throws {
        let (surface, word, reading, meaning, alternative) = example
        let result = try #require(await service.lookup(surface, lemma: nil))
        #expect(result.word == word)
        #expect(result.reading == reading)
        #expect(result.glosses.contains { $0.definition.contains(meaning) })
        #expect(result.alternatives.contains { $0.word == alternative })

        let text = "𠮷" + surface
        let candidates = await service.lexicalCandidates(in: text)
        let full = try #require(candidates.first {
            $0.range == NSRange(location: 2, length: surface.utf16.count)
        })
        #expect(full.isInflected)
        #expect(full.result.word == word)
        #expect(full.result.reading == reading)
        #expect(full.result.glosses.contains { $0.definition.contains(meaning) })
        #expect(full.result.alternatives.contains { $0.word == alternative })
    }

    @Test(arguments: [
        ("濡れてる", "濡れる", "ぬれる", "wet"),
        ("塗れてる", "塗る", "ぬる", "paint"),
        ("要らない", "要る", "いる", "need"),
        ("入らない", "入る", "はいる", "enter")
    ])
    func explicitKanjiStillDeterminesTheMatchingRoot(example: (String, String, String, String)) async throws {
        let result = try #require(await service.lookup(example.0, lemma: nil))
        #expect(result.word == example.1)
        #expect(result.reading == example.2)
        #expect(result.glosses.contains { $0.definition.contains(example.3) })
        let candidates = await service.lexicalCandidates(in: example.0)
        let full = try #require(candidates.first {
            $0.range == NSRange(location: 0, length: example.0.utf16.count)
        })
        #expect(full.result.word == example.1)
        #expect(full.result.reading == example.2)
    }

    @Test func plainKanaExistentialKeepsItsDirectDictionaryMeaning() async throws {
        let result = try #require(await service.lookup("いる", lemma: nil))
        #expect(result.glosses.contains { $0.definition.contains("exist") })
        #expect(result.alternatives.contains { alternative in
            alternative.glosses.contains { $0.definition.contains("need") }
        })
    }
}
