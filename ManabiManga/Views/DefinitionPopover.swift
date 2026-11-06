//
//  DefinitionPopover.swift
//  ManabiManga
//
//  Popover view for displaying word definitions
//

import SwiftUI

// MARK: - Popover Container

struct DefinitionPopoverContainer: View {
    let result: DictionaryResult
    let anchorBounds: CGRect
    let fontSize: PopoverFontSize
    let onDismiss: () -> Void
    
    var body: some View {
        ZStack {
            // Transparent background to capture taps
            Color.black.opacity(0.001)
                .ignoresSafeArea()
                .onTapGesture {
                    onDismiss()
                }
            
            // Popover content - centered for now
            VStack(alignment: .leading, spacing: 12) {
                // Kanji/Word
                Text(result.word)
                    .font(.system(size: fontSize.baseFontSize * 1.5, weight: .bold))
                    .foregroundColor(.primary)
                
                // Reading (if available and different from word)
                if !result.reading.isEmpty && result.reading != result.word {
                    Text(result.reading)
                        .font(.system(size: fontSize.baseFontSize * 1.2))
                        .foregroundColor(.secondary)
                }
                
                // Glosses
                if !result.glosses.isEmpty {
                    Divider()
                        .padding(.vertical, 4)
                    
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(result.glosses.enumerated()), id: \.offset) { index, gloss in
                            // Check if this is an instructional message (multi-line with newlines)
                            if gloss.definition.contains("\n") {
                                // Display as plain text without numbering for instructions
                                Text(gloss.definition)
                                    .font(.system(size: fontSize.baseFontSize))
                                    .foregroundColor(.primary)
                                    .fixedSize(horizontal: false, vertical: true)
                            } else {
                                GlossView(
                                    gloss: gloss,
                                    index: index + 1,
                                    fontSize: fontSize.baseFontSize
                                )
                            }
                        }
                    }
                }
                
                // Source indicator
                HStack {
                    Spacer()
                    Text(result.source == .system ? "System Dictionary" : "JMdict")
                        .font(.system(size: fontSize.baseFontSize * 0.75))
                        .foregroundColor(.secondary)
                }
            }
            .padding(16)
            .frame(maxWidth: 320)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(.regularMaterial)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.15), radius: 8, x: 0, y: 4)
        }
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
                HStack(spacing: 4) {
                    ForEach(gloss.partOfSpeech, id: \.self) { pos in
                        Text(pos)
                            .font(.system(size: fontSize * 0.75, weight: .medium))
                            .foregroundColor(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                Capsule()
                                    .fill(Color.accentColor.opacity(0.8))
                            )
                    }
                }
            }
            
            // Definition with number
            HStack(alignment: .top, spacing: 6) {
                Text("\(index).")
                    .font(.system(size: fontSize, weight: .semibold))
                    .foregroundColor(.secondary)
                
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
