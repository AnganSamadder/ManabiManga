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
        let fixture = try HighlightFixture(precedingBlankPage: action == "page")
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
            fixture.view.go(to: try #require(fixture.document.page(at: 0)))
            coordinator.handlePageChanged(Notification(name: .PDFViewPageChanged, object: fixture.view))
        case "outside":
            coordinator.handleTap(at: CGPoint(x: -100, y: -100), in: fixture.view)
        default:
            coordinator.stopTrackingSelection()
        }
        #expect(fixture.view.subviews.contains { $0.accessibilityIdentifier == "reader.word-highlight" } == false)
        #expect(fixture.view.highlightedSelections?.isEmpty != false)
    }

    @Test func samePageNotificationKeepsTheSelection() async throws {
        let fixture = try HighlightFixture()
        var wrapper = fixture.wrapper
        var pageChanges = 0
        wrapper.onPageChange = { pageChanges += 1 }
        let coordinator = wrapper.makeCoordinator()
        defer { coordinator.stopTrackingSelection() }
        coordinator.updateSelection(in: fixture.view)
        let overlay = try #require(fixture.view.subviews.first { $0.accessibilityIdentifier == "reader.word-highlight" })

        coordinator.handlePageChanged(Notification(name: .PDFViewPageChanged, object: fixture.view))
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        #expect(overlay.superview === fixture.view)
        #expect(pageChanges == 0)
    }

    @Test(arguments: [0, 90])
    func fixedLeafUsesSourcePageForLookupAndHighlight(rotation: Int) throws {
        let fixture = try HighlightFixture(rotation: rotation, precedingBlankPage: true)
        var tappedPage: PDFPage?
        var tappedPoint: CGPoint?
        var wrapper = fixture.wrapper
        wrapper.fixedPageIndex = 1
        wrapper.onWordTap = { point, page in
            tappedPoint = point
            tappedPage = page
        }
        let coordinator = wrapper.makeCoordinator()
        let view = PDFViewWrapper.ReaderPDFView(frame: fixture.view.frame)
        coordinator.updateView(view, with: wrapper)
        defer { PDFViewWrapper.dismantleUIView(view, coordinator: coordinator) }
        view.layoutIfNeeded()
        coordinator.updateSelection(in: view)

        let displayedPage = try #require(view.currentPage)
        #expect(view.document?.pageCount == 1)
        #expect(view.isUsingPageViewController == false)
        #expect(view.canGoToNextPage == false)
        #expect(view.canGoToPreviousPage == false)
        #expect(fixture.document.pageCount == 2)
        #expect(fixture.page.document === fixture.document)
        #expect(displayedPage !== fixture.page)
        #expect(displayedPage.rotation == fixture.page.rotation)
        #expect(displayedPage.bounds(for: .cropBox) == fixture.page.bounds(for: .cropBox))

        let overlay = try #require(view.subviews.first { $0.accessibilityIdentifier == "reader.word-highlight" })
        let path = try #require((overlay.layer as? CAShapeLayer)?.path)
        let visual = view.convert(fixture.visualBounds, from: displayedPage)
        #expect(path.boundingBoxOfPath == visual.insetBy(dx: -3, dy: -3))
        coordinator.handleTap(at: CGPoint(x: visual.midX, y: visual.midY), in: view)
        #expect(tappedPage === fixture.page)
        let sourcePoint = try #require(tappedPoint)
        #expect(abs(sourcePoint.x - fixture.visualBounds.midX) < 0.01)
        #expect(abs(sourcePoint.y - fixture.visualBounds.midY) < 0.01)
    }

    @Test func fixedLeafZoomFocusesTheLeafWithoutPublishingReadingPosition() async throws {
        let fixture = try HighlightFixture(precedingBlankPage: true)
        var pageWrites = 0
        var zoomWrites = 0
        var focusCount = 0
        var pageChanges = 0
        let wrapper = PDFViewWrapper(
            document: fixture.document,
            currentPage: Binding(get: { 0 }, set: { _ in pageWrites += 1 }),
            zoomLevel: Binding(get: { 1 }, set: { _ in zoomWrites += 1 }),
            fixedPageIndex: 1,
            onPageChange: { pageChanges += 1 },
            onLeafFocus: { focusCount += 1 }
        )
        let coordinator = wrapper.makeCoordinator()
        let view = PDFViewWrapper.ReaderPDFView(frame: fixture.view.frame)
        coordinator.updateView(view, with: wrapper)
        defer { PDFViewWrapper.dismantleUIView(view, coordinator: coordinator) }
        view.layoutIfNeeded()
        let fit = view.scaleFactor
        try #require(fit > 0)
        let gesture = UITapGestureRecognizer()
        view.addGestureRecognizer(gesture)
        coordinator.handleDoubleTap(gesture)
        #expect(view.scaleFactor > fit * 1.5)
        #expect(focusCount == 1)
        coordinator.handlePageChanged(Notification(name: .PDFViewPageChanged, object: view))
        coordinator.handleScaleChanged(Notification(name: .PDFViewScaleChanged, object: view))
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        #expect(pageWrites == 0)
        #expect(zoomWrites == 0)
        #expect(pageChanges == 0)
    }

    @Test(arguments: [false, true], [0, 90])
    func edgeToEdgeFitsTheWholeRotatedPageAndUsesSystemMatte(fixedLeaf: Bool, rotation: Int) async throws {
        let fixture = try HighlightFixture(rotation: rotation, precedingBlankPage: true)
        var wrapper = fixture.wrapper
        wrapper.edgeToEdge = true
        wrapper.fixedPageIndex = fixedLeaf ? 1 : nil
        let coordinator = wrapper.makeCoordinator()
        let host = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 700, height: 700))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        let view = PDFViewWrapper.ReaderPDFView(frame: .zero)
        host.view.addSubview(view)
        coordinator.updateView(view, with: wrapper)
        defer { PDFViewWrapper.dismantleUIView(view, coordinator: coordinator) }

        for size in [CGSize(width: 620, height: 190), CGSize(width: 310, height: 640)] {
            view.frame.size = size
            view.layoutIfNeeded()
            await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
            let page = try #require(view.currentPage)
            let paper = view.convert(page.bounds(for: view.displayBox), from: page)
            #expect(view.bounds.insetBy(dx: -1, dy: -1).contains(paper), "Page \(paper) extends beyond \(size)")
            #expect(min(abs(paper.width - size.width), abs(paper.height - size.height)) < 1)
            #expect(abs(paper.midX - view.bounds.midX) < 1, "Page positioned at \(paper)")
            #expect(abs(paper.midY - view.bounds.midY) < 1, "Page positioned at \(paper)")
            for style: UIUserInterfaceStyle in [.light, .dark] {
                view.overrideUserInterfaceStyle = style
                view.layoutIfNeeded()
                #expect(view.backgroundColor == (style == .light ? UIColor.white : UIColor.black))
            }
        }
    }

    @Test(arguments: [false, true])
    func panningTheZoomedLeftLeafAfterReadingTheRightLeafRestoresItUpright(deliberateZoom: Bool) async throws {
        let fixture = try HighlightFixture()
        let leftPage = try #require(fixture.page.copy() as? PDFPage)
        fixture.document.insert(leftPage, at: 1)
        let memory = ReaderViewportMemory()
        memory.setDocument(fixture.document)
        var currentPage = 0
        var definitionPage: PDFPage?
        let native = PDFViewWrapper(document: fixture.document,
                                    currentPage: Binding(get: { currentPage }, set: { currentPage = $0 }),
                                    zoomLevel: .constant(1), viewportMemory: memory)
        let host = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 640, height: 520))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }

        func open(_ wrapper: PDFViewWrapper, frame: CGRect) -> (PDFViewWrapper.ReaderPDFView, PDFViewWrapper.Coordinator) {
            let view = PDFViewWrapper.ReaderPDFView(frame: frame)
            host.view.addSubview(view)
            let coordinator = wrapper.makeCoordinator()
            coordinator.updateView(view, with: wrapper)
            view.layoutIfNeeded()
            return (view, coordinator)
        }

        func settleLayout() async {
            host.view.layoutIfNeeded()
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
        }

        var leftLeaf = native
        leftLeaf.fixedPageIndex = 1
        leftLeaf.onLeafFocus = { currentPage = 1 }
        let (left, leftCoordinator) = open(leftLeaf, frame: CGRect(x: 0, y: 0, width: 320, height: 450))
        defer { PDFViewWrapper.dismantleUIView(left, coordinator: leftCoordinator) }
        var rightLeaf = native
        rightLeaf.fixedPageIndex = 0
        rightLeaf.onWordTap = { _, page in
            currentPage = 0
            definitionPage = page
        }
        let (right, rightCoordinator) = open(rightLeaf, frame: CGRect(x: 320, y: 0, width: 320, height: 450))
        defer { PDFViewWrapper.dismantleUIView(right, coordinator: rightCoordinator) }
        await settleLayout()

        left.beginViewportPan()
        #expect(currentPage == 0, "Dragging a fitted leaf must leave spread navigation in control")
        let leftDisplayPage = try #require(left.currentPage)
        currentPage = 1
        left.restoreViewport(.init(zoom: 2, center: CGPoint(x: 200, y: 300)), on: leftDisplayPage)
        left.layoutIfNeeded()
        let leftZoom = left.scaleFactor / left.scaleFactorForSizeToFit
        try #require(abs(leftZoom - 2) < 0.05, "The left leaf reached \(leftZoom)× zoom")
        if deliberateZoom { left.noteZoom(active: true) }

        let rightDisplayPage = try #require(right.currentPage)
        let wordBounds = fixture.selection.bounds(for: fixture.page)
        let tap = right.convert(CGPoint(x: wordBounds.midX, y: wordBounds.midY), from: rightDisplayPage)
        rightCoordinator.handleTap(at: tap, in: right)
        try #require(currentPage == 0 && definitionPage === fixture.page)
        definitionPage = nil

        let middle = CGPoint(x: left.bounds.midX, y: left.bounds.midY)
        var ancestor = left.documentView ?? left.hitTest(middle, with: nil)
        while let view = ancestor, view !== left {
            if let scroll = view as? UIScrollView, scroll.maximumZoomScale > scroll.minimumZoomScale { break }
            ancestor = view.superview
        }
        let scroll = try #require(ancestor as? UIScrollView)
        let inset = scroll.adjustedContentInset
        let verticalRange = scroll.contentSize.height - scroll.bounds.height + inset.bottom + inset.top
        let offsetFromTop = scroll.contentOffset.y + inset.top
        let verticalFraction: CGFloat = offsetFromTop < verticalRange / 2 ? 0.65 : 0.35
        let offset = CGPoint(x: -inset.left + (scroll.contentSize.width - scroll.bounds.width + inset.right + inset.left) / 2,
                             y: -inset.top + verticalRange * verticalFraction)
        let beforePan = left.convert(middle, to: leftDisplayPage)
        left.beginViewportPan()
        scroll.setContentOffset(offset, animated: false)
        let afterPan = left.convert(middle, to: leftDisplayPage)
        try #require(abs(afterPan.y - beforePan.y) > 20)
        #expect(currentPage == 1)

        let (upright, uprightCoordinator) = open(native, frame: CGRect(x: 0, y: 0, width: 310, height: 500))
        defer { PDFViewWrapper.dismantleUIView(upright, coordinator: uprightCoordinator) }
        await settleLayout()
        #expect(upright.currentPage === leftPage)
        #expect(abs(upright.scaleFactor / upright.scaleFactorForSizeToFit - 2) < 0.05)
        let uprightCenter = upright.convert(CGPoint(x: upright.bounds.midX, y: upright.bounds.midY), to: leftPage)
        #expect(abs(uprightCenter.x - afterPan.x) < 2)
        #expect(abs(uprightCenter.y - afterPan.y) < 2)
    }

    @Test(arguments: [false, true])
    func pendingNativeNavigationExpiresOnModeSwitchOrDetach(detach: Bool) async throws {
        let fixture = try HighlightFixture(precedingBlankPage: true)
        var pageWrites = 0
        var wrapper = PDFViewWrapper(document: fixture.document,
                                     currentPage: Binding(get: { 0 }, set: { _ in pageWrites += 1 }),
                                     zoomLevel: .constant(1))
        let coordinator = wrapper.makeCoordinator()
        let view = PDFViewWrapper.ReaderPDFView(frame: fixture.view.frame)
        coordinator.updateView(view, with: wrapper)
        view.layoutIfNeeded()
        view.go(to: fixture.page)
        try #require(view.currentPage === fixture.page)
        coordinator.handlePageChanged(Notification(name: .PDFViewPageChanged, object: view))
        if detach {
            PDFViewWrapper.dismantleUIView(view, coordinator: coordinator)
        } else {
            wrapper.fixedPageIndex = 0
            coordinator.updateView(view, with: wrapper)
        }
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        #expect(pageWrites == 0)
    }

    @Test(arguments: [false, true])
    func focusedViewportSurvivesHandoffInEitherViewLifecycleOrder(incomingFirst: Bool) async throws {
        let fixture = try HighlightFixture(rotation: 90, precedingBlankPage: true)
        let memory = ReaderViewportMemory()
        memory.setDocument(fixture.document)
        let native = PDFViewWrapper(document: fixture.document, currentPage: .constant(1),
                                    zoomLevel: .constant(1), viewportMemory: memory)
        var leaf = native
        leaf.fixedPageIndex = 1

        let source = PDFViewWrapper.ReaderPDFView(frame: CGRect(x: 0, y: 0, width: 360, height: 450))
        let sourceCoordinator = leaf.makeCoordinator()
        sourceCoordinator.updateView(source, with: leaf)
        source.layoutIfNeeded()
        let sourcePage = try #require(source.currentPage)
        let target = CGPoint(x: 210, y: 330)
        source.restoreViewport(.init(zoom: 3, center: target), on: sourcePage)
        source.layoutIfNeeded()
        let actualCenter = source.convert(CGPoint(x: source.bounds.midX, y: source.bounds.midY), to: sourcePage)
        #expect(abs(actualCenter.x - target.x) < 2)
        #expect(abs(actualCenter.y - target.y) < 2)

        var adjacent = leaf
        adjacent.fixedPageIndex = 0
        let adjacentView = PDFViewWrapper.ReaderPDFView(frame: source.frame)
        let adjacentCoordinator = adjacent.makeCoordinator()
        adjacentCoordinator.updateView(adjacentView, with: adjacent)
        adjacentView.layoutIfNeeded()
        #expect(abs(adjacentView.scaleFactor - adjacentView.scaleFactorForSizeToFit) < 0.05)

        if !incomingFirst { PDFViewWrapper.dismantleUIView(source, coordinator: sourceCoordinator) }
        let recipient = PDFViewWrapper.ReaderPDFView(frame: CGRect(x: 0, y: 0, width: 310, height: 350))
        let host = UIViewController()
        let window = UIWindow(frame: recipient.bounds)
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.addSubview(recipient)
        let recipientCoordinator = native.makeCoordinator()
        recipientCoordinator.updateView(recipient, with: native)
        recipient.layoutIfNeeded()
        if incomingFirst { PDFViewWrapper.dismantleUIView(source, coordinator: sourceCoordinator) }
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        #expect(recipient.currentPage === fixture.page)
        #expect(abs(recipient.scaleFactor / recipient.scaleFactorForSizeToFit - 3) < 0.05)
        let restoredCenter = recipient.convert(CGPoint(x: recipient.bounds.midX, y: recipient.bounds.midY), to: fixture.page)
        #expect(abs(restoredCenter.x - actualCenter.x) < 2)
        #expect(abs(restoredCenter.y - actualCenter.y) < 2)

        PDFViewWrapper.dismantleUIView(recipient, coordinator: recipientCoordinator)
        PDFViewWrapper.dismantleUIView(adjacentView, coordinator: adjacentCoordinator)
        let replacement = try HighlightFixture(precedingBlankPage: true)
        memory.setDocument(replacement.document)
        let newDocument = PDFViewWrapper(document: replacement.document, currentPage: .constant(1),
                                         zoomLevel: .constant(1), fixedPageIndex: 1, viewportMemory: memory)
        let replacementView = PDFViewWrapper.ReaderPDFView(frame: source.frame)
        let replacementCoordinator = newDocument.makeCoordinator()
        replacementCoordinator.updateView(replacementView, with: newDocument)
        replacementView.layoutIfNeeded()
        defer { PDFViewWrapper.dismantleUIView(replacementView, coordinator: replacementCoordinator) }
        #expect(abs(replacementView.scaleFactor - replacementView.scaleFactorForSizeToFit) < 0.05)
    }

    @Test(arguments: [false, true], [false, true])
    func temporaryTabletopClampingPreservesUprightCenter(panVertically: Bool, edgeToEdge: Bool) async throws {
        let fixture = try HighlightFixture()
        let memory = ReaderViewportMemory()
        memory.setDocument(fixture.document)
        let wrapper = PDFViewWrapper(document: fixture.document, currentPage: .constant(0),
                                     zoomLevel: .constant(1), edgeToEdge: edgeToEdge, viewportMemory: memory)
        let host = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 700))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }

        func open(_ size: CGSize) -> (PDFViewWrapper.ReaderPDFView, PDFViewWrapper.Coordinator) {
            let view = PDFViewWrapper.ReaderPDFView(frame: CGRect(origin: .zero, size: size))
            host.view.addSubview(view)
            let coordinator = wrapper.makeCoordinator()
            coordinator.updateView(view, with: wrapper)
            return (view, coordinator)
        }

        func settleLayout(_ view: PDFView) async {
            view.layoutIfNeeded()
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
        }

        func center(_ view: PDFView) -> CGPoint {
            view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: fixture.page)
        }

        func zoom(_ view: PDFView) -> CGFloat {
            let paper = fixture.page.bounds(for: view.displayBox)
            let fit = edgeToEdge ? min(view.bounds.width / paper.width, view.bounds.height / paper.height) : view.scaleFactorForSizeToFit
            return view.scaleFactor / fit
        }

        let uprightSize = CGSize(width: 300, height: 580)
        let (upright, uprightCoordinator) = open(uprightSize)
        let target = CGPoint(x: 130, y: 290)
        upright.restoreViewport(.init(zoom: 2, center: target), on: fixture.page)
        await settleLayout(upright)
        let original = center(upright)
        try #require(abs(original.x - target.x) < 2)
        PDFViewWrapper.dismantleUIView(upright, coordinator: uprightCoordinator)
        upright.removeFromSuperview()

        let (tabletop, tabletopCoordinator) = open(CGSize(width: 390, height: 180))
        await settleLayout(tabletop)
        let displayedWidth = tabletop.convert(fixture.page.bounds(for: .cropBox), from: fixture.page).width
        try #require(displayedWidth < tabletop.bounds.width)
        try #require(abs(center(tabletop).x - original.x) > 30)
        #expect(abs(zoom(tabletop) - 2) < 0.05)
        var expectedY = original.y
        if panVertically {
            let middle = CGPoint(x: tabletop.bounds.midX, y: tabletop.bounds.midY)
            var ancestor = tabletop.hitTest(middle, with: nil)
            while let view = ancestor {
                if let scroll = view as? UIScrollView, scroll.maximumZoomScale > scroll.minimumZoomScale { break }
                ancestor = view.superview
            }
            let scroll = try #require(ancestor as? UIScrollView)
            let inset = scroll.adjustedContentInset
            let minY = -inset.top
            let maxY = scroll.contentSize.height - scroll.bounds.height + inset.bottom
            let delta: CGFloat = maxY - scroll.contentOffset.y > scroll.contentOffset.y - minY ? 36 : -36
            let offset = CGPoint(x: scroll.contentOffset.x, y: scroll.contentOffset.y + delta)
            try #require((minY...maxY).contains(offset.y))
            tabletop.beginViewportPan()
            scroll.setContentOffset(offset, animated: false)
            expectedY = center(tabletop).y
            try #require(abs(expectedY - original.y) > 20)
        }
        PDFViewWrapper.dismantleUIView(tabletop, coordinator: tabletopCoordinator)
        tabletop.removeFromSuperview()

        let (returned, returnedCoordinator) = open(uprightSize)
        defer { PDFViewWrapper.dismantleUIView(returned, coordinator: returnedCoordinator) }
        await settleLayout(returned)
        #expect(abs(zoom(returned) - 2) < 0.05)
        #expect(abs(center(returned).x - original.x) < 2)
        #expect(abs(center(returned).y - expectedY) < 2)
    }

    @Test(arguments: ["fold", "external override", "replaced document", "unconfirmed page"])
    func sharedNavigationCommitsOnlyConfirmedCurrentDocumentTurns(event: String) async throws {
        let fixture = try HighlightFixture(precedingBlankPage: true)
        let memory = ReaderViewportMemory()
        memory.setDocument(fixture.document)
        var current = 0
        var changes = 0
        let binding = Binding(get: { current }, set: {
            current = $0
            memory.cancelPendingNavigation()
        })
        let wrapper = PDFViewWrapper(document: fixture.document, currentPage: binding, zoomLevel: .constant(1),
                                     viewportMemory: memory, onPageChange: { changes += 1 })
        let coordinator = wrapper.makeCoordinator()
        let view = PDFViewWrapper.ReaderPDFView(frame: fixture.view.frame)
        coordinator.updateView(view, with: wrapper)
        view.layoutIfNeeded()
        view.go(to: fixture.page)
        try #require(view.currentPage === fixture.page)
        coordinator.handlePageChanged(Notification(name: .PDFViewPageChanged, object: view))
        switch event {
        case "external override":
            binding.wrappedValue = 1
            binding.wrappedValue = 0
        case "replaced document":
            memory.setDocument(PDFDocument())
        case "unconfirmed page":
            view.go(to: try #require(fixture.document.page(at: 0)))
        default:
            break
        }
        PDFViewWrapper.dismantleUIView(view, coordinator: coordinator)
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        #expect(current == (event == "fold" ? 1 : 0))
        #expect(changes == (event == "fold" ? 1 : 0))
    }
}

@MainActor
private struct HighlightFixture {
    let document: PDFDocument
    let page: PDFPage
    let selection: PDFSelection
    let visualBounds: CGRect
    let view: PDFView

    init(rotation: Int = 0, precedingBlankPage: Bool = false) throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 600)).pdfData { context in
            if precedingBlankPage { context.beginPage() }
            context.beginPage()
            ("日本" as NSString).draw(at: CGPoint(x: 100, y: 120), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
        }
        document = try #require(PDFDocument(data: data))
        page = try #require(document.page(at: precedingBlankPage ? 1 : 0))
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
        PDFViewWrapper(document: document, currentPage: .constant(document.index(for: page)),
                       zoomLevel: .constant(1), selectedWord: word())
    }
}
