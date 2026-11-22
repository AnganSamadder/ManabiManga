//
//  DefinitionPopover.swift
//  ManabiManga
//
//  Popover view for displaying word definitions
//

import SwiftUI

// Use a concrete color so material-backed scroll views keep secondary text legible.
private let definitionDetailColor = Color.primary.opacity(0.72)

// MARK: - Popover Container

struct DefinitionPopoverContainer: View {
    @Environment(\.layoutDirection) private var direction
    let result: DictionaryResult
    let anchorBounds: CGRect
    let fontSize: PopoverFontSize
    var surface: String? = nil
    var copyOptions: WordCopyOptions? = nil
    let onDismiss: () -> Void

    var body: some View {
        GeometryReader { geometry in
            let placement = DefinitionCardPlacement(size: geometry.size, anchor: anchorBounds)
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(surface ?? result.word)
                            .font(.system(size: fontSize.baseFontSize * 1.4, weight: .bold))
                            .accessibilityIdentifier("definition.surface")
                        if result.alternatives.isEmpty, let surface, surface != result.word {
                            Text("Dictionary form: \(result.word)")
                                .font(.system(size: fontSize.baseFontSize))
                                .foregroundStyle(.secondary)
                        }
                        if !result.reading.isEmpty && result.reading != (surface ?? result.word) {
                            Text(result.reading)
                                .font(.system(size: fontSize.baseFontSize))
                                .foregroundStyle(.secondary)
                        }
                        if !result.alternatives.isEmpty {
                            Text("Possible meanings")
                                .font(.system(size: fontSize.baseFontSize, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .accessibilityIdentifier("definition.possible-meanings")
                        }
                        ForEach(result.grammarNotes, id: \.self) { note in
                            Text(note)
                                .font(.system(size: fontSize.baseFontSize * 0.85))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 8)
                    HStack(spacing: 0) {
                        if let copyOptions {
                            WordCopyButton(options: copyOptions)
                                .id(copyOptions.exact.written)
                        }
                        Button(action: onDismiss) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.title2)
                                .foregroundStyle(.secondary)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Close definition")
                    }
                }
                .layoutPriority(1)
                ViewThatFits(in: .vertical) {
                    senses.fixedSize(horizontal: false, vertical: true)
                    scrollableSenses
                }
            }
            .environment(\.layoutDirection, direction)
            .padding(12)
            .frame(width: placement.frame.width)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.15), radius: 8, x: 0, y: 4)
            .accessibilityIdentifier("definition.card")
            .frame(width: placement.frame.width, height: placement.frame.height, alignment: placement.alignment)
            .position(x: placement.frame.midX, y: placement.frame.midY)
            .environment(\.layoutDirection, .leftToRight)
        }
    }

    private var scrollableSenses: some View {
        ScrollView { senses }
            .accessibilityIdentifier("definition.senses")
    }

    private var senses: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch result.status {
            case .found:
                ForEach(([result] + result.alternatives).map(DefinitionEntry.init)) { entry in
                    if !result.alternatives.isEmpty {
                        if entry.id != DefinitionEntry(result).id { Divider() }
                        Text(entry.result.word)
                            .font(.system(size: fontSize.baseFontSize, weight: .semibold))
                            .accessibilityIdentifier("definition.entry.headword")
                        if entry.result.reading != entry.result.word {
                            Text(entry.result.reading)
                                .font(.system(size: fontSize.baseFontSize))
                                .foregroundStyle(definitionDetailColor)
                                .accessibilityIdentifier("definition.entry.reading")
                        }
                    }
                    ForEach(entry.senses) { sense in
                        GlossView(gloss: sense.gloss, index: sense.number, fontSize: fontSize.baseFontSize)
                    }
                }
            case .notFound:
                Text("No dictionary entry found for this word.")
            case .likelyName:
                Text("Likely a name")
                    .font(.system(size: fontSize.baseFontSize, weight: .semibold))
                    .accessibilityIdentifier("definition.likely-name")
                if !result.reading.isEmpty {
                    Text("Reading from furigana")
                        .font(.caption)
                        .foregroundStyle(definitionDetailColor)
                }
                Text("The surrounding dialogue suggests a name. No ordinary-word dictionary entry was found.")
            case .unavailable:
                Text("The bundled dictionary could not be opened.")
            }
            if result.status != .likelyName {
                Divider()
            }
            if result.status != .likelyName && result.source == .local {
                Text("JMdict data from EDRDG")
                    .font(.caption)
                    .foregroundStyle(definitionDetailColor)
                Link("Dictionary licence", destination: URL(string: "https://www.edrdg.org/edrdg/licence.html")!)
                    .font(.caption)
            } else if result.status != .likelyName {
                Text("System Dictionary")
                    .font(.caption)
                    .foregroundStyle(definitionDetailColor)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct WordCopyButton: View {
    let options: WordCopyOptions
    @State private var copyCount = 0
    @State private var copiedText: String?
    @State private var showingConfirmation = false

    private var hasOptions: Bool { options.exact.hiragana != nil || options.dictionary != nil }

    var body: some View {
        HStack(spacing: 0) {
            primaryCopy
            if hasOptions {
                Menu {
                    copyMenu
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .menuOrder(.fixed)
                .accessibilityLabel("Copy options")
            }
        }
        .background {
            if hasOptions {
                Capsule().fill(.primary.opacity(0.08)).frame(height: 34)
            }
        }
        .sensoryFeedback(.success, trigger: copyCount)
        .task(id: copyCount) {
            guard copyCount > 0 else { return }
            do { try await Task.sleep(for: .seconds(1)) }
            catch { return }
            showingConfirmation = false
        }
    }

    private var primaryCopy: some View {
        Group {
            if hasOptions {
                Menu {
                    copyMenu
                } label: {
                    icon
                } primaryAction: {
                    copy(options.exact.written)
                }
                .menuIndicator(.hidden)
                .menuOrder(.fixed)
            } else {
                Button { copy(options.exact.written) } label: { icon }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Copy word")
        .accessibilityValue(copiedText.map { Text("Copied \($0)") } ?? Text(""))
    }

    private var icon: some View {
        Image(systemName: showingConfirmation ? "checkmark" : "doc.on.doc")
            .font(.system(size: 17, weight: .medium))
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }

    @ViewBuilder
    private var copyMenu: some View {
        if let dictionary = options.dictionary {
            if let hiragana = options.exact.hiragana {
                copyAction("Copy Reading", text: hiragana)
                Menu("As Written") { scriptActions(for: options.exact) }
            }
            if dictionary.hiragana != nil {
                Menu("Dictionary Form") { scriptActions(for: dictionary) }
            } else {
                copyAction("Copy Dictionary Form", text: dictionary.written)
            }
        } else {
            scriptActions(for: options.exact)
        }
    }

    private func scriptActions(for form: WordCopyOptions.Form) -> some View {
        Group {
            if let hiragana = form.hiragana {
                copyAction("Copy Hiragana", text: hiragana)
            }
            copyAction("Copy Kanji", text: form.written)
        }
    }

    private func copyAction(_ title: LocalizedStringKey, text: String) -> some View {
        Button { copy(text) } label: {
            Text(title)
            Text(text)
        }
    }

    private func copy(_ text: String) {
        UIPasteboard.general.string = text
        copiedText = text
        showingConfirmation = true
        copyCount += 1
        AccessibilityNotification.Announcement("Copied").post()
    }
}

private struct DefinitionEntry: Identifiable {
    let result: DictionaryResult

    init(_ result: DictionaryResult) { self.result = result }

    var id: String {
        [result.entryID.map(String.init) ?? "", result.word, result.reading,
         result.glosses.map { $0.senseID.map(String.init) ?? $0.definition }.joined(separator: "\u{1F}")]
            .joined(separator: "\u{1E}")
    }

    var senses: [DefinitionSense] {
        result.glosses.enumerated().map { DefinitionSense(gloss: $0.element, number: $0.offset + 1) }
    }
}

private struct DefinitionSense: Identifiable {
    let gloss: Gloss
    let number: Int
    var id: String { gloss.senseID.map(String.init) ?? gloss.definition }
}

/// Keeps the card in the reader's coordinate space, on the roomier side of the word.
struct DefinitionCardPlacement {
    let frame: CGRect
    let alignment: Alignment

    init(size: CGSize, anchor: CGRect) {
        let margin: CGFloat = 12
        let gap: CGFloat = 10
        let width = max(0, min(380, size.width - margin * 2))
        let viewport = CGRect(origin: .zero, size: size)
        let visibleAnchor = anchor.intersection(viewport)
        let hasAnchor = !visibleAnchor.isNull && !visibleAnchor.isEmpty
        let spaceAbove = hasAnchor ? max(0, visibleAnchor.minY - margin - gap) : 0
        let spaceBelow = hasAnchor ? max(0, size.height - visibleAnchor.maxY - margin - gap) : max(0, size.height - margin * 2)
        let above = spaceAbove > spaceBelow
        let availableHeight = above ? spaceAbove : spaceBelow
        // A long vertical word can leave more useful space beside it than above or below it.
        let leftWidth = hasAnchor ? max(0, visibleAnchor.minX - margin - gap) : 0
        let rightWidth = hasAnchor ? max(0, size.width - visibleAnchor.maxX - margin - gap) : 0
        if availableHeight < 160, max(leftWidth, rightWidth) >= min(260, width) {
            let left = leftWidth > rightWidth
            let sideWidth = min(width, left ? leftWidth : rightWidth)
            let sideHeight = min(360, max(0, size.height - margin * 2))
            let sideX = left ? visibleAnchor.minX - gap - sideWidth : visibleAnchor.maxX + gap
            let sideY = min(max(margin, visibleAnchor.midY - sideHeight / 2), max(margin, size.height - margin - sideHeight))
            frame = CGRect(x: sideX, y: sideY, width: sideWidth, height: sideHeight)
            alignment = .center
            return
        }
        if availableHeight < 160 {
            // A word spanning most of the viewport leaves no non-overlapping card
            // position. Keep the close control and scrollable definitions usable.
            let fallbackHeight = min(240, max(0, size.height - margin * 2))
            frame = CGRect(x: max(margin, (size.width - width) / 2),
                           y: max(margin, size.height - margin - fallbackHeight),
                           width: width, height: fallbackHeight)
            alignment = .bottom
            return
        }
        let height = min(360, availableHeight)
        let x = min(max(margin, (hasAnchor ? visibleAnchor.midX : size.width / 2) - width / 2), max(margin, size.width - width - margin))
        let y: CGFloat
        if hasAnchor {
            y = above ? visibleAnchor.minY - gap - height : visibleAnchor.maxY + gap
            alignment = above ? .bottom : .top
        } else {
            y = max(margin, size.height - margin - height)
            alignment = .bottom
        }
        frame = CGRect(x: x, y: y, width: width, height: height)
    }
}

// MARK: - Gloss View

struct GlossView: View {
    let gloss: Gloss
    let index: Int
    let fontSize: CGFloat
    
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Part of speech tags (if available)
            if !gloss.partOfSpeech.isEmpty {
                Text(gloss.partOfSpeech.joined(separator: " · "))
                    .font(.system(size: fontSize * 0.75, weight: .medium))
                    .foregroundStyle(definitionDetailColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
            
            if !gloss.labels.isEmpty {
                Text(gloss.labels.joined(separator: " · "))
                    .font(.system(size: fontSize * 0.8))
                    .foregroundStyle(definitionDetailColor)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // Definition with number
            HStack(alignment: .top, spacing: 6) {
                Text("\(index).")
                    .font(.system(size: fontSize, weight: .semibold))
                    .foregroundStyle(definitionDetailColor)
                
                Text(gloss.definition)
                    .font(.system(size: fontSize))
                    .foregroundColor(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Preview

#Preview("Simple Definition") {
    ZStack {
        Color.gray.opacity(0.2)
        
        DefinitionPopoverContainer(
            result: DictionaryResult(
                word: "食べる",
                reading: "たべる",
                glosses: [
                    Gloss(definition: "to eat", partOfSpeech: ["verb", "ichidan"]),
                    Gloss(
                        definition: "to live on (e.g. a salary); to live off; to subsist on",
                        partOfSpeech: []
                    ),
                ],
                source: .local
            ),
            anchorBounds: CGRect(x: 200, y: 300, width: 60, height: 30),
            fontSize: .medium,
            onDismiss: {}
        )
    }
}

#Preview("Long Definition") {
    ZStack {
        Color.gray.opacity(0.2)
        
        DefinitionPopoverContainer(
            result: DictionaryResult(
                word: "勉強",
                reading: "べんきょう",
                glosses: [
                    Gloss(
                        definition: "study; diligence; working hard",
                        partOfSpeech: ["noun", "suru verb"]
                    ),
                    Gloss(definition: "discount; reduction", partOfSpeech: ["noun"]),
                    Gloss(
                        definition: "to study; to learn; to work hard",
                        partOfSpeech: ["suru verb"]
                    ),
                ],
                source: .local
            ),
            anchorBounds: CGRect(x: 200, y: 300, width: 80, height: 40),
            fontSize: .large,
            onDismiss: {}
        )
    }
}

#Preview("System Dictionary") {
    ZStack {
        Color.gray.opacity(0.2)
        
        DefinitionPopoverContainer(
            result: DictionaryResult(
                word: "漫画",
                reading: "まんが",
                glosses: [
                    Gloss(definition: "comic; cartoon; manga", partOfSpeech: ["noun"])
                ],
                source: .system
            ),
            anchorBounds: CGRect(x: 200, y: 600, width: 70, height: 35),
            fontSize: .small,
            onDismiss: {}
        )
    }
}
