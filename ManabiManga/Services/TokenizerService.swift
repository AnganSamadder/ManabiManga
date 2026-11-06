import Foundation
import PDFKit
import NaturalLanguage
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

@MainActor
protocol TokenizerService {
    func tokenizeWord(at point: CGPoint, on page: PDFPage) async -> TokenizedWord?
    func refineSelection(_ selection: PDFSelection) async -> TokenizedWord?
}

struct TokenizedWord {
    let surface: String
    let lemma: String?
    let bounds: CGRect
    let selection: PDFSelection
    let dictionaryResult: DictionaryResult?
    /// Exact UTF-16 source ranges on the selected PDF page, including disjoint OCR glyphs.
    let sourceRanges: [NSRange]

    init(surface: String, lemma: String?, bounds: CGRect, selection: PDFSelection,
         dictionaryResult: DictionaryResult? = nil, sourceRanges: [NSRange] = []) {
        self.surface = surface
        self.lemma = lemma
        self.bounds = bounds
        self.selection = selection
        self.dictionaryResult = dictionaryResult
        self.sourceRanges = sourceRanges
    }
}

/// PDFKit objects and their geometry stay on the UI actor. Dictionary work is actor-owned.
@MainActor
final class TokenizerServiceImpl: TokenizerService {
    private struct Glyph {
        let text: String
        let range: NSRange
        let bounds: CGRect
        let fontSize: CGFloat
        var size: CGFloat { max(bounds.width, bounds.height) }
    }
    private struct Run {
        let glyphs: [Glyph]
        var text: String { glyphs.map(\.text).joined() }
    }
    private struct Segment {
        let range: NSRange
        let result: DictionaryResult?
    }
    private struct IndexedPage {
        let page: PDFPage // Retain the page so ObjectIdentifier cannot be reused while cached.
        let runs: [Run]
        let excludedBounds: [CGRect]
        var segments: [Int: [Segment]] = [:]
    }
    private enum Direction { case horizontal, vertical }

    private let dictionary: DictionaryService
    private var pages: [ObjectIdentifier: IndexedPage] = [:]
    private var recentPages: [ObjectIdentifier] = []

    init(dictionary: DictionaryService = DictionaryServiceImpl.shared) {
        self.dictionary = dictionary
    }

    func tokenizeWord(at point: CGPoint, on page: PDFPage) async -> TokenizedWord? {
        guard page.bounds(for: .cropBox).contains(point), Task.isCancelled == false else { return nil }
        let key = ObjectIdentifier(page)
        if pages[key] == nil {
            pages[key] = makeIndex(on: page)
        }
        recentPages.removeAll { $0 == key }
        recentPages.append(key)
        while recentPages.count > 6 {
            pages.removeValue(forKey: recentPages.removeFirst())
        }
        guard let index = pages[key] else { return nil }

        // Prefer actual hits, then the nearest normalized center. Equal centers prefer smaller glyphs such as ruby.
        var hits = index.runs.enumerated().flatMap { runIndex, run in
            let isJapaneseRun = Self.containsJapanese(run.text)
            return run.glyphs.enumerated().compactMap { glyphIndex, glyph -> (Int, Int, CGFloat, CGFloat, CGFloat)? in
                guard isJapaneseRun else { return nil }
                let distance = Self.distance(point, from: glyph.bounds)
                let tolerance = min(2, glyph.size * 0.12)
                guard distance <= tolerance else { return nil }
                let centerDistance = hypot(point.x - glyph.bounds.midX, point.y - glyph.bounds.midY) / max(1, glyph.size)
                return (runIndex, glyphIndex, distance, centerDistance, glyph.bounds.width * glyph.bounds.height)
            }
        }
        for bounds in index.excludedBounds where bounds.contains(point) {
            let centerDistance = hypot(point.x - bounds.midX, point.y - bounds.midY) / max(1, max(bounds.width, bounds.height))
            hits.append((-1, -1, 0, centerDistance, bounds.width * bounds.height))
        }
        guard let hit = hits.min(by: {
            if $0.2 != $1.2 { return $0.2 < $1.2 }
            if $0.3 != $1.3 { return $0.3 < $1.3 }
            return $0.4 < $1.4
        }), hit.0 >= 0 else { return nil }
        let run = index.runs[hit.0]
        let text = run.text
        let offset = run.glyphs.prefix(hit.1).reduce(0) { $0 + $1.text.utf16.count }
        let segments: [Segment]
        if let cached = index.segments[hit.0] {
            segments = cached
        } else {
            let candidates = await dictionary.lexicalCandidates(in: text)
            guard Task.isCancelled == false else { return nil }
            segments = segment(text, candidates: candidates)
            // The page may have been evicted while dictionary work was suspended.
            pages[key]?.segments[hit.0] = segments
        }
        guard let segment = segments.first(where: { NSLocationInRange(offset, $0.range) }),
              let stringRange = Range(segment.range, in: text) else { return nil }
        let surface = String(text[stringRange])
        guard Self.containsJapanese(surface) else { return nil }
        var cursor = 0
        var glyphs: [Glyph] = []
        for glyph in run.glyphs {
            if NSLocationInRange(cursor, segment.range) { glyphs.append(glyph) }
            cursor += glyph.text.utf16.count
        }
        return makeWord(surface: surface, glyphs: glyphs, on: page, result: segment.result)
    }

    func refineSelection(_ selection: PDFSelection) async -> TokenizedWord? {
        guard let page = selection.pages.first, selection.pages.count == 1 else { return nil }
        let bounds = selection.bounds(for: page)
        return await tokenizeWord(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page)
    }

    private func makeIndex(on page: PDFPage) -> IndexedPage {
        guard let text = page.string else { return IndexedPage(page: page, runs: [], excludedBounds: []) }
        let attributedText = page.attributedString
        var excludedBounds: [CGRect] = []
        var glyphs: [Glyph] = []
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: .byComposedCharacterSequences) { substring, range, _, _ in
            guard let value = substring else { return }
            if value == "\n" || value == "\r" { return }
            let sourceRange = NSRange(range, in: text)
            // Range selection and page.string share source offsets, unlike
            // characterBounds(at:) in PDFs with inserted OCR newlines.
            guard let selection = page.selection(for: sourceRange),
                  Self.normalizedSelection(selection.string ?? "") == Self.normalizedSelection(value) else { return }
            let bounds = selection.bounds(for: page)
            guard bounds.isNull == false, bounds.isInfinite == false,
                  bounds.width > 0, bounds.height > 0 else { return }
            guard value.unicodeScalars.allSatisfy({ CharacterSet.letters.contains($0) || CharacterSet.decimalDigits.contains($0) || CharacterSet.nonBaseCharacters.contains($0) || $0.value == 0x3007 || $0.value == 0x30FC || $0.value == 0xFF70 }) else {
                // Keep punctuation/space geometry for both hit testing and line boundaries.
                excludedBounds.append(bounds)
                return
            }
            var fontSize = max(bounds.width, bounds.height)
            if let attributedText, sourceRange.location < attributedText.length {
                #if canImport(UIKit)
                if let font = attributedText.attribute(.font, at: sourceRange.location, effectiveRange: nil) as? UIFont { fontSize = font.pointSize }
                #else
                if let font = attributedText.attribute(.font, at: sourceRange.location, effectiveRange: nil) as? NSFont { fontSize = font.pointSize }
                #endif
            }
            glyphs.append(Glyph(text: value, range: sourceRange, bounds: bounds, fontSize: fontSize))
        }

        // Source extraction can interleave ruby with body text. Build reading lines
        // spatially, retaining each glyph's independent source range.
        var horizontal = Array<Int?>(repeating: nil, count: glyphs.count)
        var vertical = horizontal
        for a in glyphs.indices {
            var horizontalScore = CGFloat.infinity, verticalScore = CGFloat.infinity
            for b in glyphs.indices where a != b {
                for direction in [Direction.horizontal, .vertical] {
                    guard let score = continuationScore(from: glyphs[a], to: glyphs[b], direction: direction, separators: excludedBounds) else { continue }
                    if direction == .horizontal, score < horizontalScore { horizontalScore = score; horizontal[a] = b }
                    if direction == .vertical, score < verticalScore { verticalScore = score; vertical[a] = b }
                }
            }
        }
        func chainLength(_ start: Int, _ edges: [Int?]) -> Int {
            var cursor = start, count = 0
            var seen = Set<Int>()
            while count < 6, let next = edges[cursor], seen.insert(next).inserted {
                count += 1
                cursor = next
            }
            return count
        }
        var successors = Array<Int?>(repeating: nil, count: glyphs.count)
        for i in glyphs.indices {
            let h = chainLength(i, horizontal), v = chainLength(i, vertical)
            if h == 0 { successors[i] = vertical[i] }
            else if v == 0 { successors[i] = horizontal[i] }
            else if glyphs[horizontal[i]!].range.location != glyphs[vertical[i]!].range.location {
                // Adjacent source glyphs provide stronger reading-direction evidence
                // than the number of nearby rows or columns (e.g. a short horizontal list).
                successors[i] = glyphs[horizontal[i]!].range.location < glyphs[vertical[i]!].range.location ? horizontal[i] : vertical[i]
            }
            else if h != v { successors[i] = h > v ? horizontal[i] : vertical[i] }
            else {
                let hs = continuationScore(from: glyphs[i], to: glyphs[horizontal[i]!], direction: .horizontal, separators: []) ?? .infinity
                let vs = continuationScore(from: glyphs[i], to: glyphs[vertical[i]!], direction: .vertical, separators: []) ?? .infinity
                successors[i] = hs < vs ? horizontal[i] : vertical[i]
            }
        }
        let destinations = Set(successors.compactMap { $0 })
        let starts = glyphs.indices.filter { destinations.contains($0) == false } + glyphs.indices.filter { destinations.contains($0) }
        var visited = Set<Int>()
        var runs: [Run] = []
        for start in starts where visited.contains(start) == false {
            var line: [Glyph] = []
            let edges = horizontal[start] != nil && successors[start] == horizontal[start] ? horizontal : vertical
            var cursor: Int? = start
            while let current = cursor, visited.insert(current).inserted {
                line.append(glyphs[current])
                cursor = edges[current]
                if line.count == 160 { runs.append(Run(glyphs: line)); line = [] }
            }
            if line.isEmpty == false { runs.append(Run(glyphs: line)) }
        }
        return IndexedPage(page: page, runs: runs, excludedBounds: excludedBounds)
    }

    private func continuationScore(from a: Glyph, to b: Glyph, direction: Direction, separators: [CGRect]) -> CGFloat? {
        guard b.range.location > a.range.location else { return nil }
        let scale = max(a.size, b.size)
        guard scale > 0, min(a.fontSize, b.fontSize) / max(a.fontSize, b.fontSize) >= 0.65 else { return nil }
        let dx = b.bounds.midX - a.bounds.midX
        let dy = a.bounds.midY - b.bounds.midY
        let step: CGFloat, cross: CGFloat
        switch direction {
        case .horizontal:
            step = dx; cross = abs(dy)
            guard dx > scale * 0.2, dx <= scale * 1.9, cross <= scale * 0.35,
                  b.bounds.minX - a.bounds.maxX <= scale * 0.8 else { return nil }
        case .vertical:
            step = dy; cross = abs(dx)
            guard dy > scale * 0.2, dy <= scale * 1.9, cross <= scale * 0.35,
                  a.bounds.minY - b.bounds.maxY <= scale * 0.8 else { return nil }
        }
        for rect in separators {
            let along: CGFloat, across: CGFloat
            switch direction {
            case .horizontal: along = rect.midX - a.bounds.midX; across = abs(rect.midY - a.bounds.midY)
            case .vertical: along = a.bounds.midY - rect.midY; across = abs(rect.midX - a.bounds.midX)
            }
            if along > 0, along < step, across < scale * 0.3 { return nil }
        }
        return step / scale + cross / scale * 3
    }

    private func segment(_ text: String, candidates dictionaryCandidates: [LexicalCandidate]) -> [Segment] {
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        tokenizer.setLanguage(.japanese)
        var native: [NSRange] = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            native.append(NSRange(range, in: text))
            return true
        }
        var candidates = dictionaryCandidates
        let source = text as NSString
        // Honorifics belong to the following noun in a reading run. Require a
        // native prefix boundary and a dictionary noun with kanji; do not strip
        // arbitrary kana strings in standalone dictionary lookup.
        for prefix in native where ["お", "ご"].contains(source.substring(with: prefix)) {
            for noun in dictionaryCandidates where noun.range.location == NSMaxRange(prefix) {
                let nounText = source.substring(with: noun.range)
                guard nounText.unicodeScalars.contains(where: { (0x3400...0x9FFF).contains($0.value) }),
                      noun.result.glosses.contains(where: { $0.partOfSpeech.contains("noun") }) else { continue }
                var result = noun.result
                let markedGlosses = result.glosses.map { gloss -> Gloss in
                    var marked = gloss
                    marked.labels.append("honorific form")
                    return marked
                }
                result = DictionaryResult(word: result.word, reading: result.reading, glosses: markedGlosses,
                                          source: result.source, alternatives: result.alternatives, status: result.status, entryID: result.entryID)
                candidates.append(LexicalCandidate(range: NSRange(location: prefix.location, length: prefix.length + noun.range.length),
                                                   result: result, priority: noun.priority, isInflected: true, isExpression: noun.isExpression))
            }
        }
        let length = text.utf16.count
        var boundaries = Set([0, length] + native.flatMap { [$0.location, NSMaxRange($0)] })
        let sentenceParticles: Set<String> = ["よ", "ね", "な", "さ", "ぞ", "ぜ", "わ"]
        func isSentenceParticle(_ value: String) -> Bool {
            let plain = String(value.reversed().drop(while: { $0 == "ー" }).reversed())
            return sentenceParticles.contains(plain)
        }
        func isVerb(_ candidate: LexicalCandidate) -> Bool {
            candidate.result.glosses.contains { $0.partOfSpeech.contains(where: { $0.contains("verb") }) }
        }
        // Native tokenization can put a verb ending and final particle in one
        // token (てよー). A validated verb ending may split that token before
        // the particle; retain the exact source offsets on both sides.
        for candidate in candidates where isVerb(candidate) {
            let end = NSMaxRange(candidate.range)
            if let token = native.first(where: { $0.location < end && NSMaxRange($0) > end }),
               isSentenceParticle(source.substring(with: NSRange(location: end, length: NSMaxRange(token) - end))) {
                boundaries.insert(end)
            }
        }
        var costs = Array(repeating: Double.infinity, count: length + 1)
        var paths = Array<[Segment]?>(repeating: nil, count: length + 1)
        costs[0] = 0
        paths[0] = []
        let particles: Set<String> = ["は", "が", "を", "に", "へ", "と", "で", "も", "の", "や", "ね", "よ", "か"]
        let ns = text as NSString
        for start in 0..<length where paths[start] != nil {
            var edges: [(Segment, Double)] = []
            if let fallback = native.first(where: { $0.location == start }) {
                edges.append((Segment(range: fallback, result: nil), 5 + Double(fallback.length) * 0.2))
            } else if let stringIndex = Range(NSRange(location: start, length: 0), in: text)?.lowerBound,
                      stringIndex < text.endIndex {
                let next = text.index(after: stringIndex)
                edges.append((Segment(range: NSRange(stringIndex..<next, in: text), result: nil), 7))
            }
            for candidate in candidates where candidate.range.location == start {
                let end = NSMaxRange(candidate.range)
                guard end <= length, candidate.range.length > 0,
                      boundaries.contains(start), boundaries.contains(end) else { continue }
                if candidate.isInflected {
                    let absorbsParticle = candidates.contains { shorter in
                        let shorterEnd = NSMaxRange(shorter.range)
                        guard shorter.range.location == start, shorterEnd < end, isVerb(shorter) else { return false }
                        return isSentenceParticle(ns.substring(with: NSRange(location: shorterEnd, length: end - shorterEnd)))
                    }
                    if absorbsParticle { continue }
                }
                let crossed = native.filter { $0.location > start && $0.location < end }
                let particleCrossings = crossed.filter {
                    NSMaxRange($0) < end && particles.contains(ns.substring(with: $0))
                }.count
                let visible = ns.substring(with: candidate.range)
                let hasVerbInterpretation = candidates.contains { $0.range == candidate.range && $0.isInflected }
                let kanaReadingHomograph = candidate.isInflected == false && candidate.result.word != visible
                    && visible.unicodeScalars.allSatisfy { (0x3040...0x30FF).contains($0.value) }
                    && hasVerbInterpretation
                let isAuxiliary = candidate.result.glosses.isEmpty == false && candidate.result.glosses.allSatisfy {
                    $0.partOfSpeech.contains("aux-v") || $0.partOfSpeech.contains("auxiliary verb")
                }
                let cost = 2.5 + Double(crossed.count) * 0.65
                    + Double(particleCrossings) * 3
                    + (candidate.isInflected ? 0.25 : 0)
                    + (kanaReadingHomograph ? 0.75 : 0)
                    + (candidate.isExpression ? 5 : 0)
                    + (isAuxiliary ? 1.0 : 0)
                    - min(Double(candidate.priority), 100) * 0.008
                var resolved = candidate.result
                let competing = candidates.filter { $0.range == candidate.range }.flatMap { [$0.result] + $0.result.alternatives }
                var seen: Set<String> = ["\(resolved.entryID ?? 0):\(resolved.word):\(resolved.reading)"]
                resolved.alternatives = (resolved.alternatives + competing).compactMap { entry in
                    let key = "\(entry.entryID ?? 0):\(entry.word):\(entry.reading)"
                    guard seen.insert(key).inserted else { return nil }
                    var alternative = entry
                    alternative.alternatives = []
                    return alternative
                }
                edges.append((Segment(range: candidate.range, result: resolved), max(0.5, cost)))
            }
            for (edge, cost) in edges {
                let end = NSMaxRange(edge.range)
                if costs[start] + cost < costs[end] {
                    costs[end] = costs[start] + cost
                    paths[end] = (paths[start] ?? []) + [edge]
                }
            }
        }
        return paths[length] ?? native.map { Segment(range: $0, result: nil) }
    }

    private func makeWord(surface: String, glyphs: [Glyph], on page: PDFPage, result: DictionaryResult?) -> TokenizedWord? {
        guard glyphs.isEmpty == false else { return nil }
        // Merge adjacent source ranges; preserve disjoint ranges across layout newlines.
        var ranges: [NSRange] = []
        for glyph in glyphs {
            if let previous = ranges.last, NSMaxRange(previous) == glyph.range.location {
                ranges[ranges.count - 1].length += glyph.range.length
            } else { ranges.append(glyph.range) }
        }
        var selection: PDFSelection?
        for range in ranges {
            guard let part = page.selection(for: range) else { return nil }
            if let existing = selection { existing.add(part) } else { selection = part }
        }
        guard let selection,
              Self.normalizedSelection(selection.string ?? "") == Self.normalizedSelection(surface) else { return nil }
        return TokenizedWord(surface: surface, lemma: result?.word, bounds: selection.bounds(for: page),
                             selection: selection, dictionaryResult: result, sourceRanges: ranges)
    }

    static func normalizedSelection(_ text: String) -> String {
        text.components(separatedBy: .whitespacesAndNewlines).joined().precomposedStringWithCanonicalMapping
    }

    private static func containsJapanese(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            [0x3005, 0x3006, 0x3007, 0x303B].contains(scalar.value) || (0x3040...0x30FF).contains(scalar.value) || (0x3400...0x9FFF).contains(scalar.value)
                || (0xFF66...0xFF9F).contains(scalar.value) || (0x20000...0x323AF).contains(scalar.value)
        }
    }

    private static func distance(_ point: CGPoint, from rect: CGRect) -> CGFloat {
        hypot(max(rect.minX - point.x, 0, point.x - rect.maxX), max(rect.minY - point.y, 0, point.y - rect.maxY))
    }
}
