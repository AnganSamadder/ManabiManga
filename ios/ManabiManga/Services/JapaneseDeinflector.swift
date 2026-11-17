import Foundation

/// Bounded reverse-conjugation candidates. Every returned form must still match
/// a dictionary entry with one of `partsOfSpeech`; these rules are not proof that
/// a fragment is a word or that a homograph is correct in context.
enum JapaneseDeinflector {
    struct Form {
        let term: String
        let partsOfSpeech: Set<String>
        let usesIrregularParadigm: Bool
        let steps: Int
        let notes: [String]
    }

    private struct Rule {
        let suffix: String
        let replacement: String
        let input: Set<String>?
        let output: Set<String>
        let isIrregular: Bool
    }

    private static let ichidan: Set<String> = ["v1", "v1-s"]
    private static let adjective: Set<String> = ["adj-i", "adj-ix"]
    private static let suru: Set<String> = ["vs", "vs-i", "vs-s"]
    private static let kuru: Set<String> = ["vk"]

    private static let rules: [Rule] = {
        var result: [Rule] = []
        func add(_ suffix: String, _ replacement: String, _ output: Set<String>, input: Set<String>? = nil, irregular: Bool = false) {
            result.append(Rule(suffix: suffix, replacement: replacement, input: input, output: output, isIrregular: irregular))
        }
        // Spoken contractions retain a te-form intermediate and still require
        // a dictionary verb of the matching class at the end of the search.
        add("ちゃ", "て", ["te-form"])
        add("じゃ", "で", ["te-form"])
        for ending in ["う", "った", "って", "わない", "わなかった", "います", "いました"] {
            add("ちゃ" + ending, "て", ["te-form"])
            add("じゃ" + ending, "で", ["te-form"])
        }
        // Irregular forms precede generic suffixes to keep candidates predictable.
        for suffix in ["した", "して", "したら", "せず", "します", "しました", "しません", "しませんでした", "しない", "しなかった", "すれば", "しよう", "しろ", "せよ"] {
            add(suffix, "する", suru, irregular: true)
        }
        for suffix in ["される", "させる", "できる"] { add(suffix, "する", suru, input: ichidan) }
        for suffix in ["来た", "来て", "来たら", "来ず", "来ます", "来ました", "来ません", "来ませんでした", "来ない", "来なかった", "来れば", "来よう", "来い"] {
            add(suffix, "来る", kuru, irregular: true)
        }
        for suffix in ["きた", "きて", "きたら", "こず", "きます", "きました", "きません", "きませんでした", "こない", "こなかった", "くれば", "こよう", "こい"] {
            add(suffix, "くる", kuru, irregular: true)
        }
        add("こられる", "くる", kuru, input: ichidan)
        add("来られる", "来る", kuru, input: ichidan)
        add("こさせる", "くる", kuru, input: ichidan)
        add("来させる", "来る", kuru, input: ichidan)
        // 行く has a special te/past stem.
        add("行った", "行く", ["v5k-s"], irregular: true)
        add("行って", "行く", ["v5k-s"], irregular: true)
        add("行ったら", "行く", ["v5k-s"], irregular: true)
        add("いった", "いく", ["v5k-s"], irregular: true)
        add("いって", "いく", ["v5k-s"], irregular: true)
        add("いったら", "いく", ["v5k-s"], irregular: true)
        // 問う/請う retain う in their te/past forms.
        add("うた", "う", ["v5u-s"])
        add("うて", "う", ["v5u-s"])
        add("うたら", "う", ["v5u-s"])
        // Honorific -aru verbs use an i-stem (くださいます, なさいました).
        for suffix in ["います", "いました", "いません", "いませんでした", "い"] {
            add(suffix, "る", ["v5aru"])
        }
        for suffix in ["た", "て", "たら", "ず", "ます", "ました", "ません", "ませんでした", "ない", "なかった", "れば", "よう", "ろ", "よ"] {
            add(suffix, "る", ichidan)
        }
        for suffix in ["られる", "させる", "させられる"] { add(suffix, "る", ichidan, input: ichidan) }
        add("たい", "る", ichidan, input: adjective)
        // Progressive/completive forms reduce to the te-form, then to a verb.
        // Keeping this intermediate step constrained prevents arbitrary stripping.
        for suffix in ["ている", "てる", "ていた", "てた"] { add(suffix, "て", ichidan) }
        for suffix in ["でいる", "でる", "でいた", "でた"] { add(suffix, "で", ichidan) }
        let rows = [
            ("う", "わ", "い", "え", "お", "って", "った", "v5u"),
            ("く", "か", "き", "け", "こ", "いて", "いた", "v5k"),
            ("ぐ", "が", "ぎ", "げ", "ご", "いで", "いだ", "v5g"),
            ("す", "さ", "し", "せ", "そ", "して", "した", "v5s"),
            ("つ", "た", "ち", "て", "と", "って", "った", "v5t"),
            ("ぬ", "な", "に", "ね", "の", "んで", "んだ", "v5n"),
            ("ぶ", "ば", "び", "べ", "ぼ", "んで", "んだ", "v5b"),
            ("む", "ま", "み", "め", "も", "んで", "んだ", "v5m"),
            ("る", "ら", "り", "れ", "ろ", "って", "った", "v5r"),
        ]
        for (u, a, i, e, o, te, past, code) in rows {
            let types: Set<String>
            switch code {
            case "v5k": types = [code, "v5k-s"]
            case "v5r": types = [code, "v5r-i", "v5aru"]
            case "v5u": types = [code, "v5u-s"]
            default: types = [code]
            }
            // The exceptional k/u classes have their own te/past rules above.
            let pastTypes: Set<String> = (code == "v5k" || code == "v5u") ? [code] : types
            add(te, u, pastTypes)
            add(past, u, pastTypes)
            // Conditional and negative forms retain the same verb-class checks
            // as their past and negative stems, including the exceptional classes.
            add(past + "ら", u, pastTypes)
            for polite in ["ます", "ました", "ません", "ませんでした"] { add(i + polite, u, types) }
            add(a + "ない", u, types, input: adjective)
            add(a + "なかった", u, types)
            add(a + "ず", u, types)
            add(e + "ば", u, types)
            add(o + "う", u, types)
            add(e, u, types)
            add(e + "る", u, types, input: ichidan)
            add(a + "れる", u, types, input: ichidan)
            add(a + "せる", u, types, input: ichidan)
            add(i + "たい", u, types, input: adjective)
        }
        // The adverbial -ku form belongs to i-adjectives, not nouns or na-adjectives.
        for suffix in ["かった", "かったら", "く", "くて", "くない", "くなかった", "ければ"] { add(suffix, "い", adjective) }
        return result
    }()

    static func forms(for word: String) -> [Form] {
        guard word.count >= 2, word.count <= 24 else { return [] }
        var queue: [(term: String, types: Set<String>?, depth: Int, irregular: Bool, notes: [String])] = [(word, nil, 0, false, [])]
        var results: [Form] = []
        var seen = Set<String>()
        var cursor = 0
        while cursor < queue.count, results.count < 96 {
            let current = queue[cursor]
            cursor += 1
            guard current.depth < 4 else { continue }
            for rule in rules {
                if let currentTypes = current.types, let required = rule.input,
                   currentTypes.isDisjoint(with: required) { continue }
                guard current.term.hasSuffix(rule.suffix) else { continue }
                let stem = current.term.dropLast(rule.suffix.count)
                // An ending alone cannot manufacture an empty-stem ichidan word.
                if stem.isEmpty && rule.replacement == "る" { continue }
                let term = String(stem) + rule.replacement
                guard term != word, !term.isEmpty else { continue }
                let identity = term + ":" + rule.output.sorted().joined(separator: ",")
                guard seen.insert(identity).inserted else { continue }
                let irregular = current.irregular || rule.isIrregular
                var notes = current.notes
                if rule.output.contains("te-form") {
                    notes.append(rule.suffix == "ちゃ" ? "〜ちゃ is a spoken contraction of 〜ては" :
                                 rule.suffix == "じゃ" ? "〜じゃ is a spoken contraction of 〜では" :
                                 "Spoken contraction of 〜てしまう / 〜でしまう")
                }
                results.append(Form(term: term, partsOfSpeech: rule.output, usesIrregularParadigm: irregular,
                                    steps: current.depth + 1, notes: notes))
                queue.append((term, rule.output, current.depth + 1, irregular, notes))
                if results.count >= 96 { break }
            }
        }
        return results
    }
}
