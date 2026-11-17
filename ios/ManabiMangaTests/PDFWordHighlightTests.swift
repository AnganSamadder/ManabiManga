import Testing
import UIKit
import PDFKit
import SwiftUI
@testable import ManabiManga

@MainActor
struct PDFWordHighlightTests {
    @Test func roundedGrayOverlayIncludesRubyAndLeavesNativeSelectionUnused() throws {
        let fixture = try HighlightFixture()
        let coordinator = fixture.wrapper.makeCoordinator()
        defer { coordinator.stopTrackingSelection() }
        coordinator.updateSelection(in: fixture.view)

        let overlay = try #require(fixture.view.subviews.first { $0.accessibilityIdentifier == "reader.word-highlight" })
        let layer = try #require(overlay.layer as? CAShapeLayer)
        let path = try #require(layer.path)
        let visual = fixture.view.convert(fixture.visualBounds, from: fixture.page)
        let expected = visual.insetBy(dx: -3, dy: -3)
        #expect(path.boundingBoxOfPath == expected)
        #expect(path.contains(CGPoint(x: expected.minX + 0.2, y: expected.minY + 0.2)) == false)
        #expect(path.contains(CGPoint(x: expected.midX, y: expected.minY + 0.5)))
        #expect(overlay.isUserInteractionEnabled == false)
        #expect(overlay.accessibilityElementsHidden)
        #expect(fixture.view.highlightedSelections?.isEmpty != false)

        let color = UIColor(cgColor: try #require(layer.fillColor))
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        #expect(color.getRed(&red, green: &green, blue: &blue, alpha: &alpha))
        #expect(red == green && green == blue)
        #expect(alpha > 0 && alpha < 0.4)
        #expect(red * alpha + (1 - alpha) > 0.8, "The fill must remain light gray on a white manga page")
        #expect(red * alpha < 0.2, "Black glyphs must remain dark under the translucent fill")
    }

    @Test(arguments: [0, 90, 180, 270])
    func rotatedAndZoomedPagesKeepThreePointPadding(rotation: Int) throws {
        let fixture = try HighlightFixture(rotation: rotation)
        let coordinator = fixture.wrapper.makeCoordinator()
        defer { coordinator.stopTrackingSelection() }
        for scale: CGFloat in [0.8, 1.6] {
            fixture.view.scaleFactor = scale
            coordinator.updateSelection(in: fixture.view)
            let overlay = try #require(fixture.view.subviews.first { $0.accessibilityIdentifier == "reader.word-highlight" })
            let layer = try #require(overlay.layer as? CAShapeLayer)
            let rendered = try #require(layer.path).boundingBoxOfPath
            let converted = fixture.view.convert(fixture.visualBounds, from: fixture.page)
            #expect(abs(converted.minX - rendered.minX - 3) < 0.001)
            #expect(abs(converted.minY - rendered.minY - 3) < 0.001)
            #expect(abs(rendered.maxX - converted.maxX - 3) < 0.001)
            #expect(abs(rendered.maxY - converted.maxY - 3) < 0.001)
        }
    }

    @Test func separateVisualFragmentsDoNotPaintTheGapBetweenLines() throws {
        let fixture = try HighlightFixture()
        let first = CGRect(x: 80, y: 350, width: 30, height: 55)
        let second = CGRect(x: 170, y: 250, width: 30, height: 55)
        var wrapper = fixture.wrapper
        wrapper.selectedWord = fixture.word(highlightBounds: [first, second])
        let coordinator = wrapper.makeCoordinator()
        defer { coordinator.stopTrackingSelection() }
        coordinator.updateSelection(in: fixture.view)
        let overlay = try #require(fixture.view.subviews.first { $0.accessibilityIdentifier == "reader.word-highlight" })
        let layer = try #require(overlay.layer as? CAShapeLayer)
        let path = try #require(layer.path)
        let a = fixture.view.convert(first, from: fixture.page)
        let b = fixture.view.convert(second, from: fixture.page)
        #expect(path.contains(CGPoint(x: a.midX, y: a.midY)))
        #expect(path.contains(CGPoint(x: b.midX, y: b.midY)))
        #expect(path.contains(CGPoint(x: (a.midX + b.midX) / 2, y: (a.midY + b.midY) / 2)) == false)
    }

    @Test(arguments: ["dismiss", "page", "stop", "outside"])
    func selectionOverlayIsRemovedWhenReadingContextEnds(_ action: String) throws {
        let fixture = try HighlightFixture()
        var wrapper = fixture.wrapper
        let coordinator = wrapper.makeCoordinator()
        defer { coordinator.stopTrackingSelection() }
        coordinator.updateSelection(in: fixture.view)
        try #require(fixture.view.subviews.contains { $0.accessibilityIdentifier == "reader.word-highlight" })
        switch action {
        case "dismiss":
            wrapper.selectedWord = nil
            coordinator.parent = wrapper
            coordinator.updateSelection(in: fixture.view)
        case "page":
            coordinator.handlePageChanged(Notification(name: .PDFViewPageChanged, object: fixture.view))
        case "outside":
            coordinator.handleTap(at: CGPoint(x: -100, y: -100), in: fixture.view)
        default:
            coordinator.stopTrackingSelection()
        }
        #expect(fixture.view.subviews.contains { $0.accessibilityIdentifier == "reader.word-highlight" } == false)
        #expect(fixture.view.highlightedSelections?.isEmpty != false)
    }
}

@MainActor
private struct HighlightFixture {
    let document: PDFDocument
    let page: PDFPage
    let selection: PDFSelection
    let visualBounds: CGRect
    let view: PDFView

    init(rotation: Int = 0) throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 600)).pdfData { context in
            context.beginPage()
            ("日本" as NSString).draw(at: CGPoint(x: 100, y: 120), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
        }
        document = try #require(PDFDocument(data: data))
        page = try #require(document.page(at: 0))
        selection = try #require(document.findString("日本", withOptions: []).first)
        let body = selection.bounds(for: page)
        // The tokenizer supplies a visual fragment enclosing body and its small ruby.
        visualBounds = body.union(CGRect(x: body.maxX + 2, y: body.minY, width: 8, height: body.height))
        page.setBounds(CGRect(x: 15, y: 20, width: 370, height: 560), for: .cropBox)
        page.rotation = rotation
        view = PDFView(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        view.displayMode = .singlePage
        view.document = document
        view.autoScales = false
        view.minScaleFactor = 0.5
        view.maxScaleFactor = 3
        view.scaleFactor = 1
        view.go(to: page)
        view.layoutIfNeeded()
    }

    func word(highlightBounds: [CGRect]? = nil) -> TokenizedWord {
        TokenizedWord(surface: "日本", lemma: nil, bounds: selection.bounds(for: page), selection: selection,
                      highlightBounds: highlightBounds ?? [visualBounds])
    }

    var wrapper: PDFViewWrapper {
        PDFViewWrapper(document: document, currentPage: .constant(0), zoomLevel: .constant(1), selectedWord: word())
    }
}
