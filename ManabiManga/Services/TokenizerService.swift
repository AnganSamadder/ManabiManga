//
//  TokenizerService.swift
//  ManabiManga
//
//  Japanese text tokenization service for word boundary detection
//

import Foundation
import PDFKit
import NaturalLanguage
import Vision
import UIKit

// MARK: - Protocol

protocol TokenizerService {
    func tokenizeWord(at point: CGPoint, on page: PDFPage) async -> TokenizedWord?
    func refineSelection(_ selection: PDFSelection) async -> TokenizedWord?
}

// MARK: - Models

struct TokenizedWord {
    let surface: String        // Original form
    let lemma: String?         // Dictionary form (base form)
    let bounds: CGRect
    let selection: PDFSelection
}

// MARK: - Errors

enum TokenizerError: LocalizedError {
    case noTextAtPoint
    case invalidSelection
    case tokenizationFailed
    
    var errorDescription: String? {
        switch self {
        case .noTextAtPoint:
            return "No text found at the tapped location"
        case .invalidSelection:
            return "Unable to select text"
        case .tokenizationFailed:
            return "Failed to tokenize text"
        }
    }
}

// MARK: - Text Block Model

struct TextBlock {
    let text: String
    let bounds: CGRect
    let characters: [CharacterInfo]
}

struct CharacterInfo {
    let character: String
    let bounds: CGRect
}

// MARK: - Implementation

class TokenizerServiceImpl: TokenizerService {
    
    // Cache text blocks per page to avoid re-extraction
    private var pageTextBlocksCache: [Int: [TextBlock]] = [:]
    
    // MARK: - Main Tokenization Method
    
    func tokenizeWord(at point: CGPoint, on page: PDFPage) async -> TokenizedWord? {
        print("🔍 TokenizerService: Tap at point: \(point)")
        print("🔍 Page bounds: \(page.bounds(for: .mediaBox))")
        
        // First try: Extract embedded text from PDF (works for text-based PDFs)
        if let result = await extractEmbeddedText(at: point, on: page) {
            print("✅ Embedded text extraction succeeded: \(result.surface)")
            return result
        }
        
        print("⚠️ Embedded text extraction failed, trying Vision OCR")
        
        // Second try: Use Vision OCR for image-based PDFs
        if let result = await extractTextUsingVision(at: point, on: page) {
            print("✅ Vision OCR succeeded: \(result.surface)")
            return result
        }
        
        print("⚠️ Vision OCR failed, trying simple fallback")
        
        // Last resort: Simple character selection
        let fallbackResult = await fallbackToCharacterSelection(at: point, on: page)
        if let result = fallbackResult {
            print("✅ Fallback succeeded: \(result.surface)")
        } else {
            print("❌ All methods failed")
        }
        return fallbackResult
    }
    
    // MARK: - Embedded Text Extraction
    
    private func extractEmbeddedText(at point: CGPoint, on page: PDFPage) async -> TokenizedWord? {
        print("🔍 Extracting embedded text from PDF")
        
        // Get page index for caching
        guard let document = page.document else {
            print("❌ Cannot get document")
            return nil
        }
        
        let pageIndex = document.index(for: page)
        
        // Extract or get cached text blocks
        let textBlocks: [TextBlock]
        if let cached = pageTextBlocksCache[pageIndex] {
            print("✅ Using cached text blocks")
            textBlocks = cached
        } else {
            print("🔍 Extracting text blocks from page...")
            textBlocks = extractTextBlocks(from: page)
            pageTextBlocksCache[pageIndex] = textBlocks
            
            // Debug: Print all text blocks
            print("\n📚 === TEXT BLOCKS ON PAGE ===")
            for (index, block) in textBlocks.enumerated() {
                print("Block \(index): '\(block.text)' at \(block.bounds)")
                print("  Characters: \(block.characters.map { $0.character }.joined())")
            }
            print("=== END TEXT BLOCKS ===\n")
        }
        
        guard !textBlocks.isEmpty else {
            print("❌ No text blocks found on page")
            return nil
        }
        
        // Find the text block that contains the tap point
        var matchingBlock: TextBlock?
        for block in textBlocks {
            if block.bounds.contains(point) {
                matchingBlock = block
                print("✅ Found matching block: '\(block.text)'")
                break
            }
        }
        
        // If no exact match, find closest block
        if matchingBlock == nil {
            var closestBlock: TextBlock?
            var closestDistance: CGFloat = .infinity
            
            for block in textBlocks {
                let distance = distanceFromPoint(point, toRect: block.bounds)
                if distance < closestDistance {
                    closestDistance = distance
                    closestBlock = block
                }
            }
            
            // Only use closest block if it's reasonably close (within 100 points)
            if let closest = closestBlock, closestDistance < 100 {
                matchingBlock = closest
                print("✅ Using closest block (distance: \(closestDistance)): '\(closest.text)'")
            }
        }
        
        guard let block = matchingBlock else {
            print("❌ No text block found near tap point")
            return nil
        }
        
        // Tokenize the block text
        let tokens = tokenizeJapaneseText(block.text)
        print("🔍 Tokenized block into \(tokens.count) words: \(tokens)")
        
        guard !tokens.isEmpty else {
            print("❌ No tokens found in block")
            return nil
        }
        
        // Find which token is closest to the tap point
        let selectedToken = findClosestToken(to: point, in: block, tokens: tokens)
        print("✅ Selected token: '\(selectedToken)'")
        
        // Get lemma
        let lemma = await getLemma(for: selectedToken)
        print("🔍 Lemma: \(lemma ?? "nil")")
        
        // Create selection for the token
        guard let selection = page.selection(for: block.bounds) else {
            print("❌ Failed to create selection")
            return nil
        }
        
        return TokenizedWord(
            surface: selectedToken,
            lemma: lemma,
            bounds: block.bounds,
            selection: selection
        )
    }
    
    // MARK: - Text Block Extraction
    
    private func extractTextBlocks(from page: PDFPage) -> [TextBlock] {
        guard let pageText = page.string, !pageText.isEmpty else {
            return []
        }
        
        // Extract individual character positions using PDFSelection
        var characters: [CharacterInfo] = []
        
        // Create a selection for the entire page
        guard let fullSelection = page.selection(for: page.bounds(for: .mediaBox)) else {
            return []
        }
        
        // Get all selections (one per character/word)
        let selections = fullSelection.selectionsByLine()
        
        for lineSelection in selections {
            guard let lineText = lineSelection.string else { continue }
            
            // Process each character in the line
            for char in lineText {
                let charString = String(char)
                
                // Skip whitespace
                if charString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    continue
                }
                
                // Try to find this character's bounds
                // This is approximate but works for most PDFs
                let bounds = lineSelection.bounds(for: page)
                if bounds.width > 0 && bounds.height > 0 {
                    characters.append(CharacterInfo(character: charString, bounds: bounds))
                }
            }
        }
        
        print("🔍 Extracted \(characters.count) characters from page")
        
        // Group characters into text blocks based on proximity
        // For vertical text, characters in the same column should be grouped
        let blocks = groupCharactersIntoBlocks(characters)
        
        print("🔍 Grouped into \(blocks.count) text blocks")
        
        return blocks
    }
    
    private func groupCharactersIntoBlocks(_ characters: [CharacterInfo]) -> [TextBlock] {
        guard !characters.isEmpty else { return [] }
        
        var blocks: [TextBlock] = []
        var currentGroup: [CharacterInfo] = [characters[0]]
        
        for i in 1..<characters.count {
            let prev = characters[i - 1]
            let curr = characters[i]
            
            // Check if characters are close enough to be in the same block
            // For vertical text: same X position (within threshold) and close Y
            // For horizontal text: same Y position (within threshold) and close X
            let isVerticallyAligned = abs(curr.bounds.midX - prev.bounds.midX) < 30
            let isHorizontallyAligned = abs(curr.bounds.midY - prev.bounds.midY) < 30
            
            let verticalDistance = abs(curr.bounds.midY - prev.bounds.midY)
            let horizontalDistance = abs(curr.bounds.midX - prev.bounds.midX)
            
            let shouldGroup = (isVerticallyAligned && verticalDistance < 50) ||
                             (isHorizontallyAligned && horizontalDistance < 50)
            
            if shouldGroup {
                currentGroup.append(curr)
            } else {
                // Create block from current group
                if !currentGroup.isEmpty {
                    blocks.append(createTextBlock(from: currentGroup))
                }
                currentGroup = [curr]
            }
        }
        
        // Add last group
        if !currentGroup.isEmpty {
            blocks.append(createTextBlock(from: currentGroup))
        }
        
        return blocks
    }
    
    private func createTextBlock(from characters: [CharacterInfo]) -> TextBlock {
        let text = characters.map { $0.character }.joined()
        
        // Calculate bounding box for all characters
        var minX = CGFloat.infinity
        var minY = CGFloat.infinity
        var maxX: CGFloat = 0
        var maxY: CGFloat = 0
        
        for char in characters {
            minX = min(minX, char.bounds.minX)
            minY = min(minY, char.bounds.minY)
            maxX = max(maxX, char.bounds.maxX)
            maxY = max(maxY, char.bounds.maxY)
        }
        
        let bounds = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        
        return TextBlock(text: text, bounds: bounds, characters: characters)
    }
    
    private func distanceFromPoint(_ point: CGPoint, toRect rect: CGRect) -> CGFloat {
        let closestX = max(rect.minX, min(point.x, rect.maxX))
        let closestY = max(rect.minY, min(point.y, rect.maxY))
        
        let dx = point.x - closestX
        let dy = point.y - closestY
        
        return sqrt(dx * dx + dy * dy)
    }
    
    private func findClosestToken(to point: CGPoint, in block: TextBlock, tokens: [String]) -> String {
        // If only one token, return it
        if tokens.count == 1 {
            print("  🔍 Only one token, returning: '\(tokens[0])'")
            return tokens[0]
        }
        
        print("  🔍 Finding closest token to tap point \(point) among \(tokens.count) tokens")
        
        // Map each token to its character range in the block
        var tokenRanges: [(token: String, characters: [CharacterInfo])] = []
        var currentIndex = 0
        
        for token in tokens {
            let tokenLength = token.count
            let endIndex = min(currentIndex + tokenLength, block.characters.count)
            let tokenChars = Array(block.characters[currentIndex..<endIndex])
            tokenRanges.append((token: token, characters: tokenChars))
            currentIndex = endIndex
            
            print("    Token '\(token)': chars \(currentIndex - tokenLength) to \(endIndex - 1)")
        }
        
        // Find which token's characters are closest to the tap point
        var closestToken = tokens[0]
        var closestDistance: CGFloat = .infinity
        
        for (token, characters) in tokenRanges {
            guard !characters.isEmpty else { continue }
            
            // Calculate minimum distance from tap point to any character in this token
            for char in characters {
                let distance = distanceFromPoint(point, toRect: char.bounds)
                if distance < closestDistance {
                    closestDistance = distance
                    closestToken = token
                }
            }
        }
        
        print("  ✅ Closest token: '\(closestToken)' (distance: \(closestDistance))")
        
        return closestToken
    }
    
    // MARK: - Vision OCR for Vertical Text
    
    private func extractTextUsingVision(at point: CGPoint, on page: PDFPage) async -> TokenizedWord? {
        print("🔍 Starting Vision OCR extraction")
        
        // Convert PDF page to image
        guard let pageImage = renderPageToImage(page: page) else {
            print("❌ Failed to render page to image")
            return nil
        }
        print("✅ Rendered page to image: \(pageImage.size)")
        
        // Define search area around tap point (larger for text bubbles)
        let pageBounds = page.bounds(for: .mediaBox)
        let searchRadius: CGFloat = 100.0
        
        // Convert PDF coordinates to image coordinates
        let scale = pageImage.size.width / pageBounds.width
        let imagePoint = CGPoint(
            x: point.x * scale,
            y: (pageBounds.height - point.y) * scale  // Flip Y coordinate
        )
        
        print("🔍 Image point: \(imagePoint), scale: \(scale)")
        
        let searchRect = CGRect(
            x: max(0, imagePoint.x - searchRadius),
            y: max(0, imagePoint.y - searchRadius),
            width: min(searchRadius * 2, pageImage.size.width),
            height: min(searchRadius * 2, pageImage.size.height)
        )
        
        print("🔍 Search rect: \(searchRect)")
        
        // Perform OCR using Vision
        guard let cgImage = pageImage.cgImage else {
            print("❌ Failed to get CGImage from UIImage")
            return nil
        }
        
        guard let croppedImage = cgImage.cropping(to: searchRect) else {
            print("❌ Failed to crop image")
            return nil
        }
        
        print("✅ Cropped image for OCR")
        
        let recognizedText = await recognizeText(in: croppedImage)
        print("🔍 Recognized text: '\(recognizedText)' (length: \(recognizedText.count))")
        
        guard !recognizedText.isEmpty else {
            print("❌ No text recognized by Vision")
            return nil
        }
        
        // Tokenize the recognized text
        let tokens = tokenizeJapaneseText(recognizedText)
        print("🔍 Tokens found: \(tokens)")
        
        guard let firstToken = tokens.first else {
            print("❌ No tokens after tokenization")
            return nil
        }
        
        print("✅ Using first token: '\(firstToken)'")
        
        // Get lemma
        let lemma = await getLemma(for: firstToken)
        print("🔍 Lemma: \(lemma ?? "nil")")
        
        // Create approximate selection
        let approximateBounds = CGRect(
            x: point.x - 20,
            y: point.y - 20,
            width: 40,
            height: 40
        )
        
        guard let selection = page.selection(for: approximateBounds) else {
            print("❌ Failed to create selection")
            return nil
        }
        
        print("✅ Created tokenized word successfully")
        
        return TokenizedWord(
            surface: firstToken,
            lemma: lemma,
            bounds: approximateBounds,
            selection: selection
        )
    }
    
    private func renderPageToImage(page: PDFPage) -> UIImage? {
        let pageBounds = page.bounds(for: .mediaBox)
        let scale: CGFloat = 2.0  // Retina scale for better OCR
        let imageSize = CGSize(
            width: pageBounds.width * scale,
            height: pageBounds.height * scale
        )
        
        UIGraphicsBeginImageContextWithOptions(imageSize, false, scale)
        guard let context = UIGraphicsGetCurrentContext() else {
            UIGraphicsEndImageContext()
            return nil
        }
        
        // Fill with white background
        context.setFillColor(UIColor.white.cgColor)
        context.fill(CGRect(origin: .zero, size: imageSize))
        
        // Scale and render PDF
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: 0, y: pageBounds.height)
        context.scaleBy(x: 1.0, y: -1.0)
        
        page.draw(with: .mediaBox, to: context)
        
        let image = UIGraphicsGetImageFromCurrentImageContext()
        UIGraphicsEndImageContext()
        
        return image
    }
    
    private func recognizeText(in cgImage: CGImage) async -> String {
        return await withCheckedContinuation { continuation in
            let request = VNRecognizeTextRequest { request, error in
                if let error = error {
                    print("❌ Vision request error: \(error.localizedDescription)")
                    continuation.resume(returning: "")
                    return
                }
                
                guard let observations = request.results as? [VNRecognizedTextObservation] else {
                    print("❌ No observations in Vision results")
                    continuation.resume(returning: "")
                    return
                }
                
                print("🔍 Vision found \(observations.count) text observations")
                
                // Concatenate all recognized text
                let recognizedStrings = observations.compactMap { observation in
                    let candidate = observation.topCandidates(1).first?.string
                    if let text = candidate {
                        print("  📝 Recognized: '\(text)' (confidence: \(observation.confidence))")
                    }
                    return candidate
                }
                
                let fullText = recognizedStrings.joined(separator: "")
                print("🔍 Full recognized text: '\(fullText)'")
                continuation.resume(returning: fullText)
            }
            
            // Configure for Japanese text
            request.recognitionLanguages = ["ja"]
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            
            print("🔍 Performing Vision OCR with Japanese language")
            
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            
            do {
                try handler.perform([request])
            } catch {
                print("❌ Vision handler error: \(error.localizedDescription)")
                continuation.resume(returning: "")
            }
        }
    }
    
    private func tokenizeJapaneseText(_ text: String) -> [String] {
        // Remove whitespace
        let cleanedText = text.replacingOccurrences(of: "\\s+", with: "", options: .regularExpression)
        guard !cleanedText.isEmpty else {
            return []
        }
        
        // Use NLTokenizer for Japanese word segmentation
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = cleanedText
        tokenizer.setLanguage(.japanese)
        
        var tokens: [String] = []
        tokenizer.enumerateTokens(in: cleanedText.startIndex..<cleanedText.endIndex) { tokenRange, _ in
            let token = String(cleanedText[tokenRange])
            if !token.isEmpty && containsJapanese(token) {
                tokens.append(token)
            }
            return true
        }
        
        return tokens
    }
    
    // MARK: - Selection Refinement
    
    func refineSelection(_ selection: PDFSelection) async -> TokenizedWord? {
        guard let selectedText = selection.string, !selectedText.isEmpty else {
            return nil
        }
        
        // Clean up the text (remove whitespace)
        let cleanedText = selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedText.isEmpty else {
            return nil
        }
        
        // Check if selection spans multiple words using NLTokenizer
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = cleanedText
        tokenizer.setLanguage(.japanese)
        
        var tokens: [(String, Range<String.Index>)] = []
        tokenizer.enumerateTokens(in: cleanedText.startIndex..<cleanedText.endIndex) { tokenRange, _ in
            let token = String(cleanedText[tokenRange])
            // Filter out whitespace and punctuation-only tokens
            if !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                tokens.append((token, tokenRange))
            }
            return true
        }
        
        // If we have multiple tokens, use the first meaningful one
        let finalToken: String
        if tokens.count > 1 {
            // Multiple words detected - use the first token
            finalToken = tokens[0].0
        } else if tokens.count == 1 {
            // Single word - use it
            finalToken = tokens[0].0
        } else {
            // No tokens found - use original text
            finalToken = cleanedText
        }
        
        // Get lemma (dictionary form) using NLTagger
        let lemma = await getLemma(for: finalToken)
        
        // Create tokenized word
        return TokenizedWord(
            surface: finalToken,
            lemma: lemma,
            bounds: selection.bounds(for: selection.pages[0]),
            selection: selection
        )
    }
    
    // MARK: - Lemmatization
    
    private func getLemma(for text: String) async -> String? {
        let tagger = NLTagger(tagSchemes: [.lemma, .lexicalClass])
        tagger.string = text
        tagger.setLanguage(.japanese, range: text.startIndex..<text.endIndex)
        
        var lemma: String?
        
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .lemma) { tag, tokenRange in
            if let tag = tag {
                lemma = tag.rawValue
                return false // Stop after first token
            }
            return true
        }
        
        // If no lemma found, return nil (will use surface form)
        return lemma
    }
    
    // MARK: - Fallback Methods
    
    private func fallbackToCharacterSelection(at point: CGPoint, on page: PDFPage) async -> TokenizedWord? {
        print("🔍 Fallback: Trying character selection at point")
        
        // Try to select a single character at the point
        let selectionRect = CGRect(origin: point, size: CGSize(width: 1, height: 1))
        guard let charSelection = page.selection(for: selectionRect) else {
            print("❌ Fallback: No selection at point")
            return nil
        }
        
        guard let charText = charSelection.string, !charText.isEmpty else {
            print("❌ Fallback: Selection has no text")
            return nil
        }
        
        print("🔍 Fallback: Selected text: '\(charText)'")
        
        // Clean the character
        let cleanedChar = charText.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
        guard !cleanedChar.isEmpty else {
            print("❌ Fallback: Text is only whitespace")
            return nil
        }
        
        print("🔍 Fallback: Cleaned text: '\(cleanedChar)'")
        
        // Try to expand to a word using the character as a seed
        if let expandedWord = await expandFromCharacter(cleanedChar, at: point, on: page) {
            print("✅ Fallback: Expanded to word: '\(expandedWord.surface)'")
            return expandedWord
        }
        
        print("🔍 Fallback: Using character as-is")
        
        // Last resort: return just the character
        return createTokenizedWord(from: charSelection, surface: cleanedChar)
    }
    
    private func expandFromCharacter(_ char: String, at point: CGPoint, on page: PDFPage) async -> TokenizedWord? {
        // Get the full text of the page
        guard let pageText = page.string else {
            return nil
        }
        
        // This is a simplified expansion - in a production app, you might want more sophisticated logic
        // For now, we'll just try to find the character in context and extract surrounding text
        
        // Use NLTokenizer to find word boundaries around the character
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = pageText
        tokenizer.setLanguage(.japanese)
        
        // Find tokens that contain our character
        var foundToken: String?
        tokenizer.enumerateTokens(in: pageText.startIndex..<pageText.endIndex) { tokenRange, _ in
            let token = String(pageText[tokenRange])
            if token.contains(char) {
                foundToken = token
                return false // Stop searching
            }
            return true
        }
        
        if let token = foundToken, !token.isEmpty {
            // Create a selection for this token
            // Note: This is approximate since we don't have exact bounds
            if let selection = page.selection(for: CGRect(origin: point, size: CGSize(width: 1, height: 1))) {
                let lemma = await getLemma(for: token)
                return TokenizedWord(
                    surface: token,
                    lemma: lemma,
                    bounds: selection.bounds(for: page),
                    selection: selection
                )
            }
        }
        
        return nil
    }
    
    // MARK: - Helper Methods
    
    private func createTokenizedWord(from selection: PDFSelection, surface: String) -> TokenizedWord? {
        guard let page = selection.pages.first else {
            return nil
        }
        
        return TokenizedWord(
            surface: surface,
            lemma: nil,
            bounds: selection.bounds(for: page),
            selection: selection
        )
    }
    
    // MARK: - Script Detection Helpers
    
    private func containsJapanese(_ text: String) -> Bool {
        // Check if text contains hiragana, katakana, or kanji
        let japanesePattern = "[\\u3040-\\u309F\\u30A0-\\u30FF\\u4E00-\\u9FFF]"
        return text.range(of: japanesePattern, options: .regularExpression) != nil
    }
    
    private func isMixedScript(_ text: String) -> Bool {
        let hasJapanese = containsJapanese(text)
        let hasNonJapanese = text.range(of: "[a-zA-Z0-9]", options: .regularExpression) != nil
        return hasJapanese && hasNonJapanese
    }
}
