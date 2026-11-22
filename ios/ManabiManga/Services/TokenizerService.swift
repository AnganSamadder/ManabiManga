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
    /// Visual fragments including associated furigana, separate from lexical source ranges.
    let highlightBounds: [CGRect]
    let annotationReading: String?
    let context: String?
    /// Ruby is tappable but is not part of the dictionary surface.
    let annotationSourceRanges: [NSRange]
    let annotationBounds: [CGRect]

    init(surface: String, lemma: String?, bounds: CGRect, selection: PDFSelection,
         dictionaryResult: DictionaryResult? = nil, sourceRanges: [NSRange] = [],
         highlightBounds: [CGRect]? = nil, annotationReading: String? = nil, context: String? = nil,
         annotationSourceRanges: [NSRange] = [], annotationBounds: [CGRect] = []) {
        self.surface = surface
        self.lemma = lemma
        self.bounds = bounds
        self.selection = selection
        self.dictionaryResult = dictionaryResult
        self.sourceRanges = sourceRanges
        self.highlightBounds = highlightBounds ?? [bounds]
        self.annotationReading = annotationReading
        self.context = context
        self.annotationSourceRanges = annotationSourceRanges
        self.annotationBounds = annotationBounds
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
        var annotations: [Glyph] = []
        var lineID = 0
        var sourceDirection = Direction.right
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
        var glyphs: [Glyph]
        var context: String? = nil
        var lineBreaks: [Int] = []
        var hardBoundaries: [Int] = []
        var trailingPunctuation = ""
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
        var ink: PageInk? = nil
        var segments: [Int: [Segment]] = [:]
        var words: [Int: [NSRange: TokenizedWord]] = [:]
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
                let targets = ([glyph.bounds] + glyph.annotations.map(\.bounds)).compactMap { rect -> (CGFloat, CGFloat, CGFloat)? in
                    let size = max(rect.width, rect.height)
                    let distance = Self.distance(point, from: rect)
                    guard distance <= min(2, size * 0.12) else { return nil }
                    let center = hypot(point.x - rect.midX, point.y - rect.midY) / max(1, size)
                    return (distance, center, rect.width * rect.height)
                }
                guard let target = targets.min(by: {
                    $0.0 == $1.0 ? ($0.1 == $1.1 ? $0.2 < $1.2 : $0.1 < $1.1) : $0.0 < $1.0
                }) else { return nil }
                // Compare ruby at its own center, not at the distant body
                // center, when a punctuation box overlaps the annotation.
                return (runIndex, glyphIndex, target.0, target.1, target.2)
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
            segments = segment(text, candidates: candidates, lineBreaks: run.lineBreaks, hardBoundaries: run.hardBoundaries)

            // The page may have been evicted while dictionary work was suspended.
            if pages[key]?.rotation == index.rotation, pages[key]?.cropBox == index.cropBox {
                pages[key]?.segments[hit.0] = segments
            }
        }
        guard let segment = segments.first(where: { NSLocationInRange(offset, $0.range) }),
              let stringRange = Range(segment.range, in: text) else { return nil }
        if let cached = index.words[hit.0]?[segment.range] { return cached }
        let surface = String(text[stringRange])
        guard Self.containsJapanese(surface) else { return nil }
        var cursor = 0
        var glyphs: [Glyph] = []
        for glyph in run.glyphs {
            if NSLocationInRange(cursor, segment.range) { glyphs.append(glyph) }
            cursor += glyph.text.utf16.count
        }
        let word = makeWord(surface: surface, glyphs: glyphs, on: page, result: segment.result, context: run.context ?? text, ink: index.ink)
        if let word, pages[key]?.rotation == index.rotation, pages[key]?.cropBox == index.cropBox {
            pages[key]?.words[hit.0, default: [:]][segment.range] = word
        }
        return word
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
        var delimiters: [Glyph] = []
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
                if !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    delimiters.append(Glyph(text: value, range: sourceRange, bounds: bounds, layoutBounds: bounds.applying(layoutTransform), fontSize: fontSize ?? max(bounds.width, bounds.height)))
                }
                return
            }
            glyphs.append(Glyph(text: value, range: sourceRange, bounds: bounds, layoutBounds: bounds.applying(layoutTransform), fontSize: fontSize ?? max(bounds.width, bounds.height)))
        }

        // Source extraction can interleave ruby with body text. Build reading lines
        // spatially, retaining each glyph's independent source range.
        // PDFKit may insert source spaces between individually drawn Japanese
        // glyphs. Only printed punctuation interrupts a spatial reading line.
        let separators = delimiters.map(\.layoutBounds)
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
            let scores = Dictionary(uniqueKeysWithValues: available.map { direction in
                (direction, continuationScore(from: glyphs[i], to: glyphs[edges[direction][i]!], direction: directions[direction], separators: []) ?? .infinity)
            })
            let closestScore = scores.values.min() ?? .infinity
            // Create a fixed shortlist before comparing source order. Pairwise
            // tolerance inside a comparator can produce contradictory rankings.
            let aligned = available.filter { scores[$0, default: .infinity] <= closestScore + 0.12 }
            let chosen = aligned.min { a, b in
                let nextA = edges[a][i]!, nextB = edges[b][i]!
                // OCR may store neighboring columns in row-major order. A
                // substantially tighter aligned step beats that extraction order.
                // Source order still resolves geometrically ambiguous grids.
                if glyphs[nextA].range.location != glyphs[nextB].range.location {
                    return glyphs[nextA].range.location < glyphs[nextB].range.location
                }
                let lengthA = chainLength(i, edges[a]), lengthB = chainLength(i, edges[b])
                if lengthA != lengthB { return lengthA > lengthB }
                if scores[a] != scores[b] { return scores[a, default: .infinity] < scores[b, default: .infinity] }
                return a < b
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

        let ink = PageInk(page: page)
        runs = contextualRuns(runs, delimiters: delimiters, unreadable: unreadableGlyphs, ink: ink)
        return IndexedPage(page: page, rotation: rotation, cropBox: cropBox, runs: runs, excludedBounds: excludedBounds, ink: ink)
    }

    /// Attach small source kana to their kanji before reading neighboring columns
    /// as one context. Ruby never enters lexical text or body source ranges.
    private func contextualRuns(_ input: [Run], delimiters: [Glyph], unreadable: [UnreadableGlyph], ink: PageInk?) -> [Run] {
        var lines = input
        for line in lines.indices {
            for glyph in lines[line].glyphs.indices {
                lines[line].glyphs[glyph].lineID = line
                lines[line].glyphs[glyph].sourceDirection = Self.sourceDirection(input[line]) ?? .right
            }
        }
        var attached: [Int: Set<Int>] = [:]
        for r in input.indices {
            guard input[r].glyphs.allSatisfy({ Self.isKana($0.text) }) else { continue }
            for g in input[r].glyphs.indices {
                let ruby = input[r].glyphs[g]
                var best: (Int, Int, CGFloat)?
                for b in input.indices where b != r {
                    for i in input[b].glyphs.indices {
                        let body = input[b].glyphs[i]
                        guard Self.containsKanji(body.text), ruby.fontSize <= body.fontSize * 0.6 else { continue }
                        let bodyBounds = body.bounds, small = ruby.bounds
                        let directions = Self.sourceDirection(input[b]).map { [$0] } ?? [.right, .down, .left, .up]
                        for direction in directions {
                            let vertical = direction == .down || direction == .up
                            let crossGap: CGFloat
                            switch direction {
                            case .down: crossGap = small.minX - bodyBounds.maxX
                            case .up: crossGap = bodyBounds.minX - small.maxX
                            case .right: crossGap = small.minY - bodyBounds.maxY
                            case .left: crossGap = bodyBounds.minY - small.maxY
                            }
                            let alongDistance = vertical ? abs(small.midY - bodyBounds.midY) : abs(small.midX - bodyBounds.midX)
                            let alongExtent = vertical ? bodyBounds.height : bodyBounds.width
                            guard crossGap >= -body.size * 0.1, crossGap <= body.size * 0.65,
                                  alongDistance <= alongExtent * 0.65 else { continue }
                            let score = alongDistance / max(1, alongExtent) + abs(crossGap) / max(1, body.size)
                            if best == nil || score < best!.2 { best = (b, i, score) }
                        }
                    }
                }
                if let best {
                    lines[best.0].glyphs[best.1].annotations.append(ruby)
                    attached[r, default: []].insert(g)
                }
            }
        }
        lines = lines.enumerated().compactMap { index, line in
            let body = line.glyphs.enumerated().filter { attached[index]?.contains($0.offset) != true }.map(\.element)
            guard !body.isEmpty else { return nil }
            return Run(glyphs: body)
        }
        let bubbleIDs = lines.map { ink?.bubbleID(near: $0) }
        var groups: [[Int]] = []
        for i in lines.indices {
            let neighbors = groups.indices.filter { group in groups[group].contains {
                guard Self.compatibleBodyRuns(lines[i], lines[$0]) else { return false }
                if let a = bubbleIDs[i], let b = bubbleIDs[$0] {
                    guard a == b else { return false }
                    let x = Self.layoutBounds(lines[i]), y = Self.layoutBounds(lines[$0])
                    let scale = max(lines[i].glyphs.map(\.size).max() ?? 0, lines[$0].glyphs.map(\.size).max() ?? 0)
                    let gap = hypot(max(0, x.minX - y.maxX, y.minX - x.maxX), max(0, x.minY - y.maxY, y.minY - x.maxY))
                    return gap <= scale * 3 && ink?.hasDivider(between: lines[i], and: lines[$0]) != true
                }
                return Self.shareContext(lines[i], lines[$0]) && ink?.hasDivider(between: lines[i], and: lines[$0]) != true
            } }
            if let first = neighbors.first {
                groups[first].append(i)
                for other in neighbors.dropFirst().reversed() {
                    groups[first].append(contentsOf: groups.remove(at: other))
                }
            } else { groups.append([i]) }
        }
        return groups.flatMap { group -> [Run] in
            let direction = group.compactMap { Self.sourceDirection(lines[$0]) }.first ?? .right
            // First assign stable columns/rows, then order fragments within
            // them. Pairwise "nearly equal" sorting is not transitive.
            let across = group.sorted {
                let p = Self.readingCoordinates(lines[$0], direction: direction).column
                let q = Self.readingCoordinates(lines[$1], direction: direction).column
                return p == q ? $0 < $1 : p < q
            }
            var tracks: [[Int]] = []
            for index in across {
                let coordinate = Self.readingCoordinates(lines[index], direction: direction).column
                let track = tracks.indices.first { track in
                    let anchor = lines[tracks[track][0]]
                    let reference = Self.readingCoordinates(anchor, direction: direction).column
                    let scale = min(lines[index].glyphs[0].size, anchor.glyphs[0].size)
                    return abs(coordinate - reference) < scale * 0.4
                }
                if let track { tracks[track].append(index) } else { tracks.append([index]) }
            }
            let ordered = tracks.flatMap { track in track.sorted {
                let p = Self.readingCoordinates(lines[$0], direction: direction).along
                let q = Self.readingCoordinates(lines[$1], direction: direction).along
                return p == q ? $0 < $1 : p < q
            } }.map { index -> Run in
                var line = lines[index]
                let sourceDirection = Self.sourceDirection(line) ?? direction
                for i in line.glyphs.indices { line.glyphs[i].sourceDirection = sourceDirection }
                if let last = line.glyphs.last {
                    let reference = Self.readingCoordinates(Run(glyphs: [last]), direction: sourceDirection)
                    // PDFKit can extract a sentence terminator before the body it follows.
                    // Other marks, such as hesitation ellipses, still need source-order evidence.
                    line.trailingPunctuation = delimiters.compactMap { delimiter -> (text: String, distance: CGFloat)? in
                        guard delimiter.range.location >= NSMaxRange(last.range)
                                || "。｡.．!！?？‼⁇⁈⁉".contains(delimiter.text) else { return nil }
                        let position = Self.readingCoordinates(Run(glyphs: [delimiter]), direction: sourceDirection)
                        let along = position.along - reference.along
                        guard along > 0, along < last.size * 1.6,
                              abs(position.column - reference.column) < last.size * 0.45 else { return nil }
                        return (delimiter.text, along)
                    }.min { $0.distance < $1.distance }?.text ?? ""
                }
                return line
            }
            let context = ordered.map { $0.text + $0.trailingPunctuation }.joined(separator: " ")
            let glyphs = ordered.flatMap(\.glyphs)
            var offset = 0
            let physicalBreaks = ordered.dropLast().map { line -> Int in
                offset += line.text.utf16.count
                return offset
            }
            var missingBodyBreaks: [Int] = []
            if !unreadable.isEmpty {
                var position = 0
                for i in glyphs.indices {
                    if i > 0 {
                        let previous = glyphs[i - 1], current = glyphs[i]
                        let font = min(previous.fontSize, current.fontSize)
                        if unreadable.contains(where: {
                            $0.offset >= NSMaxRange(previous.range) && $0.offset < current.range.location && $0.blocks(fontSize: font)
                        }) { missingBodyBreaks.append(position) }
                    }
                    position += glyphs[i].text.utf16.count
                }
            }
            // Context membership must never erase a boundary caused by missing
            // body geometry. Known small ruby still uses its font exemption.
            let lineBreaks = Array(Set(physicalBreaks + missingBodyBreaks)).sorted()
            let punctuationBreaks = zip(ordered, physicalBreaks).compactMap { line, offset in line.trailingPunctuation.isEmpty ? nil : offset }
            let hardBoundaries = Array(Set(punctuationBreaks + missingBodyBreaks)).sorted()
            // Keep dictionary work bounded on exceptionally large text blocks.
            if glyphs.reduce(0, { $0 + $1.text.utf16.count }) > 160 {
                return ordered.map { Run(glyphs: $0.glyphs, context: context) }
            }
            return [Run(glyphs: glyphs, context: context, lineBreaks: lineBreaks, hardBoundaries: hardBoundaries)]
        }
    }

    private static func layoutBounds(_ run: Run) -> CGRect {
        run.glyphs.reduce(CGRect.null) { $0.union($1.layoutBounds) }
    }

    private static func isVertical(_ run: Run) -> Bool {
        guard let first = run.glyphs.first, let last = run.glyphs.last else { return false }
        return abs(first.layoutBounds.midY - last.layoutBounds.midY) > abs(first.layoutBounds.midX - last.layoutBounds.midX)
    }

    private static func shareContext(_ a: Run, _ b: Run) -> Bool {
        let vertical = isVertical(a)
        guard vertical == isVertical(b), a.glyphs.count >= 2, b.glyphs.count >= 2 else { return false }
        let fontA = a.glyphs.map(\.fontSize).max() ?? 0, fontB = b.glyphs.map(\.fontSize).max() ?? 0
        let scale = max(fontA, fontB)
        guard scale > 0, min(fontA, fontB) / scale >= 0.65 else { return false }
        let x = layoutBounds(a), y = layoutBounds(b)
        let crossStep = vertical ? abs(x.midX - y.midX) : abs(x.midY - y.midY)
        let gap = vertical ? max(x.minX - y.maxX, y.minX - x.maxX) : max(x.minY - y.maxY, y.minY - x.maxY)
        let overlap = vertical ? min(x.maxY, y.maxY) - max(x.minY, y.minY) : min(x.maxX, y.maxX) - max(x.minX, y.minX)
        let shorter = vertical ? min(x.height, y.height) : min(x.width, y.width)
        return crossStep > scale * 0.6 && gap <= scale * 0.85 && overlap >= shorter * 0.5
    }

    private static func compatibleBodyRuns(_ a: Run, _ b: Run) -> Bool {
        guard !a.glyphs.isEmpty, !b.glyphs.isEmpty else { return false }
        let fontA = a.glyphs.map(\.fontSize).max() ?? 0, fontB = b.glyphs.map(\.fontSize).max() ?? 0
        guard max(fontA, fontB) > 0, min(fontA, fontB) / max(fontA, fontB) >= 0.65 else { return false }
        return a.glyphs.count == 1 || b.glyphs.count == 1 || sourceDirection(a) == sourceDirection(b)
    }

    private static func sourceDirection(_ run: Run) -> Direction? {
        guard run.glyphs.count >= 2, let first = run.glyphs.first, let last = run.glyphs.last else { return nil }
        let dx = last.bounds.midX - first.bounds.midX, dy = last.bounds.midY - first.bounds.midY
        return abs(dx) > abs(dy) ? (dx > 0 ? .right : .left) : (dy > 0 ? .up : .down)
    }

    private static func readingCoordinates(_ run: Run, direction: Direction) -> (along: CGFloat, column: CGFloat) {
        let bounds = run.glyphs.reduce(CGRect.null) { $0.union($1.bounds) }
        switch direction {
        case .down: return (-bounds.midY, -bounds.midX)
        case .up: return (bounds.midY, bounds.midX)
        case .right: return (bounds.midX, -bounds.midY)
        case .left: return (-bounds.midX, bounds.midY)
        }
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

    private func segment(_ text: String, candidates dictionaryCandidates: [LexicalCandidate], lineBreaks: [Int], hardBoundaries: [Int]) -> [Segment] {
        let tokenizer = NLTokenizer(unit: .word)
        // Preserve physical wrap boundaries in native analysis. Concatenating
        // とーちゃんも + ふれ can otherwise invent the native token もふれ.
        // Dictionary candidates retain exact body offsets and may bridge a wrap
        // only when lexical/morphological evidence supports the whole word.
        let wrapOffsets = [0] + lineBreaks + [text.utf16.count]
        let nsText = text as NSString
        let context = zip(wrapOffsets, wrapOffsets.dropFirst()).map {
            nsText.substring(with: NSRange(location: $0, length: $1 - $0))
        }.joined(separator: " ")
        let insertedSpaces = lineBreaks.enumerated().map { $0.element + $0.offset }
        tokenizer.string = context
        tokenizer.setLanguage(.japanese)
        var native: [NSRange] = []
        tokenizer.enumerateTokens(in: context.startIndex..<context.endIndex) { range, _ in
            let sourceRange = NSRange(range, in: context)
            let start = sourceRange.location - insertedSpaces.filter { $0 < sourceRange.location }.count
            let end = NSMaxRange(sourceRange) - insertedSpaces.filter { $0 < NSMaxRange(sourceRange) }.count
            native.append(NSRange(location: start, length: end - start))
            return true
        }
        var candidates = dictionaryCandidates.filter { candidate in
            !hardBoundaries.contains { $0 > candidate.range.location && $0 < NSMaxRange(candidate.range) }
        }
        let source = text as NSString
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
                let result = noun.result
                let markedGlosses = result.glosses.map { gloss -> Gloss in
                    var marked = gloss
                    marked.labels.append("honorific form")
                    return marked
                }
                let honorific = DictionaryResult(word: result.word, reading: result.reading, glosses: markedGlosses,
                    source: result.source, alternatives: result.alternatives, status: result.status, entryID: result.entryID,
                    matchedForm: nounText)
                let combined = NSRange(location: prefix.location, length: prefix.length + noun.range.length)
                guard !hardBoundaries.contains(where: { $0 > combined.location && $0 < NSMaxRange(combined) }) else { continue }
                // A registered complete form (お帰り) outranks a synthetic
                // honorific + noun interpretation (お + 帰り).
                guard !dictionaryCandidates.contains(where: { $0.range == combined && !$0.isInflected }) else { continue }
                candidates.append(LexicalCandidate(range: combined,
                                                   result: honorific, priority: noun.priority, isInflected: true, isExpression: noun.isExpression))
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
                // In にきた, a native case-particle boundary and a validated
                // following verb are stronger evidence than the homograph 二期.
                // Do not ban the noun itself: written 二期 and standalone にき
                // remain eligible when there is no following verb construction.
                if let particle = native.first(where: { $0.location == start }),
                   ["に", "を", "へ", "で", "が", "と", "も", "は"].contains(source.substring(with: particle)),
                   NSMaxRange(particle) < end,
                   candidates.contains(where: {
                       $0.range.location == NSMaxRange(particle) && NSMaxRange($0.range) >= end && $0.isInflected && isVerb($0)
                   }) {
                    continue
                }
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
                if !candidate.isInflected, !candidate.isScriptFallback, !native.contains(candidate.range),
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
                // With no surrounding sentence, a complete validated lexical
                // entry is stronger evidence than an OS-dependent native split
                // of its final kana as a particle (おんだんか, なんで, なにか).
                let standaloneLexeme = start == 0 && end == length && !candidate.isInflected
                    && !candidate.isScriptFallback && candidate.result.glosses.contains {
                        $0.partOfSpeech.contains(where: { ["noun", "adverb", "pn", "interjection"].contains($0) })
                    }
                // 化 is a nominalizing suffix, not the question particle か,
                // when the dictionary validates the complete noun and reading.
                // Keep 温暖化 together within a sentence as well as in isolation.
                let nominalizedNoun = !candidate.isInflected && !candidate.isScriptFallback
                    && visible.hasSuffix("か") && candidate.result.word.hasSuffix("化")
                    && candidate.result.glosses.contains { $0.partOfSpeech.contains("noun") }
                let crossed = native.filter { $0.location > start && $0.location < end }
                let particleCrossings = crossed.filter {
                    NSMaxRange($0) <= end && particles.contains(ns.substring(with: $0))
                }.count
                // In a longer sentence 今日 + は is a date and topic marker.
                // The standalone greeting remains available for 今日は alone.
                if visible == "今日は", text != visible, candidate.result.reading == "こんにちは" { continue }
                let hasVerbInterpretation = candidates.contains { $0.range == candidate.range && $0.isInflected && isVerb($0) }
                let kanaReadingHomograph = candidate.isInflected == false && candidate.result.word != visible
                    && visible.unicodeScalars.allSatisfy { (0x3040...0x30FF).contains($0.value) }
                    && hasVerbInterpretation
                let isAuxiliary = candidate.result.glosses.isEmpty == false && candidate.result.glosses.allSatisfy {
                    $0.partOfSpeech.contains("aux-v") || $0.partOfSpeech.contains("auxiliary verb")
                }
                let cost = 2.5 + Double(crossed.count) * 0.65
                    + (grammarExpression || standaloneLexeme || nominalizedNoun ? 0 : Double(particleCrossings) * 3)
                    + (candidate.isInflected ? 0.25 : 0)
                    + (kanaReadingHomograph ? 0.75 : 0)
                    + (candidate.isExpression && !grammarExpression ? 5 : 0)
                    + (isAuxiliary ? 1.0 : 0)
                    - min(Double(candidate.priority), 100) * 0.008
                var resolved = candidate.result
                // A dictionary's frequent kanji reading (荷/に) must not hide
                // the grammatical particle in an actual sentence position.
                if length > candidate.range.length, particles.contains(visible), native.contains(candidate.range),
                   let particle = ([resolved] + resolved.alternatives).first(where: {
                       $0.glosses.contains { $0.partOfSpeech.contains("particle") }
                   }) {
                    let otherMeanings = [resolved] + resolved.alternatives
                    resolved = particle
                    resolved.alternatives = otherMeanings
                }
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

    private func makeWord(surface: String, glyphs: [Glyph], on page: PDFPage, result: DictionaryResult?, context: String, ink: PageInk?) -> TokenizedWord? {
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
        guard let selection, Self.selection(selection, matches: ranges, surface: surface, on: page) else { return nil }
        var fragments: [[Glyph]] = []
        for glyph in glyphs {
            let continuesLine: Bool
            if let previous = fragments.last?.last {
                let a = Self.readingCoordinates(Run(glyphs: [previous]), direction: previous.sourceDirection)
                let b = Self.readingCoordinates(Run(glyphs: [glyph]), direction: previous.sourceDirection)
                let scale = max(previous.size, glyph.size)
                // Some OCR boxes shift sideways within one printed column.
                // A forward step on the same baseline may still share a visual
                // fragment; a wrapped line resets its along-line position.
                continuesLine = previous.lineID == glyph.lineID ||
                    (previous.sourceDirection == glyph.sourceDirection && abs(a.column - b.column) <= scale * 0.5 &&
                     b.along > a.along && b.along - a.along <= scale * 2)
            } else { continuesLine = false }
            if continuesLine {
                fragments[fragments.count - 1].append(glyph)
            } else { fragments.append([glyph]) }
        }
        let visualBounds = fragments.map { fragment in
            let body = fragment.reduce(CGRect.null) { $0.union($1.bounds) }
            let sourceRuby = fragment.flatMap(\.annotations).reduce(CGRect.null) { $0.union($1.bounds) }
            let drawnBody = ink?.tightBounds(in: body) ?? body
            var visual = drawnBody.union(sourceRuby)
            // Some PDFs embed only part of a reading. Keep the known source
            // ruby and also cover printed ruby on the unannotated body glyphs.
            if fragment.contains(where: { Self.containsKanji($0.text) && $0.annotations.isEmpty }),
               let drawnRuby = ink?.smallAnnotationBounds(beside: body, glyphs: fragment, direction: fragment[0].sourceDirection) {
                visual = visual.union(drawnRuby)
            }
            return visual
        }
        let hasCompleteRuby = glyphs.filter { Self.containsKanji($0.text) }.allSatisfy { !$0.annotations.isEmpty }
        let annotations = glyphs.flatMap(\.annotations)
        let reading = hasCompleteRuby && !annotations.isEmpty
            ? glyphs.map { glyph in
                glyph.annotations.isEmpty ? glyph.text : glyph.annotations.sorted {
                    let a = Self.readingCoordinates(Run(glyphs: [$0]), direction: glyph.sourceDirection)
                    let b = Self.readingCoordinates(Run(glyphs: [$1]), direction: glyph.sourceDirection)
                    return a.along == b.along ? $0.range.location < $1.range.location : a.along < b.along
                }.map(\.text).joined()
            }.joined() : ""
        return TokenizedWord(surface: surface, lemma: result?.word, bounds: selection.bounds(for: page),
                             selection: selection, dictionaryResult: result, sourceRanges: ranges,
                             highlightBounds: visualBounds, annotationReading: reading.isEmpty ? nil : reading, context: context,
                             annotationSourceRanges: annotations.map(\.range), annotationBounds: annotations.map(\.bounds))
    }

    private static func isKana(_ text: String) -> Bool {
        !text.isEmpty && text.unicodeScalars.allSatisfy { (0x3041...0x3096).contains($0.value) || (0x30A1...0x30FA).contains($0.value) || $0.value == 0x30FC }
    }

    private static func containsKanji(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x3400...0x9FFF).contains($0.value) || (0x20000...0x323AF).contains($0.value) }
    }

    /// Geometry only: this bitmap neither recognizes nor invents characters.
    /// It keeps highlights tight to printed ink and includes image-only ruby
    /// beside known kanji. Readings still require actual embedded source text.
    private final class PageInk {
        let width: Int
        let height: Int
        let stride: Int
        let scale: CGFloat
        let crop: CGRect
        let pixels: [UInt8]
        private let backgroundWidth: Int
        private let backgroundHeight: Int
        private let backgroundStride: Int
        private let backgroundScale: CGFloat
        private let background: [UInt8]
        private var labels: [Int32]
        private var components: [(area: Int, touchesEdge: Bool)] = []

        init?(page: PDFPage) {
            let crop = page.bounds(for: .cropBox)
            guard let reference = page.pageRef, crop.width > 0, crop.height > 0 else { return nil }
            let scale = min(2, 1600 / max(crop.width, crop.height))
            let width = max(1, Int(ceil(crop.width * scale)))
            let height = max(1, Int(ceil(crop.height * scale)))
            guard let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                         bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                         bitmapInfo: CGImageAlphaInfo.none.rawValue), let data = bitmap.data else { return nil }
            bitmap.setFillColor(gray: 1, alpha: 1)
            bitmap.fill(CGRect(x: 0, y: 0, width: width, height: height))
            bitmap.scaleBy(x: scale, y: scale)
            bitmap.translateBy(x: -crop.minX, y: -crop.minY)
            bitmap.drawPDFPage(reference)
            // Bubble connectivity does not need highlight-level resolution.
            // A separate antialiased thumbnail keeps the first tap bounded.
            let backgroundScale = min(1, 500 / max(crop.width, crop.height))
            let backgroundWidth = max(1, Int(ceil(crop.width * backgroundScale)))
            let backgroundHeight = max(1, Int(ceil(crop.height * backgroundScale)))
            guard let backgroundBitmap = CGContext(data: nil, width: backgroundWidth, height: backgroundHeight,
                                                    bitsPerComponent: 8, bytesPerRow: backgroundWidth,
                                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
                  let backgroundData = backgroundBitmap.data else { return nil }
            backgroundBitmap.setFillColor(gray: 1, alpha: 1)
            backgroundBitmap.fill(CGRect(x: 0, y: 0, width: backgroundWidth, height: backgroundHeight))
            backgroundBitmap.scaleBy(x: backgroundScale, y: backgroundScale)
            backgroundBitmap.translateBy(x: -crop.minX, y: -crop.minY)
            backgroundBitmap.drawPDFPage(reference)
            self.crop = crop; self.scale = scale; self.width = width; self.height = height
            stride = bitmap.bytesPerRow
            pixels = Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: stride * height))
            self.backgroundWidth = backgroundWidth; self.backgroundHeight = backgroundHeight
            self.backgroundScale = backgroundScale; backgroundStride = backgroundBitmap.bytesPerRow
            background = Array(UnsafeBufferPointer(start: backgroundData.assumingMemoryBound(to: UInt8.self), count: backgroundStride * backgroundHeight))
            labels = Array(repeating: -1, count: backgroundStride * backgroundHeight)
        }

        /// Enclosed light regions identify a bubble even when its columns start
        /// at different heights. An open page background uses the geometric fallback.
        func bubbleID(near run: Run) -> Int? {
            var votes: [Int: Int] = [:]
            for glyph in [run.glyphs.first, run.glyphs.dropFirst(run.glyphs.count / 2).first, run.glyphs.last].compactMap({ $0 }) {
                for fx: CGFloat in [0.05, 0.95] { for fy: CGFloat in [0.05, 0.95] {
                    let x = Int((glyph.bounds.minX + glyph.bounds.width * fx - crop.minX) * backgroundScale)
                    let y = backgroundHeight - 1 - Int((glyph.bounds.minY + glyph.bounds.height * fy - crop.minY) * backgroundScale)
                    guard x >= 0, x < backgroundWidth, y >= 0, y < backgroundHeight, background[y * backgroundStride + x] >= 225 else { continue }
                    let id = whiteComponent(x: x, y: y), component = components[id]
                    guard !component.touchesEdge, component.area > Int(pow(glyph.fontSize * backgroundScale, 2) * 2),
                          component.area < backgroundWidth * backgroundHeight / 3 else { continue }
                    votes[id, default: 0] += 1
                } }
            }
            return votes.keys.max {
                votes[$0] == votes[$1] ? components[$0].area < components[$1].area : votes[$0, default: 0] < votes[$1, default: 0]
            }
        }

        private func whiteComponent(x: Int, y: Int) -> Int {
            let seed = y * backgroundStride + x
            if labels[seed] >= 0 { return Int(labels[seed]) }
            let id = components.count
            var queue = [seed], cursor = 0, area = 0, edge = false
            while cursor < queue.count {
                let seed = queue[cursor]; cursor += 1
                guard labels[seed] < 0 else { continue }
                let row = seed / backgroundStride, column = seed % backgroundStride
                var left = column, right = column
                while left > 0, background[row * backgroundStride + left - 1] >= 225, labels[row * backgroundStride + left - 1] < 0 { left -= 1 }
                while right + 1 < backgroundWidth, background[row * backgroundStride + right + 1] >= 225, labels[row * backgroundStride + right + 1] < 0 { right += 1 }
                area += right - left + 1
                edge = edge || row == 0 || row == backgroundHeight - 1 || left == 0 || right == backgroundWidth - 1
                for px in left...right { labels[row * backgroundStride + px] = Int32(id) }
                for adjacent in [row - 1, row + 1] where adjacent >= 0 && adjacent < backgroundHeight {
                    var insideSpan = false
                    for px in left...right {
                        let next = adjacent * backgroundStride + px
                        let available = background[next] >= 225 && labels[next] < 0
                        if available && !insideSpan { queue.append(next) }
                        insideSpan = available
                    }
                }
            }
            components.append((area, edge))
            return id
        }

        private func region(_ rect: CGRect) -> (Range<Int>, Range<Int>)? {
            let clipped = rect.intersection(crop)
            guard !clipped.isNull, !clipped.isEmpty else { return nil }
            let x = max(0, Int(floor((clipped.minX - crop.minX) * scale)))..<min(width, Int(ceil((clipped.maxX - crop.minX) * scale)))
            let y = max(0, height - Int(ceil((clipped.maxY - crop.minY) * scale)))..<min(height, height - Int(floor((clipped.minY - crop.minY) * scale)))
            guard !x.isEmpty, !y.isEmpty else { return nil }
            return (x, y)
        }

        private func pageRect(_ rect: CGRect) -> CGRect {
            CGRect(x: crop.minX + rect.minX / scale, y: crop.minY + (CGFloat(height) - rect.maxY) / scale,
                   width: rect.width / scale, height: rect.height / scale)
        }

        func tightBounds(in rect: CGRect) -> CGRect? {
            guard let (xs, ys) = region(rect) else { return nil }
            var ink = CGRect.null, count = 0
            for y in ys { for x in xs where pixels[y * stride + x] < 160 {
                ink = ink.union(CGRect(x: x, y: y, width: 1, height: 1)); count += 1
            } }
            // Dark/illustrated backgrounds do not provide a safe tight text box.
            guard count > 0, Double(count) / Double(xs.count * ys.count) < 0.5 else { return nil }
            return pageRect(ink)
        }

        func smallAnnotationBounds(beside body: CGRect, glyphs: [Glyph], direction: Direction) -> CGRect? {
            let font = glyphs.map(\.fontSize).max() ?? 0
            guard font > 0 else { return nil }
            let vertical = direction == .down || direction == .up
            let strip: CGRect
            switch direction {
            case .down:
                strip = CGRect(x: body.maxX + font * 0.02, y: body.minY - font * 0.08, width: font * 0.65, height: body.height + font * 0.16)
            case .up:
                strip = CGRect(x: body.minX - font * 0.67, y: body.minY - font * 0.08, width: font * 0.65, height: body.height + font * 0.16)
            case .right:
                strip = CGRect(x: body.minX - font * 0.08, y: body.maxY + font * 0.02, width: body.width + font * 0.16, height: font * 0.65)
            case .left:
                strip = CGRect(x: body.minX - font * 0.08, y: body.minY - font * 0.67, width: body.width + font * 0.16, height: font * 0.65)
            }
            guard let (xs, ys) = region(strip) else { return nil }
            var visited = Set<Int>(), accepted = CGRect.null, acceptedCount = 0
            for y in ys { for x in xs {
                let seed = y * stride + x
                guard pixels[seed] < 160, visited.insert(seed).inserted else { continue }
                var queue = [seed], cursor = 0, component = CGRect.null
                while cursor < queue.count {
                    let point = queue[cursor]; cursor += 1
                    let px = point % stride, py = point / stride
                    component = component.union(CGRect(x: px, y: py, width: 1, height: 1))
                    for (nx, ny) in [(px - 1, py), (px + 1, py), (px, py - 1), (px, py + 1)] where xs.contains(nx) && ys.contains(ny) {
                        let next = ny * stride + nx
                        if pixels[next] < 160, visited.insert(next).inserted { queue.append(next) }
                    }
                }
                // A clipped balloon border can look like a small kana stroke.
                // Reject components cut off at the outer search edge, while
                // retaining ruby that overlaps the body's em box at the inner edge.
                let touchesOuterEdge: Bool
                switch direction {
                case .down: touchesOuterEdge = component.maxX >= CGFloat(xs.upperBound)
                case .up: touchesOuterEdge = component.minX <= CGFloat(xs.lowerBound)
                case .right: touchesOuterEdge = component.minY <= CGFloat(ys.lowerBound)
                case .left: touchesOuterEdge = component.maxY >= CGFloat(ys.upperBound)
                }
                let box = pageRect(component)
                guard !touchesOuterEdge, queue.count >= 3, max(box.width, box.height) <= font * 0.8,
                      (vertical ? box.width : box.height) <= font * 0.6 else { continue }
                accepted = accepted.union(box); acceptedCount += queue.count
            } }
            guard acceptedCount >= max(3, Int(font * scale * 0.15)), !accepted.isNull,
                  max(accepted.width, accepted.height) >= font * 0.2 else { return nil }
            return accepted
        }

        func hasDivider(between a: Run, and b: Run) -> Bool {
            // Work in original page coordinates; PDFView handles display rotation.
            let x = a.glyphs.reduce(CGRect.null) { $0.union($1.bounds) }
            let y = b.glyphs.reduce(CGRect.null) { $0.union($1.bounds) }
            let vertical = x.height > x.width && y.height > y.width
            let gap: CGRect
            if vertical {
                let left = x.midX < y.midX ? x : y, right = x.midX < y.midX ? y : x
                gap = CGRect(x: left.maxX, y: max(left.minY, right.minY), width: max(0, right.minX - left.maxX), height: max(0, min(left.maxY, right.maxY) - max(left.minY, right.minY)))
            } else {
                let bottom = x.midY < y.midY ? x : y, top = x.midY < y.midY ? y : x
                gap = CGRect(x: max(bottom.minX, top.minX), y: bottom.maxY, width: max(0, min(bottom.maxX, top.maxX) - max(bottom.minX, top.minX)), height: max(0, top.minY - bottom.maxY))
            }
            guard let (xs, ys) = region(gap) else { return false }
            if vertical {
                return xs.contains { px in ys.filter { pixels[$0 * stride + px] < 100 }.count * 10 > ys.count * 6 }
            }
            return ys.contains { py in xs.filter { pixels[py * stride + $0] < 100 }.count * 10 > xs.count * 6 }
        }
    }

    static func normalizedSelection(_ text: String) -> String {
        text.components(separatedBy: .whitespacesAndNewlines).joined().precomposedStringWithCanonicalMapping
    }

    /// PDFKit returns text in drawing order and may coalesce layout newlines.
    /// Verify exact source positions independently of that returned string order.
    static func selection(_ selection: PDFSelection, matches ranges: [NSRange], surface: String, on page: PDFPage) -> Bool {
        guard selection.pages.count == 1, selection.pages.first === page, let text = page.string else { return false }
        let source = text as NSString
        var intended = IndexSet(), selected = IndexSet(), reconstructed = ""
        func valid(_ range: NSRange) -> Bool {
            range.location != NSNotFound && range.location >= 0 && range.length > 0 && range.location <= source.length && range.length <= source.length - range.location
        }
        func lexicalIndices(_ range: NSRange) -> IndexSet {
            var indices = IndexSet()
            for i in range.location..<NSMaxRange(range) {
                if let scalar = UnicodeScalar(source.character(at: i)), CharacterSet.whitespacesAndNewlines.contains(scalar) { continue }
                indices.insert(i)
            }
            return indices
        }
        for range in ranges {
            guard valid(range), source.rangeOfComposedCharacterSequences(for: range) == range else { return false }
            let indices = lexicalIndices(range)
            guard intended.intersection(indices).isEmpty else { return false }
            intended.formUnion(indices)
            reconstructed += source.substring(with: range)
        }
        guard !intended.isEmpty, normalizedSelection(reconstructed) == normalizedSelection(surface) else { return false }
        for i in 0..<selection.numberOfTextRanges(on: page) {
            let range = selection.range(at: i, on: page)
            guard valid(range) else { return false }
            selected.formUnion(lexicalIndices(range))
        }
        return selected == intended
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
