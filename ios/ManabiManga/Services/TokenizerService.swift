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
        let layoutBounds: CGRect
        let fontSize: CGFloat
        var size: CGFloat { max(bounds.width, bounds.height) }
    }
    private struct UnreadableGlyph {
        let offset: Int
        let fontSize: CGFloat?
        let survivingExtent: CGFloat?

        func blocks(fontSize reference: CGFloat) -> Bool {
            // Without font evidence, an unlocatable character may be body text.
            guard let fontSize else { return true }
            // A collapsed text matrix can underreport font size. Keep any surviving
            // geometric extent so an invalid body glyph cannot masquerade as ruby.
            return max(fontSize, survivingExtent ?? 0) >= reference * 0.65
        }
    }
    private struct Run {
        let glyphs: [Glyph]
        var lineBreaks: [Int] = []
        var text: String { glyphs.map(\.text).joined() }
    }
    private struct Segment {
        let range: NSRange
        let result: DictionaryResult?
    }
    private struct IndexedPage {
        let page: PDFPage // Retain the page so ObjectIdentifier cannot be reused while cached.
        let rotation: Int
        let cropBox: CGRect
        let runs: [Run]
        let excludedBounds: [CGRect]
        var segments: [Int: [Segment]] = [:]
    }
    private enum Direction { case right, down, left, up }

    private let dictionary: DictionaryService
    private var pages: [ObjectIdentifier: IndexedPage] = [:]
    private var recentPages: [ObjectIdentifier] = []

    init(dictionary: DictionaryService = DictionaryServiceImpl.shared) {
        self.dictionary = dictionary
    }

    func tokenizeWord(at point: CGPoint, on page: PDFPage) async -> TokenizedWord? {
        guard page.bounds(for: .cropBox).contains(point), Task.isCancelled == false else { return nil }
        let key = ObjectIdentifier(page)
        if pages[key]?.rotation != page.rotation || pages[key]?.cropBox != page.bounds(for: .cropBox) {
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
            segments = segment(text, candidates: candidates, lineBreaks: run.lineBreaks)
            // The page may have been evicted while dictionary work was suspended.
            if pages[key]?.rotation == index.rotation, pages[key]?.cropBox == index.cropBox {
                pages[key]?.segments[hit.0] = segments
            }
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
        let rotation = page.rotation
        let cropBox = page.bounds(for: .cropBox)
        // PDF selections use unrotated page coordinates. Only grouping uses the
        // displayed orientation; hit tests and highlights retain source geometry.
        let layoutTransform = CGAffineTransform(rotationAngle: -CGFloat(rotation) * .pi / 180)
        guard let text = page.string else {
            return IndexedPage(page: page, rotation: rotation, cropBox: cropBox, runs: [], excludedBounds: [])
        }
        let attributedText = page.attributedString
        var excludedBounds: [CGRect] = []
        var glyphs: [Glyph] = []
        var unreadableGlyphs: [UnreadableGlyph] = []
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: .byComposedCharacterSequences) { substring, range, _, _ in
            guard let value = substring else { return }
            if value == "\n" || value == "\r" { return }
            let sourceRange = NSRange(range, in: text)
            let isLexical = value.unicodeScalars.allSatisfy {
                CharacterSet.letters.contains($0) || CharacterSet.decimalDigits.contains($0) || CharacterSet.nonBaseCharacters.contains($0)
                    || $0.value == 0x3007 || $0.value == 0x30FC || $0.value == 0xFF70
            }
            var fontSize: CGFloat?
            if let attributedText, sourceRange.location < attributedText.length {
                #if canImport(UIKit)
                if let font = attributedText.attribute(.font, at: sourceRange.location, effectiveRange: nil) as? UIFont { fontSize = font.pointSize }
                #else
                if let font = attributedText.attribute(.font, at: sourceRange.location, effectiveRange: nil) as? NSFont { fontSize = font.pointSize }
                #endif
            }
            // Range selection and page.string share source offsets, unlike
            // characterBounds(at:) in PDFs with inserted OCR newlines.
            guard let selection = page.selection(for: sourceRange),
                  Self.normalizedSelection(selection.string ?? "") == Self.normalizedSelection(value) else {
                if isLexical { unreadableGlyphs.append(UnreadableGlyph(offset: sourceRange.location, fontSize: fontSize, survivingExtent: nil)) }
                return
            }
            let bounds = selection.bounds(for: page)
            guard bounds.isNull == false, bounds.isInfinite == false,
                  bounds.width > 0, bounds.height > 0 else {
                if isLexical {
                    let extent = bounds.width.isFinite && bounds.height.isFinite ? max(bounds.width, bounds.height) : nil
                    unreadableGlyphs.append(UnreadableGlyph(offset: sourceRange.location, fontSize: fontSize, survivingExtent: extent))
                }
                return
            }
            guard isLexical else {
                // Keep punctuation/space geometry for both hit testing and line boundaries.
                excludedBounds.append(bounds)
                return
            }
            glyphs.append(Glyph(text: value, range: sourceRange, bounds: bounds, layoutBounds: bounds.applying(layoutTransform), fontSize: fontSize ?? max(bounds.width, bounds.height)))
        }

        // Source extraction can interleave ruby with body text. Build reading lines
        // spatially, retaining each glyph's independent source range.
        let separators = excludedBounds.map { $0.applying(layoutTransform) }
        // A rotated page may contain either upright or sideways source text.
        // Keep each run in one directed axis rather than reversing midway.
        let directions: [Direction] = [.right, .down, .left, .up]
        var edges = directions.map { _ in Array<Int?>(repeating: nil, count: glyphs.count) }
        for a in glyphs.indices {
            var scores = directions.map { _ in CGFloat.infinity }
            var nextUnreadableByFont: [CGFloat: Int] = [:]
            for b in glyphs.indices where a != b {
                // Missing lexical geometry is a source boundary, not permission
                // to invent a word by joining the characters on either side.
                let referenceFont = min(glyphs[a].fontSize, glyphs[b].fontSize)
                let nextUnreadable: Int
                if let cached = nextUnreadableByFont[referenceFont] { nextUnreadable = cached }
                else {
                    nextUnreadable = unreadableGlyphs.first {
                        $0.offset >= NSMaxRange(glyphs[a].range) && $0.blocks(fontSize: referenceFont)
                    }?.offset ?? Int.max
                    nextUnreadableByFont[referenceFont] = nextUnreadable
                }
                if nextUnreadable < glyphs[b].range.location { continue }
                for d in directions.indices {
                    guard let score = continuationScore(from: glyphs[a], to: glyphs[b], direction: directions[d], separators: separators),
                          score < scores[d] else { continue }
                    scores[d] = score
                    edges[d][a] = b
                }
            }
        }
        func chainLength(_ start: Int, _ successors: [Int?]) -> Int {
            var cursor = start, count = 0
            while count < 6, let next = successors[cursor] {
                count += 1
                cursor = next
            }
            return count
        }
        var successors = Array<Int?>(repeating: nil, count: glyphs.count)
        var chosenDirections = Array<Int?>(repeating: nil, count: glyphs.count)
        for i in glyphs.indices {
            let available = directions.indices.filter { edges[$0][i] != nil }
            let chosen = available.min { a, b in
                let nextA = edges[a][i]!, nextB = edges[b][i]!
                // Adjacent source glyphs provide stronger reading-direction evidence
                // than the number of nearby rows or columns (e.g. a short horizontal list).
                if glyphs[nextA].range.location != glyphs[nextB].range.location {
                    return glyphs[nextA].range.location < glyphs[nextB].range.location
                }
                let lengthA = chainLength(i, edges[a]), lengthB = chainLength(i, edges[b])
                if lengthA != lengthB { return lengthA > lengthB }
                let scoreA = continuationScore(from: glyphs[i], to: glyphs[nextA], direction: directions[a], separators: []) ?? .infinity
                let scoreB = continuationScore(from: glyphs[i], to: glyphs[nextB], direction: directions[b], separators: []) ?? .infinity
                return scoreA < scoreB
            }
            chosenDirections[i] = chosen
            successors[i] = chosen.flatMap { edges[$0][i] }
        }
        let destinations = Set(successors.compactMap { $0 })
        let starts = glyphs.indices.filter { destinations.contains($0) == false } + glyphs.indices.filter { destinations.contains($0) }
        var visited = Set<Int>()
        var runs: [Run] = []
        for start in starts where visited.contains(start) == false {
            var line: [Glyph] = []
            let lineEdges = chosenDirections[start].map { edges[$0] }
            var cursor: Int? = start
            while let current = cursor, visited.insert(current).inserted {
                line.append(glyphs[current])
                cursor = lineEdges?[current]
                if line.count == 160 { runs.append(Run(glyphs: line)); line = [] }
            }
            if line.isEmpty == false { runs.append(Run(glyphs: line)) }
        }
        return IndexedPage(page: page, rotation: rotation, cropBox: cropBox,
                           runs: joinVerticalColumns(runs, separators: separators), excludedBounds: excludedBounds)
    }

    /// Adjacent vertical columns can wrap in the middle of a word. Geometry,
    /// rather than extraction offsets, establishes their right-to-left order.
    private func joinVerticalColumns(_ runs: [Run], separators: [CGRect]) -> [Run] {
        func isVertical(_ run: Run) -> Bool {
            guard let first = run.glyphs.first, let last = run.glyphs.last, run.glyphs.count >= 2 else { return false }
            return first.layoutBounds.midY - last.layoutBounds.midY > first.size
                && abs(first.layoutBounds.midX - last.layoutBounds.midX) < first.size * 0.4
        }
        var next: [Int: Int] = [:]
        for i in runs.indices where isVertical(runs[i]) {
            let a = runs[i].glyphs[0]
            let eligible = runs.indices.filter { j in
                guard i != j, isVertical(runs[j]) else { return false }
                let b = runs[j].glyphs[0]
                let scale = max(a.size, b.size)
                let dx = a.layoutBounds.midX - b.layoutBounds.midX
                guard dx >= scale * 0.85, dx <= scale * 2.1,
                      abs(a.layoutBounds.maxY - b.layoutBounds.maxY) < scale * 0.8,
                      min(a.fontSize, b.fontSize) / max(a.fontSize, b.fontSize) > 0.8 else { return false }
                // A sentence terminator at the bottom closes this reading run.
                let end = runs[i].glyphs.last!.layoutBounds
                return !separators.contains { rect in
                    abs(rect.midX - end.midX) < scale * 0.4
                        && rect.midY < end.midY && end.midY - rect.midY < scale * 1.5
                }
            }
            next[i] = eligible.min { runs[$0].glyphs[0].layoutBounds.midX > runs[$1].glyphs[0].layoutBounds.midX }
        }
        let destinations = Set(next.values)
        let starts = runs.indices.filter { !destinations.contains($0) } + runs.indices.filter { destinations.contains($0) }
        var visited = Set<Int>(), result: [Run] = []
        for start in starts where !visited.contains(start) {
            var glyphs: [Glyph] = [], breaks: [Int] = [], cursor: Int? = start
            while let current = cursor, !visited.contains(current) {
                if glyphs.count + runs[current].glyphs.count > 160 { break }
                visited.insert(current)
                if !glyphs.isEmpty { breaks.append(glyphs.reduce(0) { $0 + $1.text.utf16.count }) }
                glyphs.append(contentsOf: runs[current].glyphs)
                cursor = next[current]
            }
            if !glyphs.isEmpty { result.append(Run(glyphs: glyphs, lineBreaks: breaks)) }
        }
        return result
    }

    private func continuationScore(from a: Glyph, to b: Glyph, direction: Direction, separators: [CGRect]) -> CGFloat? {
        guard b.range.location > a.range.location else { return nil }
        let scale = max(a.size, b.size)
        guard scale > 0, min(a.fontSize, b.fontSize) / max(a.fontSize, b.fontSize) >= 0.65 else { return nil }
        let aBounds = a.layoutBounds, bBounds = b.layoutBounds
        let dx = bBounds.midX - aBounds.midX
        let dy = aBounds.midY - bBounds.midY
        let step: CGFloat, cross: CGFloat, gap: CGFloat
        switch direction {
        case .right: step = dx; cross = abs(dy); gap = bBounds.minX - aBounds.maxX
        case .left: step = -dx; cross = abs(dy); gap = aBounds.minX - bBounds.maxX
        case .down: step = dy; cross = abs(dx); gap = aBounds.minY - bBounds.maxY
        case .up: step = -dy; cross = abs(dx); gap = bBounds.minY - aBounds.maxY
        }
        guard step > scale * 0.2, step <= scale * 1.9, cross <= scale * 0.35,
              gap <= scale * 0.8 else { return nil }
        for rect in separators {
            let along: CGFloat, across: CGFloat
            switch direction {
            case .right: along = rect.midX - aBounds.midX; across = abs(rect.midY - aBounds.midY)
            case .left: along = aBounds.midX - rect.midX; across = abs(rect.midY - aBounds.midY)
            case .down: along = aBounds.midY - rect.midY; across = abs(rect.midX - aBounds.midX)
            case .up: along = rect.midY - aBounds.midY; across = abs(rect.midX - aBounds.midX)
            }
            if along > 0, along < step, across < scale * 0.3 { return nil }
        }
        return step / scale + cross / scale * 3
    }

    private func segment(_ text: String, candidates dictionaryCandidates: [LexicalCandidate], lineBreaks: [Int]) -> [Segment] {
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.setLanguage(.japanese)
        var native: [NSRange] = []
        let source = text as NSString
        let cuts = [0] + lineBreaks + [source.length]
        // Preserve each column's native word boundaries. Concatenating columns
        // before native tokenization can manufacture new kana homographs.
        for (start, end) in zip(cuts, cuts.dropFirst()) {
            let column = source.substring(with: NSRange(location: start, length: end - start))
            tokenizer.string = column
            tokenizer.enumerateTokens(in: column.startIndex..<column.endIndex) { range, _ in
                let local = NSRange(range, in: column)
                native.append(NSRange(location: start + local.location, length: local.length))
                return true
            }
        }
        var candidates = dictionaryCandidates
        // Honorifics belong to the following noun in a reading run. Require a
        // native prefix boundary and a dictionary noun with kanji evidence. A
        // kana reading such as はなみ needs at least two characters; do not strip
        // arbitrary kana strings in standalone dictionary lookup.
        for prefix in native where ["お", "ご"].contains(source.substring(with: prefix)) {
            for noun in dictionaryCandidates where noun.range.location == NSMaxRange(prefix) {
                let nounText = source.substring(with: noun.range)
                let hasWrittenKanji = nounText.unicodeScalars.contains { (0x3400...0x9FFF).contains($0.value) }
                let hasKanjiHeadword = nounText.count >= 2 && noun.result.word.unicodeScalars.contains { (0x3400...0x9FFF).contains($0.value) }
                guard hasWrittenKanji || hasKanjiHeadword,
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
        func isIAdjective(_ candidate: LexicalCandidate) -> Bool {
            candidate.result.glosses.contains { $0.partOfSpeech.contains("い-adjective") }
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
                let visible = ns.substring(with: candidate.range)
                let grammarExpression = ["かもしれない", "かも知れない", "かもしれません"].contains(visible)
                let nativePrefix = native.first(where: { $0.location == start })
                let beginsWithParticle = nativePrefix.map {
                    particles.contains(ns.substring(with: $0)) || ["から", "かも"].contains(ns.substring(with: $0))
                } ?? false
                let crossedBreaks = lineBreaks.filter { $0 > start && $0 < end }
                if !crossedBreaks.isEmpty {
                    // A physical wrap needs stronger evidence than a shared
                    // reading. Never invent チャンジャ from ちゃん + じゃ.
                    guard !candidate.isScriptFallback else { continue }
                    // Exact kana spelling alone cannot justify swallowing a
                    // standalone particle: 他には / ないかな is not はないか.
                    if beginsWithParticle && !grammarExpression { continue }
                    if candidate.isInflected {
                        // Ending-only joins offer little evidence: から + きました
                        // can otherwise be reverse-conjugated into 辛い (spicy).
                        // Require lexical stem characters on both sides of a wrap.
                        let sharedPrefix = [candidate.result.word, candidate.result.reading].map { root in
                            zip(visible, root).prefix(while: { $0 == $1 }).reduce(0) { $0 + String($1.0).utf16.count }
                        }.max() ?? 0
                        guard crossedBreaks.allSatisfy({ $0 - start < sharedPrefix }) else { continue }
                    } else if candidate.result.word != visible { continue }
                }
                if candidate.isScriptFallback,
                   let prefix = native.first(where: { $0.location == start }), NSMaxRange(prefix) < end,
                   candidates.contains(where: { $0.range == prefix && !$0.isScriptFallback
                       && ([$0.result] + $0.result.alternatives).contains(where: { $0.glosses.contains { $0.partOfSpeech.contains("interjection") } }) }),
                   candidates.contains(where: { $0.range.location == NSMaxRange(prefix) && NSMaxRange($0.range) == end
                       && !$0.isScriptFallback && !$0.isInflected && $0.range.length >= 2 }) {
                    // あ + うち are independently valid native words. A script
                    // conversion must not merge them into アウチ ("ouch").
                    continue
                }
                // Reverse conjugation and adjective reading matches must preserve
                // an independently recognized particle plus following predicate.
                // 今日 + は + いい must not become 廃位 (はいい).
                if !grammarExpression,
                   candidate.isInflected || (!candidate.isScriptFallback && candidate.result.word != visible),
                   beginsWithParticle, let prefix = nativePrefix,
                   candidates.contains(where: { $0.range.location == NSMaxRange(prefix)
                       && NSMaxRange($0.range) == end && !$0.isScriptFallback
                       && (candidate.isInflected ? isVerb($0) : isIAdjective($0)) }) { continue }
                // Reading-only nouns must not consume a final native particle
                // after a known word: ない + か is not 内科 (ないか).
                // This does not strip verb endings or exact native spellings.
                if !candidate.isInflected, !candidate.isScriptFallback,
                   candidate.result.word != visible,
                   let suffix = native.first(where: { NSMaxRange($0) == end && $0.location > start }),
                   particles.contains(ns.substring(with: suffix)),
                   candidates.contains(where: { $0.range.location == start
                       && NSMaxRange($0.range) == suffix.location && $0.range.length >= 2
                       && !$0.isScriptFallback && isIAdjective($0) }) { continue }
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
                // In a longer sentence 今日 + は is a date and topic marker.
                // The standalone greeting remains available for 今日は alone.
                if visible == "今日は", text != visible, candidate.result.reading == "こんにちは" { continue }
                let hasVerbInterpretation = candidates.contains { $0.range == candidate.range && $0.isInflected }
                let kanaReadingHomograph = candidate.isInflected == false && candidate.result.word != visible
                    && visible.unicodeScalars.allSatisfy { (0x3040...0x30FF).contains($0.value) }
                    && hasVerbInterpretation
                let isAuxiliary = candidate.result.glosses.isEmpty == false && candidate.result.glosses.allSatisfy {
                    $0.partOfSpeech.contains("aux-v") || $0.partOfSpeech.contains("auxiliary verb")
                }
                let cost = 2.5 + Double(crossed.count) * 0.65
                    + (grammarExpression ? 0 : Double(particleCrossings) * 3)
                    + (candidate.isInflected ? 0.25 : 0)
                    + (kanaReadingHomograph ? 0.75 : 0)
                    + (candidate.isExpression && !grammarExpression ? 5 : 0)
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
                // A native grammar boundary is evidence for a particle or
                // determiner, not an unrelated noun sharing its kana reading.
                let preferredPOS: String?
                if native.contains(candidate.range), particles.contains(visible) || ["から", "かも", "ぞ", "ぜ"].contains(visible) {
                    preferredPOS = "particle"
                } else if ["この", "その", "あの", "どの"].contains(visible), end < length {
                    preferredPOS = "adj-pn"
                } else if ["これ", "それ", "あれ", "どれ", "ここ", "そこ", "あそこ", "どこ"].contains(visible), native.contains(candidate.range) {
                    preferredPOS = "pn"
                } else if ["あ", "はい", "うん", "ううん", "いいえ", "ええ"].contains(visible), native.contains(candidate.range) {
                    preferredPOS = "interjection"
                } else if ["きのう", "きょう", "あした"].contains(visible), native.contains(candidate.range) {
                    preferredPOS = "adverb"
                } else if visible == "人", native.contains(candidate.range) {
                    preferredPOS = "noun"
                } else { preferredPOS = nil }
                if let preferredPOS, let preferred = ([resolved] + resolved.alternatives).first(where: { entry in
                    entry.glosses.contains { $0.partOfSpeech.contains(preferredPOS) }
                }), preferred.entryID != resolved.entryID {
                    let alternatives = [resolved] + resolved.alternatives.filter { $0.entryID != preferred.entryID }
                    resolved = preferred
                    resolved.alternatives = alternatives.map { entry in
                        var result = entry; result.alternatives = []; return result
                    }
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
        // PDFKit sorts combined selections in extraction order. Wrapped manga
        // columns may have the opposite order; sourceRanges preserve reading order.
        guard let selection, let source = page.string as NSString?,
              Self.normalizedSelection(ranges.map { source.substring(with: $0) }.joined()) == Self.normalizedSelection(surface),
              Self.normalizedSelection(selection.string ?? "") == Self.normalizedSelection(
                ranges.sorted { $0.location < $1.location }.map { source.substring(with: $0) }.joined()
              ) else { return nil }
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
