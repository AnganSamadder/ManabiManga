import Foundation

struct WordCopyOptions: Equatable {
    struct Form: Equatable {
        let written: String
        let hiragana: String?
    }

    let exact: Form
    let dictionary: Form?

    init(surface: String, result: DictionaryResult, annotationReading: String? = nil) {
        let normalized = surface.precomposedStringWithCompatibilityMapping
        let reading = Self.hiragana(result.reading)
        let matchedForm = result.matchedForm
        var base = result.word
        var baseReading = reading
        // JMdict stores some する verbs under the noun alone.
        if let matchedForm, matchedForm == base + "する" || matchedForm == reading.map({ $0 + "する" }) {
            base += "する"
            baseReading = reading.map { $0 + "する" }
        }

        var exactReading: String?
        if Self.containsKanji(normalized) {
            exactReading = annotationReading.flatMap { Self.hiragana($0) }
            if exactReading == nil, let baseReading, result.status == .found {
                if normalized == base {
                    exactReading = baseReading
                } else if let matchedForm {
                    exactReading = Self.inflectedReading(surface: normalized, base: base, reading: baseReading)
                    if exactReading == nil, normalized == "お" + matchedForm || normalized == "ご" + matchedForm {
                        exactReading = String(normalized.prefix(1)) + baseReading
                    }
                }
            }
        }
        exact = Form(written: surface, hiragana: exactReading)

        if result.status == .found, let matchedForm, matchedForm != normalized, base != normalized {
            dictionary = Form(written: base, hiragana: Self.containsKanji(base) ? baseReading : nil)
        } else {
            dictionary = nil
        }
    }

    private static func inflectedReading(surface: String, base: String, reading: String) -> String? {
        guard let lastKanji = base.lastIndex(where: { containsKanji(String($0)) }) else { return nil }
        let writtenStem = base[...lastKanji]
        guard surface.hasPrefix(writtenStem) else { return nil }
        let surfaceEnding = String(surface.dropFirst(writtenStem.count))
        guard let kanaEnding = hiragana(surfaceEnding, allowsEmpty: true) else { return nil }
        let baseEnding = String(base.dropFirst(writtenStem.count))
        guard let kanaBaseEnding = hiragana(baseEnding, allowsEmpty: true),
              reading.hasSuffix(kanaBaseEnding) else { return nil }
        var readingStem = String(reading.dropLast(kanaBaseEnding.count))
        // 来 changes its own reading as well as the kana that follow it.
        if writtenStem.last == "来", kanaBaseEnding == "る", readingStem.hasSuffix("く") {
            switch kanaEnding.first {
            case "た", "て", "ま": readingStem = String(readingStem.dropLast()) + "き"
            case "ず", "な", "よ", "い", "ら", "さ": readingStem = String(readingStem.dropLast()) + "こ"
            case "れ", "る": break
            default: return nil
            }
        } else if (base.hasSuffix("良い") || base.hasSuffix("好い")),
                  reading.hasSuffix("いい"), let initial = kanaEnding.first, "かくけ".contains(initial) {
            // 良い and 好い can be read いい in the base form. Endings like かった
            // and く use the よ stem, including inside compounds.
            readingStem = String(readingStem.dropLast()) + "よ"
        }
        return readingStem + kanaEnding
    }

    private static func containsKanji(_ text: String) -> Bool {
        text.range(of: "\\p{Han}", options: .regularExpression) != nil
    }

    private static func hiragana(_ text: String, allowsEmpty: Bool = false) -> String? {
        let normalized = text.precomposedStringWithCompatibilityMapping
        guard allowsEmpty || !normalized.isEmpty else { return nil }
        var kana = String.UnicodeScalarView()
        for scalar in normalized.unicodeScalars {
            switch scalar.value {
            case 0x3041...0x3096, 0x3099...0x309A, 0x309D...0x309E, 0x30FC:
                kana.append(scalar)
            case 0x30A1...0x30F6, 0x30FD...0x30FE:
                kana.append(UnicodeScalar(scalar.value - 0x60)!)
            default:
                return nil
            }
        }
        return String(kana)
    }
}
