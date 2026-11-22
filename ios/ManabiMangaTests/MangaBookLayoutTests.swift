import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import ManabiManga

struct MangaBookLayoutTests {
    @Test(arguments: [MangaFirstPageLayout.cover, .rightHandPage])
    func bothFirstPageLayoutsKeepEveryLeafReachable(layout: MangaFirstPageLayout) {
        for count in 1...9 {
            var seen: [Int] = []
            var current: Int? = 0
            var previous: Int?
            while let page = current {
                let spread = MangaSpread(page: page, count: count, firstPageLayout: layout)
                #expect(spread.first == page)
                #expect(spread.previous == previous)
                #expect(spread.isCover == (page == 0 && layout == .cover))
                #expect(spread.second == (spread.isCover || page + 1 >= count ? nil : page + 1))
                seen.append(page)
                if let second = spread.second {
                    seen.append(second)
                    #expect(MangaSpread(page: second, count: count, firstPageLayout: layout) == spread)
                }
                previous = page
                current = spread.next
            }
            #expect(seen == Array(0..<count))
        }
    }

    @Test(arguments: ["Cover", " FRONT-cover ", "Ｆｒｏｎｔ　Ｃｏｖｅｒ", "表紙", "カバー"])
    func automaticLayoutRecognizesCoverLabels(label: String) {
        #expect(MangaFirstPageLayout.automatic(firstPageLabel: label) == .cover)
    }

    @Test(arguments: [nil, "1", "i", "", "Back Cover", "Cover Story"] as [String?])
    func automaticLayoutPairsUnlabeledAndOrdinaryPages(label: String?) {
        #expect(MangaFirstPageLayout.automatic(firstPageLabel: label) == .rightHandPage)
    }

    @MainActor @Test func firstPageOverrideSurvivesReopeningOnlyForItsDocument() throws {
        let preferencesName = "MangaBookLayoutTests.\(UUID().uuidString)"
        let preferences = try #require(UserDefaults(suiteName: preferencesName))
        defer { preferences.removePersistentDomain(forName: preferencesName) }
        let persistence = PersistenceController(inMemory: true)
        let context = persistence.container.viewContext
        let document = ManabiManga.Document(context: context)
        document.id = UUID()
        document.currentPage = 2
        let otherDocument = ManabiManga.Document(context: context)
        otherDocument.id = UUID()

        let pdf = PDFDocument()
        pdf.insert(CoverPage(), at: 0)
        pdf.insert(PDFPage(), at: 1)
        pdf.insert(PDFPage(), at: 2)

        let model = PDFReaderViewModel(document: document, firstPageLayoutDefaults: preferences)
        model.pdfDocument = pdf
        #expect(model.firstPageLayout == .cover)
        model.setFirstPageLayout(.rightHandPage)
        #expect(model.firstPageLayout == .rightHandPage)
        #expect(model.currentPage == 2)

        let reopened = PDFReaderViewModel(document: document, firstPageLayoutDefaults: preferences)
        reopened.pdfDocument = pdf
        #expect(reopened.firstPageLayout == .rightHandPage)
        #expect(reopened.currentPage == 2)

        let other = PDFReaderViewModel(document: otherDocument, firstPageLayoutDefaults: preferences)
        other.pdfDocument = pdf
        #expect(other.firstPageLayout == .cover)
    }

    @Test func layoutUsesThePhysicalFoldEvenWhenToolbarMovesTheCanvas() {
        let size = CGSize(width: 840, height: 640)
        let fold = CGRect(x: 470, y: -20, width: 36, height: 680)
        #expect(MangaBookLayout(size: size, division: fold, posture: .partiallyOpen, compactHeight: false)
                == .book(left: CGRect(x: 0, y: 0, width: 470, height: 640),
                         right: CGRect(x: 506, y: 0, width: 334, height: 640), folded: true))
        let tabletop = CGRect(x: -20, y: 280, width: 900, height: 40)
        #expect(MangaBookLayout(size: size, division: tabletop, posture: .partiallyOpen, compactHeight: false)
                == .tabletop(page: CGRect(x: 0, y: 0, width: 840, height: 280),
                             desk: CGRect(x: 0, y: 320, width: 840, height: 320)))
        let sliver = CGRect(x: -4, y: 0, width: 16, height: 640)
        #expect(MangaBookLayout(size: size, division: sliver, posture: .partiallyOpen, compactHeight: false)
                == .single(CGRect(x: 12, y: 0, width: 828, height: 640)))
    }

    @Test func flatWideCanvasFitsTwoLeavesAndPortraitOrCompactFitsOne() {
        let size = CGSize(width: 880, height: 640)
        let layout = MangaBookLayout(size: size, division: nil, posture: .fullyOpen, compactHeight: false)
        guard case let .book(left, right, folded) = layout else {
            Issue.record("Expected a spread in the unfolded landscape window")
            return
        }
        #expect(!folded && left.width == right.width && right.maxX == size.width)
        for (bounds, posture, compact) in [(CGSize(width: 669, height: 880), DuoPosture.fullyOpen, false),
                                            (size, .closed, false), (size, .unavailable, false), (size, .unavailable, true)] {
            #expect(MangaBookLayout(size: bounds, division: nil, posture: posture, compactHeight: compact)
                    == .single(CGRect(origin: .zero, size: bounds)))
        }
    }
    @Test func cameraInMatteKeepsTheOriginalPaperCenter() {
        let frame = CGRect(x: 0, y: 0, width: 932, height: 430)
        let paper = CGSize(width: 500, height: 700)
        for x: CGFloat in [0, 878] {
            let camera = CGRect(x: x, y: 175, width: 54, height: 80)
            #expect(MangaPaperLayout.viewport(in: frame, page: paper, occlusions: [camera]) == frame)
        }
    }

    @Test func movingThePageClearOfOneObstructionKeepsItClearOfTheOther() {
        let frame = CGRect(x: 0, y: 0, width: 100, height: 50)
        let left = CGRect(x: 0, y: 0, width: 9, height: 50)
        let right = CGRect(x: 85, y: 0, width: 15, height: 50)
        for obstacles in [[left, right], [right, left]] {
            let viewport = MangaPaperLayout.viewport(in: frame, page: CGSize(width: 80, height: 50),
                                                    occlusions: obstacles)
            #expect(viewport == CGRect(x: 9, y: 0, width: 76, height: 50))
        }
    }

    @Test func obstructionOverPrintKeepsTheLargestUncroppedSheet() {
        let frame = CGRect(x: 0, y: 0, width: 500, height: 700)
        let camera = CGRect(x: 205, y: 0, width: 90, height: 40)
        let viewport = MangaPaperLayout.viewport(in: frame, page: frame.size, occlusions: [camera])
        #expect(viewport == CGRect(x: 0, y: 40, width: 500, height: 660))
        #expect(viewport.intersection(camera).isEmpty)
    }

    @Test func coldOpenUsesInactiveFoldAndKeepsCamerasOutOfTheBook() {
        let size = CGSize(width: 900, height: 640)
        let hinge = CGRect(x: 470, y: 0, width: 0, height: 640)
        let camera = CGRect(x: 890, y: 0, width: 10, height: 60)
        let layout = MangaBookLayout(size: size, division: nil, posture: .unavailable, compactHeight: false,
                                     flatDivision: hinge, occlusions: [camera])
        guard case let .book(left, right, folded) = layout else {
            Issue.record("Expected a spread on the flat inner display")
            return
        }
        #expect(!folded && left.maxX == 468 && right.minX == 472)
        #expect(left.union(right).intersection(camera).isEmpty)
    }

}

private final class CoverPage: PDFPage {
    override var label: String? { "Front Cover" }
}
