import CoreData
import PDFKit
import Testing
import UIKit
@testable import ManabiManga

struct JapaneseNameEvidenceTests {
    @Test func screenshotCallHasACautiousHintWithoutInventedReading() throws {
        let result = try #require(JapaneseNameEvidence.likelyName(surface: "恵那", annotationReading: nil,
            context: "あ恵那 いいとこにきた"))
        #expect(result.status == .likelyName)
        #expect(result.word == "恵那")
        #expect(result.reading.isEmpty)
        #expect(result.glosses.isEmpty)
        #expect(result.alternatives.isEmpty)
        #expect(result.entryID == nil)
    }

    @Test(arguments: [
        ("恵那", "え な", "あ 恵那！いいとこにきた", "えな"),
        ("綾瀬", "あやせ", "綾瀬さんはどこ？", "あやせ"),
        ("佐々木", "ささき", "佐々木君が来た", "ささき"),
        ("恵那", "えな漢字", "あ 恵那！", ""),
        ("恵那", "ーー", "あ 恵那！", "")
    ])
    func onlySourceKanaBecomesTheReading(_ example: (String, String, String, String)) throws {
        let result = try #require(JapaneseNameEvidence.likelyName(surface: example.0,
            annotationReading: example.1, context: example.2))
        #expect(result.reading == example.3)
        #expect(result.glosses.isEmpty)
    }

    @Test(arguments: [
        ("恵那", "恵那"),
        ("恵那", "恵那！"),
        ("新篇", "この新篇を読む"),
        ("新篇", "新篇！"),
        ("恵那", "あ恵那市に行く"),
        ("恵那", "あ東恵那！"),
        ("山田", "山田さんぽ"),
        ("にき", "いいとこにきた"),
        ("恵", "あ恵！"),
        ("々々", "あ々々！"),
        ("山田太郎丸", "あ山田太郎丸！"),
        ("恵那", "あ別人！")
    ])
    func ordinaryOrPartialTokensStayUnclassified(_ example: (String, String)) {
        #expect(JapaneseNameEvidence.likelyName(surface: example.0, annotationReading: "えな",
            context: example.1) == nil)
    }

    @Test func missingOrUnboundedContextStaysUnclassified() {
        #expect(JapaneseNameEvidence.likelyName(surface: "恵那", annotationReading: "えな", context: nil) == nil)
        #expect(JapaneseNameEvidence.likelyName(surface: "恵那", annotationReading: "えな",
            context: "あ恵那！" + String(repeating: "あ", count: 600)) == nil)
    }
}

@MainActor
struct NameReaderLookupTests {
    @Test func lookupMissUsesTheSelectedWordsContext() async throws {
        let fixture = try NameReaderFixture()
        let model = fixture.model(result: nil)
        await model.handleWordTap(at: .zero, on: fixture.page).value
        #expect(model.dictionaryResult?.status == .likelyName)
        #expect(model.dictionaryResult?.word == "恵那")
        #expect(model.dictionaryResult?.reading == "")
        #expect(model.showDefinitionPopover)
        model.dismissPopover()
    }

    @Test(arguments: [DictionaryStatus.found, .unavailable])
    func aRealDefinitionOrDictionaryFailureIsNeverReplaced(status: DictionaryStatus) async throws {
        let fixture = try NameReaderFixture()
        let original = DictionaryResult(word: "恵那", reading: "", glosses: status == .found
            ? [Gloss(definition: "Existing dictionary meaning", partOfSpeech: ["proper noun"])] : [],
            source: .local, status: status)
        let model = fixture.model(result: original)
        await model.handleWordTap(at: .zero, on: fixture.page).value
        #expect(model.dictionaryResult?.status == status)
        #expect(model.dictionaryResult?.glosses.first?.definition == original.glosses.first?.definition)
        model.dismissPopover()
    }
}

@MainActor
private struct NameReaderFixture {
    let persistence = PersistenceController(inMemory: true)
    let pdf: PDFDocument
    let page: PDFPage
    let word: TokenizedWord

    init() throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 600)).pdfData { context in
            context.beginPage()
            ("あ 恵那 いいとこにきた" as NSString).draw(at: CGPoint(x: 40, y: 40),
                withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
        }
        pdf = try #require(PDFDocument(data: data))
        page = try #require(pdf.page(at: 0))
        let selection = try #require(pdf.findString("恵那", withOptions: []).first)
        word = TokenizedWord(surface: "恵那", lemma: nil, bounds: selection.bounds(for: page), selection: selection,
                             annotationReading: nil, context: "あ恵那 いいとこにきた")
    }

    func model(result: DictionaryResult?) -> PDFReaderViewModel {
        let document = Document(context: persistence.container.viewContext)
        document.id = UUID()
        document.title = "Name lookup fixture"
        document.fileName = "fixture.pdf"
        document.currentPage = 0
        document.zoomLevel = 1
        let model = PDFReaderViewModel(document: document, documentService: NameDocumentService(),
            tokenizerService: NameTokenizer(word: word), dictionaryService: NameDictionary(result: result))
        model.pdfDocument = pdf
        return model
    }
}

private struct NameTokenizer: TokenizerService {
    let word: TokenizedWord
    func tokenizeWord(at point: CGPoint, on page: PDFPage) async -> TokenizedWord? { word }
    func refineSelection(_ selection: PDFSelection) async -> TokenizedWord? { word }
}

private struct NameDictionary: DictionaryService {
    let result: DictionaryResult?
    func lookup(_ word: String, lemma: String?) async -> DictionaryResult? { result }
}

private struct NameDocumentService: DocumentService {
    func importDocument(from url: URL) async throws -> Document { throw DocumentServiceError.invalidPDFFile }
    func fetchAllDocuments() async throws -> [Document] { [] }
    func deleteDocument(_ id: UUID) async throws {}
    func updateReadingPosition(_ id: UUID, page: Int, zoom: CGFloat) async throws {}
}
