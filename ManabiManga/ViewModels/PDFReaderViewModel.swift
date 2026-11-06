//
//  PDFReaderViewModel.swift
//  ManabiManga
//
//  ViewModel for PDF reader view
//

import Foundation
import SwiftUI
import PDFKit
import Combine

@MainActor
class PDFReaderViewModel: ObservableObject {
    @Published var currentPage: Int = 0
    @Published var zoomLevel: CGFloat = 1.0
    @Published var pdfDocument: PDFDocument?
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published var showError = false
    @Published var selectedWord: TokenizedWord?
    @Published var dictionaryResult: DictionaryResult?
    @Published var showDefinitionPopover = false
    @Published var isLookingUp = false
    @Published var wordAnchorBounds: CGRect = .zero
    
    let document: Document
    private let documentService: DocumentService
    private let tokenizerService: TokenizerService
    private let dictionaryService: DictionaryService
    private let settingsService: SettingsService
    private var cancellables = Set<AnyCancellable>()
    private var saveTask: Task<Void, Never>?
    
    var popoverFontSize: PopoverFontSize {
        settingsService.popoverFontSize
    }
    
    init(document: Document, 
         documentService: DocumentService = DocumentServiceImpl(),
         tokenizerService: TokenizerService = TokenizerServiceImpl(),
         dictionaryService: DictionaryService = DictionaryServiceImpl(),
         settingsService: SettingsService = SettingsServiceImpl()) {
        self.document = document
        self.documentService = documentService
        self.tokenizerService = tokenizerService
        self.dictionaryService = dictionaryService
        self.settingsService = settingsService
        
        // Initialize with saved reading position
        self.currentPage = Int(document.currentPage)
        self.zoomLevel = CGFloat(document.zoomLevel > 0 ? document.zoomLevel : 1.0)
        
        // Observe changes to save reading position
        setupObservers()
    }
    
    deinit {
        // Save reading position when view model is deallocated
        saveTask?.cancel()
    }
    
    // MARK: - Setup
    
    private func setupObservers() {
        // Debounce reading position updates to avoid excessive saves
        Publishers.CombineLatest($currentPage, $zoomLevel)
            .debounce(for: .seconds(1.0), scheduler: DispatchQueue.main)
            .sink { [weak self] page, zoom in
                guard let self = self else { return }
                self.saveReadingPosition(page: page, zoom: zoom)
            }
            .store(in: &cancellables)
    }
    
    // MARK: - Actions
    
    func loadPDF() async {
        isLoading = true
        errorMessage = nil
        
        do {
            let fileURL = document.fileURL
            
            // Check if file exists
            guard FileManager.default.fileExists(atPath: fileURL.path) else {
                throw PDFError.fileNotFound
            }
            
            // Load PDF document
            guard let pdfDoc = PDFDocument(url: fileURL) else {
                throw PDFError.invalidPDF
            }
            
            self.pdfDocument = pdfDoc
            isLoading = false
            
            // Update last opened date
            await updateLastOpened()
            
        } catch {
            isLoading = false
            errorMessage = error.localizedDescription
            showError = true
        }
    }
    
    func handleWordTap(at point: CGPoint, on page: PDFPage) {
        Task {
            // Show loading state if lookup takes longer than 200ms
            let loadingTask = Task {
                try? await Task.sleep(nanoseconds: 200_000_000) // 200ms
                if !Task.isCancelled {
                    await MainActor.run {
                        self.isLookingUp = true
                    }
                }
            }
            
            defer {
                loadingTask.cancel()
                self.isLookingUp = false
            }
            
            // Use tokenizer service to identify the word at the tap point
            guard let tokenizedWord = await tokenizerService.tokenizeWord(at: point, on: page) else {
                print("No word found at tap point")
                self.selectedWord = nil
                self.showDefinitionPopover = false
                return
            }
            
            self.selectedWord = tokenizedWord
            self.wordAnchorBounds = tokenizedWord.bounds
            
            // Log for debugging
            print("Tokenized word: \(tokenizedWord.surface)")
            if let lemma = tokenizedWord.lemma {
                print("Lemma: \(lemma)")
            }
            
            // Perform dictionary lookup
            let result = await dictionaryService.lookup(tokenizedWord.surface, lemma: tokenizedWord.lemma)
            
            // Always show popover with result (even if nil, we'll show a helpful message)
            if let result = result {
                self.dictionaryResult = result
                self.showDefinitionPopover = true
                print("✅ Dictionary lookup successful: \(result.word)")
                print("📍 Popover will show at bounds: \(self.wordAnchorBounds)")
            } else {
                // Show generic "not found" message
                self.dictionaryResult = DictionaryResult(
                    word: tokenizedWord.surface,
                    reading: "",
                    glosses: [Gloss(definition: "Definition not found", partOfSpeech: [])],
                    source: .local
                )
                self.showDefinitionPopover = true
                print("⚠️ Dictionary lookup returned nil - showing 'not found' popover")
                print("📍 Popover will show at bounds: \(self.wordAnchorBounds)")
            }
        }
    }
    
    func dismissPopover() {
        showDefinitionPopover = false
        dictionaryResult = nil
        selectedWord = nil
    }
    
    // MARK: - Private Methods
    
    private func saveReadingPosition(page: Int, zoom: CGFloat) {
        // Cancel any pending save task
        saveTask?.cancel()
        
        // Create new save task
        saveTask = Task {
            do {
                try await documentService.updateReadingPosition(
                    document.id,
                    page: page,
                    zoom: zoom
                )
            } catch {
                // Silent failure for reading position updates
                print("Failed to save reading position: \(error)")
            }
        }
    }
    
    private func updateLastOpened() async {
        do {
            try await documentService.updateReadingPosition(
                document.id,
                page: currentPage,
                zoom: zoomLevel
            )
        } catch {
            // Silent failure
            print("Failed to update last opened: \(error)")
        }
    }
}

// MARK: - Errors

enum PDFError: LocalizedError {
    case fileNotFound
    case invalidPDF
    
    var errorDescription: String? {
        switch self {
        case .fileNotFound:
            return "PDF file not found"
        case .invalidPDF:
            return "Invalid or corrupted PDF file"
        }
    }
}

