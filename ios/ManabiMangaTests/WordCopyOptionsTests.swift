import Testing
@testable import ManabiManga

struct WordCopyOptionsTests {
    @Test(arguments: [
        ("学校", "がっこう", nil, nil),
        ("こんにちは", nil, nil, nil),
        ("食べた", "たべた", "食べる", "たべる"),
        ("追いかけて", "おいかけて", "追いかける", "おいかける"),
        ("違った", "ちがった", "違う", "ちがう"),
        ("来ました", "きました", "来る", "くる"),
        ("来なかった", "こなかった", "来る", "くる"),
        ("来れば", "くれば", "来る", "くる"),
        ("交換した", "こうかんした", "交換する", "こうかんする"),
        ("交換する", "こうかんする", nil, nil),
        ("思うー", "おもうー", "思う", "おもう"),
        ("格好良かった", "かっこよかった", "格好良い", "かっこいい"),
        ("格好良くない", "かっこよくない", "格好良い", "かっこいい"),
        ("格好良ければ", "かっこよければ", "格好良い", "かっこいい"),
        ("格好良いー", "かっこいいー", "格好良い", "かっこいい"),
        ("気持ち好く", "きもちよく", "気持ち好い", "きもちいい"),
        ("可愛かった", "かわいかった", "可愛い", "かわいい"),
        ("しませんでした", nil, "する", nil)
    ] as [(String, String?, String?, String?)])
    func copiesWrittenAndDictionaryForms(example: (String, String?, String?, String?)) async throws {
        let (surface, exactReading, base, baseReading) = example
        let definition = try #require(await DictionaryServiceImpl.shared.lookup(surface, lemma: nil))
        let options = WordCopyOptions(surface: surface, result: definition)

        #expect(options.exact.written == surface)
        #expect(options.exact.hiragana == exactReading)
        #expect(options.dictionary?.written == base)
        #expect(options.dictionary?.hiragana == baseReading)
    }

    @Test(arguments: [("来た", "来る", "きた"), ("きた", "くる", nil)] as [(String, String, String?)])
    func copiesTheContextualVerbInsteadOfAHomograph(example: (String, String, String?)) async throws {
        let (surface, lemma, reading) = example
        let definition = try #require(await DictionaryServiceImpl.shared.lookup(surface, lemma: lemma))
        let options = WordCopyOptions(surface: surface, result: definition)
        #expect(options.exact.written == surface)
        #expect(options.exact.hiragana == reading)
        #expect(options.dictionary?.written == "来る")
        #expect(options.dictionary?.hiragana == "くる")
    }

    @Test func incompleteLookupsOnlyOfferReadingsBackedByPrintedRuby() {
        let unknown = DictionaryResult(word: "恵那", reading: "", glosses: [], source: .local, status: .likelyName)
        let withoutRuby = WordCopyOptions(surface: "恵那", result: unknown)
        #expect(withoutRuby.exact.written == "恵那")
        #expect(withoutRuby.exact.hiragana == nil)
        #expect(withoutRuby.dictionary == nil)

        let withRuby = WordCopyOptions(surface: "恵那", result: unknown, annotationReading: "エナ")
        #expect(withRuby.exact.hiragana == "えな")
        #expect(withRuby.dictionary == nil)
    }
}
