import CoreData
import PDFKit
import SwiftUI
import Testing
import UIKit
@testable import ManabiManga

@MainActor
struct ReaderLookupTests {
    @Test func latestTapWinsEvenWhenEarlierDictionaryIgnoresCancellation() async throws {
        let fixture = try ReaderFixture()
        let dictionary = SuspendedReaderDictionary()
        let model = fixture.model(dictionary: dictionary)
        var recognizedWords: [String] = []
        let first = model.handleWordTap(at: .zero, on: fixture.page, onMiss: {
            Issue.record("A recognized word should not report a blank tap")
        }, onWordRecognized: {
            if let surface = model.selectedWord?.surface { recognizedWords.append(surface) }
        })
        await dictionary.waitUntilStarted()
        #expect(model.selectedWord?.surface == "猫")
        #expect(recognizedWords == ["猫"])
        let second = model.handleWordTap(at: CGPoint(x: 1, y: 0), on: fixture.page)
        await second.value
        #expect(model.dictionaryResult?.word == "犬")
        await dictionary.finish()
        await first.value
        #expect(model.selectedWord?.surface == "犬")
        #expect(model.dictionaryResult?.word == "犬")
        #expect(model.showDefinitionPopover)
        #expect(model.isLookingUp == false)
        model.dismissPopover()
    }

    @Test(arguments: ["dismiss", "page", "document"])
    func invalidationPreventsLateDefinition(reason: String) async throws {
        let fixture = try ReaderFixture()
        let dictionary = SuspendedReaderDictionary()
        let model = fixture.model(dictionary: dictionary)
        let task = model.handleWordTap(at: .zero, on: fixture.page)
        await dictionary.waitUntilStarted()
        #expect(model.selectedWord != nil)
        switch reason {
        case "page": model.currentPage = 1
        case "document": model.pdfDocument = PDFDocument()
        default: model.dismissPopover()
        }
        await dictionary.finish()
        await task.value
        #expect(model.selectedWord == nil)
        #expect(model.dictionaryResult == nil)
        #expect(model.showDefinitionPopover == false)
        #expect(model.isLookingUp == false)
    }

    @Test func blankTapClearsPreviousHighlightAndDefinition() async throws {
        let fixture = try ReaderFixture()
        let dictionary = ImmediateReaderDictionary()
        let tokenizer = TokenizerServiceImpl(dictionary: dictionary)
        let model = fixture.model(dictionary: dictionary, tokenizer: tokenizer)
        let wordPoint = CGPoint(x: fixture.dog.bounds.midX, y: fixture.dog.bounds.midY)
        let blankPoint = CGPoint(x: 250, y: 300)
        try #require(fixture.page.bounds(for: .cropBox).contains(blankPoint))
        await model.handleWordTap(at: wordPoint, on: fixture.page).value
        #expect(model.showDefinitionPopover)
        var missCount = 0
        await model.handleWordTap(at: blankPoint, on: fixture.page, onMiss: {
            missCount += 1
        }, onWordRecognized: {
            Issue.record("Blank page space should not select a word")
        }).value
        #expect(missCount == 1)
        #expect(model.selectedWord == nil)
        #expect(model.dictionaryResult == nil)
        #expect(model.showDefinitionPopover == false)
    }

    @Test(arguments: [false, true])
    func supersededTapDoesNotReportWhetherItHitAWord(returnsWord: Bool) async throws {
        let fixture = try ReaderFixture()
        let tokenizer = SuspendedReaderTokenizer(dog: fixture.dog)
        let model = fixture.model(dictionary: ImmediateReaderDictionary(), tokenizer: tokenizer)
        let first = model.handleWordTap(at: .zero, on: fixture.page, onMiss: {
            Issue.record("A superseded tap should not report a miss")
        }, onWordRecognized: {
            Issue.record("A superseded tap should not report a word")
        })
        await tokenizer.waitUntilStarted()
        await model.handleWordTap(at: CGPoint(x: 1, y: 0), on: fixture.page).value
        tokenizer.finish(with: returnsWord ? fixture.cat : nil)
        await first.value
        #expect(model.dictionaryResult?.word == "犬")
        #expect(model.showDefinitionPopover)
    }

    @Test func reusesTheDictionaryEntryThatResolvedTheWord() async throws {
        let fixture = try ReaderFixture()
        let word = TokenizedWord(surface: "猫", lemma: nil, bounds: fixture.cat.bounds,
                                 selection: fixture.cat.selection, dictionaryResult: readerResult("猫"))
        let model = fixture.model(dictionary: UnexpectedReaderDictionary(), tokenizer: ReaderTokenizer(cat: word, dog: fixture.dog))
        await model.handleWordTap(at: .zero, on: fixture.page).value
        #expect(model.dictionaryResult?.word == "猫")
        #expect(model.showDefinitionPopover)
        model.dismissPopover()
    }

    @Test func tappingOutsideThePageDismissesTheSelection() throws {
        let fixture = try ReaderFixture()
        var dismissCount = 0
        let wrapper = PDFViewWrapper(document: fixture.pdf, currentPage: .constant(0), zoomLevel: .constant(1),
                                     onBlankTap: { dismissCount += 1 })
        let view = PDFView(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        view.document = fixture.pdf
        wrapper.makeCoordinator().handleTap(at: CGPoint(x: -100, y: -100), in: view)
        #expect(dismissCount == 1)
    }

    @Test(arguments: [false, true])
    func doubleTapNeverUsesZeroScaleAndReturnsToFit(zeroMaximum: Bool) throws {
        let fixture = try ReaderFixture()
        let wrapper = PDFViewWrapper(document: fixture.pdf, currentPage: .constant(0), zoomLevel: .constant(1))
        let coordinator = wrapper.makeCoordinator()
        let view = PDFView(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        view.displayMode = .singlePage
        view.document = fixture.pdf
        view.autoScales = true
        view.layoutIfNeeded()
        let nativeFit = view.scaleFactorForSizeToFit
        let fit = nativeFit.isFinite && nativeFit > 0 ? nativeFit : min(view.bounds.width / 400, view.bounds.height / 600)
        view.minScaleFactor = 0
        view.maxScaleFactor = zeroMaximum ? 0 : fit * 4
        view.scaleFactor = fit
        let gesture = UITapGestureRecognizer()
        view.addGestureRecognizer(gesture)
        coordinator.handleDoubleTap(gesture)
        #expect(view.scaleFactor.isFinite)
        #expect(view.scaleFactor > 0)
        #expect(abs(view.scaleFactor - fit * 2) < 0.05)
        coordinator.handleDoubleTap(gesture)
        #expect(view.scaleFactor.isFinite)
        #expect(view.scaleFactor > 0)
        #expect(abs(view.scaleFactor - fit) < 0.05)
    }

    @Test func wrapperHighlightsExactSelectionAndClearsIt() throws {
        let fixture = try ReaderFixture()
        var wrapper = PDFViewWrapper(document: fixture.pdf, currentPage: .constant(0), zoomLevel: .constant(1), selectedWord: fixture.cat)
        let coordinator = wrapper.makeCoordinator()
        defer { coordinator.stopTrackingSelection() }
        let view = PDFView(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        view.document = fixture.pdf
        view.go(to: fixture.page)
        coordinator.updateSelection(in: view)
        #expect(view.highlightedSelections?.isEmpty != false)
        let overlay = try #require(view.subviews.first { $0.accessibilityIdentifier == "reader.word-highlight" })
        let path = try #require((overlay.layer as? CAShapeLayer)?.path)
        #expect(path.boundingBoxOfPath == view.convert(fixture.cat.bounds, from: fixture.page).insetBy(dx: -3, dy: -3))
        wrapper.selectedWord = nil
        coordinator.parent = wrapper
        coordinator.updateSelection(in: view)
        #expect(view.highlightedSelections?.isEmpty != false)
        #expect(overlay.superview == nil)
    }

    @Test(arguments: [CGRect(x: 160, y: 50, width: 60, height: 500), CGRect(x: 0, y: 0, width: 390, height: 600)])
    func oversizedSelectionStillLeavesAUsableDismissibleCard(anchor: CGRect) {
        let viewport = CGRect(x: 0, y: 0, width: 390, height: 600)
        let placement = DefinitionCardPlacement(size: viewport.size, anchor: anchor)
        #expect(viewport.contains(placement.frame))
        #expect(placement.frame.height >= 160)
        #expect(placement.frame.width >= 260)
    }

    @Test(arguments: [CGRect(x: 20, y: 30, width: 30, height: 40), CGRect(x: 340, y: 510, width: 30, height: 40), CGRect(x: 160, y: 270, width: 60, height: 40), CGRect(x: 340, y: 100, width: 30, height: 400)])
    func cardStaysVisibleAndAwayFromWord(anchor: CGRect) {
        let viewport = CGRect(x: 0, y: 0, width: 390, height: 600)
        let placement = DefinitionCardPlacement(size: viewport.size, anchor: anchor)
        #expect(viewport.contains(placement.frame))
        #expect(placement.frame.intersects(anchor) == false)
        #expect(placement.frame.height > 100)
    }
}

@MainActor
private struct ReaderFixture {
    let persistence = PersistenceController(inMemory: true)
    let pdf: PDFDocument
    let page: PDFPage
    let cat: TokenizedWord
    let dog: TokenizedWord

    init() throws {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 600))
        let data = renderer.pdfData { context in
            context.beginPage()
            ("猫 犬" as NSString).draw(at: CGPoint(x: 40, y: 40), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
        }
        pdf = try #require(PDFDocument(data: data))
        page = try #require(pdf.page(at: 0))
        let catSelection = try #require(pdf.findString("猫", withOptions: []).first)
        let dogSelection = try #require(pdf.findString("犬", withOptions: []).first)
        cat = TokenizedWord(surface: "猫", lemma: nil, bounds: catSelection.bounds(for: page), selection: catSelection)
        dog = TokenizedWord(surface: "犬", lemma: nil, bounds: dogSelection.bounds(for: page), selection: dogSelection)
    }

    func model(dictionary: DictionaryService, tokenizer: TokenizerService? = nil) -> PDFReaderViewModel {
        let document = ManabiManga.Document(context: persistence.container.viewContext)
        document.id = UUID()
        document.title = "Reader test"
        document.fileName = "test.pdf"
        document.currentPage = 0
        document.zoomLevel = 1
        let model = PDFReaderViewModel(document: document, documentService: ReaderDocumentService(), tokenizerService: tokenizer ?? ReaderTokenizer(cat: cat, dog: dog), dictionaryService: dictionary)
        model.pdfDocument = pdf
        return model
    }
}

private struct ReaderTokenizer: TokenizerService {
    let cat: TokenizedWord
    let dog: TokenizedWord
    func tokenizeWord(at point: CGPoint, on page: PDFPage) async -> TokenizedWord? {
        point.x < 0 ? nil : (point.x == 0 ? cat : dog)
    }
    func refineSelection(_ selection: PDFSelection) async -> TokenizedWord? { nil }
}

@MainActor
private final class SuspendedReaderTokenizer: TokenizerService {
    private let dog: TokenizedWord
    private var startWaiter: CheckedContinuation<Void, Never>?
    private var resultWaiter: CheckedContinuation<TokenizedWord?, Never>?

    init(dog: TokenizedWord) { self.dog = dog }

    func tokenizeWord(at point: CGPoint, on page: PDFPage) async -> TokenizedWord? {
        guard point == .zero else { return dog }
        return await withCheckedContinuation { continuation in
            resultWaiter = continuation
            startWaiter?.resume()
            startWaiter = nil
        }
    }

    func refineSelection(_ selection: PDFSelection) async -> TokenizedWord? { nil }

    func waitUntilStarted() async {
        if resultWaiter != nil { return }
        await withCheckedContinuation { startWaiter = $0 }
    }

    func finish(with word: TokenizedWord?) {
        resultWaiter?.resume(returning: word)
        resultWaiter = nil
    }
}

private actor SuspendedReaderDictionary: DictionaryService {
    private var started = false
    private var startWaiter: CheckedContinuation<Void, Never>?
    private var resultWaiter: CheckedContinuation<DictionaryResult?, Never>?

    func lookup(_ word: String, lemma: String?) async -> DictionaryResult? {
        guard word == "猫" else { return readerResult(word) }
        return await withCheckedContinuation { continuation in
            resultWaiter = continuation
            started = true
            startWaiter?.resume()
            startWaiter = nil
        }
    }
    func waitUntilStarted() async {
        if started { return }
        await withCheckedContinuation { startWaiter = $0 }
    }
    func finish() {
        resultWaiter?.resume(returning: readerResult("猫"))
        resultWaiter = nil
    }
}

private struct ImmediateReaderDictionary: DictionaryService {
    func lookup(_ word: String, lemma: String?) async -> DictionaryResult? { readerResult(word) }
}

private func readerResult(_ word: String) -> DictionaryResult {
    DictionaryResult(word: word, reading: "", glosses: [Gloss(definition: "Test definition", partOfSpeech: [])], source: .local)
}

private struct ReaderDocumentService: DocumentService {
    func importDocument(from url: URL) async throws -> ManabiManga.Document { throw DocumentServiceError.invalidPDFFile }
    func fetchAllDocuments() async throws -> [ManabiManga.Document] { [] }
    func deleteDocument(_ id: UUID) async throws {}
    func updateReadingPosition(_ id: UUID, page: Int, zoom: CGFloat) async throws {}
}

private struct UnexpectedReaderDictionary: DictionaryService {
    func lookup(_ word: String, lemma: String?) async -> DictionaryResult? {
        Issue.record("The reader should reuse the dictionary entry from word resolution")
        return nil
    }
}
