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
    @Published var currentPage: Int = 0 {
        didSet {
            if currentPage != oldValue {
                viewportMemory.cancelPendingNavigation()
                if currentPage != lookupFocusPageIndex { dismissPopover() }
            }
        }
    }
    @Published var zoomLevel: CGFloat = 1.0
    @Published private(set) var firstPageLayout: MangaFirstPageLayout = .rightHandPage
    @Published var pdfDocument: PDFDocument? {
        didSet {
            if pdfDocument !== oldValue {
                firstPageLayout = firstPageLayoutOverride
                    ?? .automatic(firstPageLabel: pdfDocument.flatMap { $0.pageCount > 0 ? $0.page(at: 0)?.label : nil })
                viewportMemory.setDocument(pdfDocument)
                dismissPopover()
            }
        }
    }
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published var showError = false
    @Published var selectedWord: TokenizedWord?
    @Published var dictionaryResult: DictionaryResult?
    @Published var showDefinitionPopover = false
    @Published var isLookingUp = false
    @Published var wordAnchorBounds: CGRect = .zero
    private(set) var wordCopyOptions: WordCopyOptions?
    
    let viewportMemory = ReaderViewportMemory()
    let document: Document
    private let documentService: DocumentService
    private let tokenizerService: TokenizerService
    private let dictionaryService: DictionaryService
    private let settingsService: SettingsService
    private let firstPageLayoutDefaults: UserDefaults
    private let firstPageLayoutKey: String
    private var cancellables = Set<AnyCancellable>()
    private var saveTask: Task<Void, Never>?
    private var lookupTask: Task<Void, Never>?
    private var lookupID = UUID()
    private var lookupFocusPageIndex: Int?
    
    var popoverFontSize: PopoverFontSize {
        settingsService.popoverFontSize
    }

    private var firstPageLayoutOverride: MangaFirstPageLayout? {
        firstPageLayoutDefaults.string(forKey: firstPageLayoutKey).flatMap(MangaFirstPageLayout.init(rawValue:))
    }
    
    init(document: Document, 
         documentService: DocumentService = DocumentServiceImpl(),
         tokenizerService: TokenizerService? = nil,
         dictionaryService: DictionaryService = DictionaryServiceImpl.shared,
         settingsService: SettingsService = SettingsServiceImpl(),
         firstPageLayoutDefaults: UserDefaults = .standard) {
        self.document = document
        self.documentService = documentService
        self.tokenizerService = tokenizerService ?? TokenizerServiceImpl(dictionary: dictionaryService)
        self.dictionaryService = dictionaryService
        self.settingsService = settingsService
        self.firstPageLayoutDefaults = firstPageLayoutDefaults
        self.firstPageLayoutKey = "reader.firstPageLayout.\(document.id.uuidString)"
        
        // Initialize with saved reading position
        self.currentPage = Int(document.currentPage)
        let savedZoom = CGFloat(document.zoomLevel)
        self.zoomLevel = savedZoom.isFinite && savedZoom > 0 ? savedZoom : 1.0
        self.firstPageLayout = firstPageLayoutOverride ?? .rightHandPage
        
        // Observe changes to save reading position
        setupObservers()
    }
    
    deinit {
        // Save reading position when view model is deallocated
        saveTask?.cancel()
        lookupTask?.cancel()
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
    
    func setFirstPageLayout(_ layout: MangaFirstPageLayout) {
        firstPageLayoutDefaults.set(layout.rawValue, forKey: firstPageLayoutKey)
        if firstPageLayout != layout { firstPageLayout = layout }
    }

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
            
            currentPage = min(max(0, currentPage), max(0, pdfDoc.pageCount - 1))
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
    
    @discardableResult
    func handleWordTap(
        at point: CGPoint,
        on page: PDFPage,
        focusPageIndex: Int? = nil,
        onMiss: (@MainActor () -> Void)? = nil,
        onWordRecognized: (@MainActor () -> Void)? = nil
    ) -> Task<Void, Never> {
        dismissPopover()
        let requestID = lookupID
        let previousPageIndex = currentPage
        let selectionPageIndex = focusPageIndex ?? previousPageIndex
        let task = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            let loadingTask = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(200)) }
                catch { return }
                guard let self, self.lookupID == requestID else { return }
                self.isLookingUp = true
            }
            defer {
                loadingTask.cancel()
                if self.lookupID == requestID {
                    self.isLookingUp = false
                    self.lookupTask = nil
                }
            }

            let word = await self.tokenizerService.tokenizeWord(at: point, on: page)
            guard !Task.isCancelled, self.lookupID == requestID,
                  self.currentPage == previousPageIndex else { return }
            guard let word else {
                onMiss?()
                return
            }

            if selectionPageIndex != previousPageIndex {
                // A recognized word moves focus while keeping its own lookup alive.
                self.lookupFocusPageIndex = selectionPageIndex
                self.currentPage = selectionPageIndex
                self.lookupFocusPageIndex = nil
            }
            // The wrapper paints this selection before the definition finishes loading.
            self.selectedWord = word
            onWordRecognized?()
            guard !Task.isCancelled else { return }
            let result: DictionaryResult?
            if let resolved = word.dictionaryResult {
                result = resolved
            } else {
                result = await self.dictionaryService.lookup(word.surface, lemma: word.lemma)
            }
            guard !Task.isCancelled, self.lookupID == requestID,
                  self.currentPage == selectionPageIndex else { return }
            let nameHint: DictionaryResult?
            if result == nil || result?.status == .notFound {
                nameHint = JapaneseNameEvidence.likelyName(surface: word.surface,
                    annotationReading: word.annotationReading, context: word.context)
            } else {
                // A real definition or dictionary failure must not become a guess.
                nameHint = nil
            }
            let definition = nameHint ?? result ?? DictionaryResult(
                word: word.surface,
                reading: "",
                glosses: [],
                source: .local,
                status: .notFound
            )
            self.wordCopyOptions = WordCopyOptions(surface: word.surface, result: definition,
                                                   annotationReading: word.annotationReading)
            self.dictionaryResult = definition
            self.showDefinitionPopover = true
        }
        lookupTask = task
        return task
    }

    func saveCurrentPosition() {
        guard pdfDocument != nil else { return }
        saveReadingPosition(page: currentPage, zoom: zoomLevel)
    }

    func dismissPopover() {
        lookupID = UUID()
        lookupTask?.cancel()
        lookupTask = nil
        isLookingUp = false
        showDefinitionPopover = false
        wordCopyOptions = nil
        dictionaryResult = nil
        selectedWord = nil
        wordAnchorBounds = .zero
    }

    // MARK: - Private Methods
    
    private func saveReadingPosition(page: Int, zoom: CGFloat) {
        guard zoom.isFinite, zoom > 0 else { return }
        // Cancel any pending save task
        saveTask?.cancel()
        
        // Create new save task
        saveTask = Task {
            guard !Task.isCancelled else { return }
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

