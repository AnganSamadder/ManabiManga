//
//  PDFViewWrapper.swift
//  ManabiManga
//
//  UIViewRepresentable wrapper for PDFKit's PDFView
//  Configured for manga reading with right-to-left page swiping
//

import SwiftUI
import PDFKit

@MainActor
final class ReaderViewportMemory {
    struct Viewport {
        let zoom: CGFloat
        let center: CGPoint
    }

    private weak var document: PDFDocument?
    private weak var activeView: PDFViewWrapper.ReaderPDFView?
    private weak var activePage: PDFPage?
    private var pageIndex: Int?
    private var savedViewport: Viewport?
    private var pendingNavigation: (source: UUID, request: UUID)?

    func setDocument(_ document: PDFDocument?) {
        guard self.document !== document else { return }
        self.document = document
        activeView = nil
        activePage = nil
        pageIndex = nil
        savedViewport = nil
        cancelPendingNavigation()
    }

    func track(_ view: PDFViewWrapper.ReaderPDFView, page: PDFPage, index: Int, in document: PDFDocument) {
        guard self.document === document, activeView !== view || activePage !== page else { return }
        // SwiftUI may create the incoming viewer before it dismantles the outgoing one.
        if let activeView { release(activeView) }
        let restored = pageIndex == index ? savedViewport : nil
        pageIndex = index
        savedViewport = restored
        activeView = view
        activePage = page
        if let restored { view.restoreViewport(restored, on: page) }
    }

    func release(_ view: PDFViewWrapper.ReaderPDFView) {
        guard activeView === view else { return }
        if let activePage, activePage === view.currentPage {
            savedViewport = view.viewport(on: activePage)
        }
        activeView = nil
        activePage = nil
    }

    func cancelPendingNavigation(from source: UUID? = nil) {
        if source == nil || pendingNavigation?.source == source { pendingNavigation = nil }
    }

    /// Hold a confirmed PDFKit page change across the main queue hop, even if its view is removed.
    func enqueueNavigation(from source: UUID, in document: PDFDocument, page: Binding<Int>,
                           previous: Int, next: Int, isConfirmed: @escaping () -> Bool,
                           onPageChange: (() -> Void)?) {
        guard self.document === document else { return }
        let request = UUID()
        pendingNavigation = (source, request)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.document === document, self.pendingNavigation?.request == request else { return }
            self.pendingNavigation = nil
            guard page.wrappedValue == previous, isConfirmed() else { return }
            page.wrappedValue = next
            onPageChange?()
        }
    }
}

struct PDFViewWrapper: UIViewRepresentable {
    private static let leafSwipeZoomLimit: CGFloat = 1.05

    let document: PDFDocument
    @Binding var currentPage: Int
    @Binding var zoomLevel: CGFloat
    var edgeToEdge = false
    var fixedPageIndex: Int? = nil
    var viewportMemory: ReaderViewportMemory? = nil
    var selectedWord: TokenizedWord? = nil
    var onWordTap: ((CGPoint, PDFPage) -> Void)?
    var onPageChange: (() -> Void)? = nil
    var onBlankTap: (() -> Void)? = nil
    var onSelectionBoundsChange: ((CGRect) -> Void)? = nil
    var onLeafSwipe: ((Bool) -> Void)? = nil
    var onLeafFocus: (() -> Void)? = nil
    
    func makeUIView(context: Context) -> ReaderPDFView {
        let pdfView = ReaderPDFView(frame: .zero)
        
        let coordinator = context.coordinator
        setupGestureRecognizers(for: pdfView, coordinator: coordinator)
        coordinator.updateView(pdfView, with: self)
        pdfView.delegate = coordinator
        
        NotificationCenter.default.addObserver(
            coordinator,
            selector: #selector(Coordinator.handleScaleChanged(_:)),
            name: .PDFViewScaleChanged,
            object: pdfView
        )
        
        NotificationCenter.default.addObserver(
            coordinator,
            selector: #selector(Coordinator.handlePageChanged(_:)),
            name: .PDFViewPageChanged,
            object: pdfView
        )

        return pdfView
    }
    
    func updateUIView(_ pdfView: ReaderPDFView, context: Context) {
        context.coordinator.updateView(pdfView, with: self)
    }

    static func dismantleUIView(_ pdfView: ReaderPDFView, coordinator: Coordinator) {
        coordinator.detach(from: pdfView)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }
    
    private func setupGestureRecognizers(for pdfView: PDFView, coordinator: Coordinator) {
        // Single tap gesture for word selection
        let tapGesture = UITapGestureRecognizer(
            target: coordinator,
            action: #selector(Coordinator.handleTap(_:))
        )
        tapGesture.cancelsTouchesInView = false
        tapGesture.numberOfTapsRequired = 1
        tapGesture.delegate = coordinator
        pdfView.addGestureRecognizer(tapGesture)
        
        // Double tap gesture for zoom toggle
        let doubleTapGesture = UITapGestureRecognizer(
            target: coordinator,
            action: #selector(Coordinator.handleDoubleTap(_:))
        )
        doubleTapGesture.numberOfTapsRequired = 2
        doubleTapGesture.delegate = coordinator
        pdfView.addGestureRecognizer(doubleTapGesture)
        
        // Make single tap wait for double tap to fail
        tapGesture.require(toFail: doubleTapGesture)
        
        coordinator.doubleTapGesture = doubleTapGesture

        for direction: UISwipeGestureRecognizer.Direction in [.left, .right] {
            let swipe = UISwipeGestureRecognizer(target: coordinator, action: #selector(Coordinator.handleLeafSwipe(_:)))
            swipe.direction = direction
            swipe.numberOfTouchesRequired = 1
            swipe.cancelsTouchesInView = false
            swipe.delegate = coordinator
            pdfView.addGestureRecognizer(swipe)
            coordinator.leafGestures.append(swipe)
        }

        // PDFKit applies the zoom. Remember a deliberate pinch and which leaf received it.
        let pinch = UIPinchGestureRecognizer(target: coordinator, action: #selector(Coordinator.handlePinch(_:)))
        pinch.cancelsTouchesInView = false
        pinch.delegate = coordinator
        pdfView.addGestureRecognizer(pinch)
    }

    final class ReaderPDFView: PDFView {
        private var showsFixedPage = false
        fileprivate private(set) var edgeToEdge = false
        private var fittedBounds: CGRect?
        private weak var fittedPage: PDFPage?
        private var previousFitScale: CGFloat?
        private weak var zoomedPage: PDFPage?
        private var pendingViewport: (page: PDFPage, viewport: ReaderViewportMemory.Viewport)?
        private var requestedViewport: (page: PDFPage, viewport: ReaderViewportMemory.Viewport)?
        private var pendingCenter: UUID?
        private weak var viewportPan: UIPanGestureRecognizer?
        private var viewportPanStart: CGPoint?
        weak var viewportCoordinator: Coordinator?

        override init(frame: CGRect) {
            super.init(frame: frame)
            displayMode = .singlePage
            displayDirection = .horizontal
            displaysRTL = true
            // Route word taps through our lookup without PDFKit's text-selection handles.
            isInMarkupMode = true
            backgroundColor = .black
            clipsToBounds = true
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: ReaderPDFView, _) in
                view.updatePaperMatte()
            }
        }

        required init?(coder: NSCoder) { nil }

        override func selectAll(_ sender: Any?) {}

        override var safeAreaInsets: UIEdgeInsets { edgeToEdge ? .zero : super.safeAreaInsets }

        private func updatePaperMatte() {
            backgroundColor = edgeToEdge && traitCollection.userInterfaceStyle != .dark ? .white : .black
        }

        func setDisplayDocument(_ document: PDFDocument?, fixedPage: Bool, edgeToEdge: Bool) {
            stopObservingViewportPan()
            if isUsingPageViewController == fixedPage {
                usePageViewController(!fixedPage, withViewOptions: nil)
            }
            showsFixedPage = fixedPage
            self.edgeToEdge = edgeToEdge
            displaysPageBreaks = !fixedPage && !edgeToEdge
            pageShadowsEnabled = !edgeToEdge
            updatePaperMatte()
            fittedBounds = nil
            fittedPage = nil
            previousFitScale = nil
            zoomedPage = nil
            cancelViewportRestore()
            autoScales = true
            self.document = document
            setNeedsLayout()
        }

        func restoreViewport(_ viewport: ReaderViewportMemory.Viewport, on page: PDFPage) {
            cancelViewportRestore()
            zoomedPage = page
            pendingViewport = (page, viewport)
            setNeedsLayout()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            retryPendingViewport()
        }

        func retryPendingViewport() {
            if pendingViewport != nil || fittedPage !== currentPage { setNeedsLayout() }
        }

        func noteZoom(active: Bool) {
            cancelViewportRestore()
            zoomedPage = active ? currentPage : nil
        }

        func cancelViewportRestore() {
            pendingViewport = nil
            requestedViewport = nil
            pendingCenter = nil
            viewportPanStart = nil
            if !showsFixedPage { stopObservingViewportPan() }
        }

        func finishPinch() {
            if let fit = fittedScale(of: self), scaleFactor <= fit * 1.001 { noteZoom(active: false) }
        }

        func viewport(on page: PDFPage) -> ReaderViewportMemory.Viewport? {
            viewport(on: page, fit: fittedScale(of: self), bounds: bounds)
        }

        private func viewport(on page: PDFPage, fit: CGFloat?, bounds: CGRect) -> ReaderViewportMemory.Viewport? {
            if pendingViewport?.page === page { return pendingViewport?.viewport }
            if let requestedViewport, requestedViewport.page === page {
                return viewportAfterPan(requestedViewport.viewport, on: page, bounds: bounds)
            }
            guard currentPage === page, zoomedPage === page, bounds.isFiniteAndVisible, let fit else { return nil }
            let zoom = scaleFactor / fit
            guard zoom.isFinite, zoom > 1.001 else { return nil }
            let center = convert(CGPoint(x: bounds.midX, y: bounds.midY), to: page)
            guard center.x.isFinite, center.y.isFinite else { return nil }
            return ReaderViewportMemory.Viewport(zoom: zoom, center: center)
        }

        override func layoutSubviews() {
            let resizedViewport: ReaderViewportMemory.Viewport?
            if let fittedPage, fittedPage === currentPage, let fittedBounds,
               fittedBounds.size != bounds.size {
                resizedViewport = viewport(on: fittedPage, fit: previousFitScale, bounds: fittedBounds)
            } else {
                resizedViewport = nil
            }
            super.layoutSubviews()
            guard bounds.isFiniteAndVisible, let page = currentPage,
                  let fit = fittedScale(of: self) else { return }
            if edgeToEdge {
                // The native pager nests two scroll views. Either one can inset
                // the paper under system chrome that the reader already handles.
                var ancestor: UIView? = zoomableScrollView()
                while let view = ancestor, view !== self {
                    if let scroll = view as? UIScrollView, scroll.contentInsetAdjustmentBehavior != .never {
                        scroll.contentInsetAdjustmentBehavior = .never
                    }
                    ancestor = view.superview
                }
            }
            let resized = fittedBounds?.size != bounds.size
            let pageChanged = fittedPage !== page
            let requestedViewport = pendingViewport?.page === page ? pendingViewport?.viewport : nil
            fittedBounds = bounds
            fittedPage = page
            previousFitScale = fit
            if let requestedViewport, scaleFactor > 0 {
                pendingViewport = nil
                applyViewport(requestedViewport, fit: fit, on: page)
            } else if let resizedViewport, !pageChanged {
                applyViewport(resizedViewport, fit: fit, on: page)
            } else if (showsFixedPage || edgeToEdge), resized || pageChanged {
                applyScaleLimits(to: self, fit: fit)
                scaleFactor = fit
            }
            if showsFixedPage, let scroll = zoomableScrollView() {
                observeViewportPan(scroll.panGestureRecognizer)
            }
            viewportCoordinator?.updateTrackedViewport(in: self)
        }

        private func applyViewport(_ viewport: ReaderViewportMemory.Viewport, fit: CGFloat, on page: PDFPage) {
            // A different aspect ratio can clamp the offset without changing where the reader wants to look.
            requestedViewport = (page, viewport)
            viewportPanStart = nil
            applyScaleLimits(to: self, fit: fit)
            scaleFactor = fit * min(4, viewport.zoom)
            if isUsingPageViewController {
                // The pager updates its page content insets after the outer PDFView layout finishes.
                let request = UUID()
                pendingCenter = request
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.pendingCenter == request else { return }
                    let recenter = { [weak self] in
                        guard let self, self.pendingCenter == request else { return }
                        self.layoutIfNeeded()
                        guard self.pendingCenter == request, self.currentPage === page else { return }
                        self.centerViewport(at: viewport.center, on: page)
                    }
                    recenter()
                    // PDFKit can normalize its insets again when the interface
                    // finishes rotating. A fresh pan, zoom or page turn cancels this request.
                    if let transition = self.window?.rootViewController?.transitionCoordinator,
                       transition.animate(alongsideTransition: nil, completion: { [weak self] _ in
                           recenter()
                           if self?.pendingCenter == request { self?.pendingCenter = nil }
                       }) { return }
                    if self.pendingCenter == request { self.pendingCenter = nil }
                }
            } else {
                centerViewport(at: viewport.center, on: page)
            }
        }

        private func centerViewport(at pagePoint: CGPoint, on page: PDFPage) {
            let center = CGPoint(x: bounds.midX, y: bounds.midY)
            if let scroll = zoomableScrollView() {
                observeViewportPan(scroll.panGestureRecognizer)
                let target = convert(convert(pagePoint, from: page), to: scroll)
                let middle = convert(center, to: scroll)
                let offset = CGPoint(x: scroll.contentOffset.x + target.x - middle.x,
                                     y: scroll.contentOffset.y + target.y - middle.y)
                scroll.setContentOffset(clampedOffset(offset, in: scroll), animated: false)
                return
            }
            let size = convert(bounds, to: page).size
            go(to: CGRect(x: pagePoint.x - size.width / 2, y: pagePoint.y - size.height / 2,
                          width: size.width, height: size.height), on: page)
        }

        private func zoomableScrollView() -> UIScrollView? {
            // PDFKit's pager leaves documentView unset. Hit-test the visible page
            // and use its zoomable scroll view instead of the outer page-turn scroll view.
            let center = CGPoint(x: bounds.midX, y: bounds.midY)
            var ancestor = documentView ?? hitTest(center, with: nil)
            while let view = ancestor, view !== self {
                if let scroll = view as? UIScrollView, scroll.maximumZoomScale > scroll.minimumZoomScale {
                    return scroll
                }
                ancestor = view.superview
            }
            return nil
        }

        private func observeViewportPan(_ pan: UIPanGestureRecognizer) {
            guard viewportPan !== pan else { return }
            stopObservingViewportPan()
            viewportPan = pan
            pan.addTarget(self, action: #selector(handleViewportPan(_:)))
        }

        fileprivate func stopObservingViewportPan() {
            viewportPan?.removeTarget(self, action: #selector(handleViewportPan(_:)))
            viewportPan = nil
            viewportPanStart = nil
        }

        @objc private func handleViewportPan(_ pan: UIPanGestureRecognizer) {
            if pan.state == .began { beginViewportPan() }
        }

        func beginViewportPan() {
            guard let scroll = viewportPan?.view as? UIScrollView else { return }
            if viewportPanStart == nil, requestedViewport != nil {
                pendingCenter = nil
                viewportPanStart = clampedOffset(scroll.contentOffset, in: scroll)
            }
            if showsFixedPage, let page = currentPage, zoomedPage === page,
               let fit = fittedScale(of: self), scaleFactor > fit * leafSwipeZoomLimit {
                viewportCoordinator?.focusLeaf(in: self)
            }
        }

        private func viewportAfterPan(_ requested: ReaderViewportMemory.Viewport, on page: PDFPage,
                                      bounds: CGRect) -> ReaderViewportMemory.Viewport {
            guard let start = viewportPanStart, let scroll = viewportPan?.view as? UIScrollView else { return requested }
            let offset = clampedOffset(scroll.contentOffset, in: scroll)
            let movedHorizontally = abs(offset.x - start.x) > 0.5
            let movedVertically = abs(offset.y - start.y) > 0.5
            guard movedHorizontally || movedVertically else { return requested }

            // Compare axes in the scroll view so a rotated page keeps the correct coordinate.
            let target = convert(convert(requested.center, from: page), to: scroll)
            let middle = convert(CGPoint(x: bounds.midX, y: bounds.midY), to: scroll)
            let center = CGPoint(x: movedHorizontally ? middle.x + offset.x - scroll.contentOffset.x : target.x,
                                 y: movedVertically ? middle.y + offset.y - scroll.contentOffset.y : target.y)
            return ReaderViewportMemory.Viewport(zoom: requested.zoom, center: convert(convert(center, from: scroll), to: page))
        }

        private func clampedOffset(_ offset: CGPoint, in scroll: UIScrollView) -> CGPoint {
            let inset = scroll.adjustedContentInset
            let maxX = max(-inset.left, scroll.contentSize.width - scroll.bounds.width + inset.right)
            let maxY = max(-inset.top, scroll.contentSize.height - scroll.bounds.height + inset.bottom)
            return CGPoint(x: min(maxX, max(-inset.left, offset.x)), y: min(maxY, max(-inset.top, offset.y)))
        }
    }

    private static func fittedScale(of pdfView: PDFView) -> CGFloat? {
        let fit = pdfView.scaleFactorForSizeToFit
        if (pdfView as? ReaderPDFView)?.edgeToEdge != true, fit.isFinite, fit > 0 { return fit }
        // Match the actual viewport and rotated display box without PDFKit's native margins.
        guard let page = pdfView.currentPage else { return nil }
        let bounds = page.bounds(for: pdfView.displayBox)
        let rotated = abs(page.rotation % 180) == 90
        let width = rotated ? bounds.height : bounds.width
        let height = rotated ? bounds.width : bounds.height
        guard width > 0, height > 0 else { return nil }
        let fallback = min(pdfView.bounds.width / width, pdfView.bounds.height / height)
        return fallback.isFinite && fallback > 0 ? fallback : nil
    }

    private static func applyScaleLimits(to pdfView: PDFView, fit: CGFloat) {
        // Raise the upper limit first when a resize exceeds the previous zoom range.
        if fit > pdfView.maxScaleFactor {
            pdfView.maxScaleFactor = fit * 4
            pdfView.minScaleFactor = fit
        } else {
            pdfView.minScaleFactor = fit
            pdfView.maxScaleFactor = fit * 4
        }
    }
    
    // MARK: - Coordinator
    
    class Coordinator: NSObject, PDFViewDelegate, UIGestureRecognizerDelegate {
        var parent: PDFViewWrapper
        var doubleTapGesture: UITapGestureRecognizer?
        var leafGestures: [UIGestureRecognizer] = []
        private var isUpdatingView = false
        private var isDismantled = false
        private let navigationSource = UUID()
        private var pendingPageChange: (from: Int, to: Int)?
        private var fixedSourcePage: PDFPage?
        private weak var pdfView: PDFView?
        private var displayLink: CADisplayLink?
        private var displayedSelection: PDFSelection?
        private var lastAnchorBounds: CGRect?
        private let highlightView = PDFWordHighlightView()

        // CADisplayLink retains its target. Keep that target from retaining the
        // coordinator so a disappearing reader cannot leave its tracking alive.
        private final class DisplayLinkTarget: NSObject {
            weak var coordinator: Coordinator?
            init(_ coordinator: Coordinator) { self.coordinator = coordinator }
            @objc func tick() { coordinator?.updateAnchorBounds() }
        }

        func updateView(_ pdfView: ReaderPDFView, with wrapper: PDFViewWrapper) {
            let documentChanged = parent.document !== wrapper.document
            let replaceDocument = self.pdfView !== pdfView || documentChanged
                || parent.fixedPageIndex != wrapper.fixedPageIndex || parent.edgeToEdge != wrapper.edgeToEdge
            if replaceDocument || parent.viewportMemory !== wrapper.viewportMemory {
                if let previousView = self.pdfView as? ReaderPDFView {
                    validatePendingNavigation(in: previousView)
                    parent.viewportMemory?.release(previousView)
                }
                if documentChanged || parent.viewportMemory !== wrapper.viewportMemory {
                    parent.viewportMemory?.cancelPendingNavigation(from: navigationSource)
                }
            }
            parent = wrapper
            pdfView.viewportCoordinator = self
            isUpdatingView = true
            defer { isUpdatingView = false }

            if replaceDocument {
                stopTrackingSelection()
                pendingPageChange = nil
                let fixedPage = wrapper.fixedPageIndex != nil
                leafGestures.forEach { $0.isEnabled = fixedPage }
                fixedSourcePage = nil
                if let index = wrapper.fixedPageIndex {
                    var leafDocument: PDFDocument?
                    if index >= 0, index < wrapper.document.pageCount,
                       let source = wrapper.document.page(at: index), let pageCopy = source.copy() as? PDFPage {
                        let leaf = PDFDocument()
                        leaf.insert(pageCopy, at: 0)
                        leafDocument = leaf
                        fixedSourcePage = source
                    }
                    pdfView.setDisplayDocument(leafDocument, fixedPage: true, edgeToEdge: wrapper.edgeToEdge)
                } else {
                    pdfView.setDisplayDocument(wrapper.document, fixedPage: false, edgeToEdge: wrapper.edgeToEdge)
                }
            }

            if wrapper.fixedPageIndex == nil {
                let target = wrapper.currentPage
                let shownIndex = pdfView.currentPage.map { wrapper.document.index(for: $0) }
                // SwiftUI can update before PDFKit's queued binding write reaches the reader.
                if pendingPageChange?.from != target || pendingPageChange?.to != shownIndex {
                    if pendingPageChange != nil {
                        parent.viewportMemory?.cancelPendingNavigation(from: navigationSource)
                    }
                    pendingPageChange = nil
                    if shownIndex != target, target >= 0, target < wrapper.document.pageCount,
                       let page = wrapper.document.page(at: target) {
                        pdfView.go(to: page)
                    }
                }
            }
            updateSelection(in: pdfView)
            updateTrackedViewport(in: pdfView)
        }

        func detach(from pdfView: ReaderPDFView) {
            validatePendingNavigation(in: pdfView)
            parent.viewportMemory?.release(pdfView)
            pdfView.cancelViewportRestore()
            pdfView.stopObservingViewportPan()
            pdfView.viewportCoordinator = nil
            isDismantled = true
            pendingPageChange = nil
            stopTrackingSelection()
            NotificationCenter.default.removeObserver(self)
            pdfView.delegate = nil
            fixedSourcePage = nil
        }

        private func validatePendingNavigation(in pdfView: PDFView) {
            guard let pendingPageChange else { return }
            if pdfView.currentPage.map({ parent.document.index(for: $0) }) != pendingPageChange.to {
                parent.viewportMemory?.cancelPendingNavigation(from: navigationSource)
            }
        }

        func updateTrackedViewport(in pdfView: ReaderPDFView) {
            guard !isDismantled, let memory = parent.viewportMemory else { return }
            if let page = pdfView.currentPage,
               let source = sourcePage(for: page, in: pdfView), source.document === parent.document,
               parent.document.index(for: source) == parent.currentPage {
                memory.track(pdfView, page: page, index: parent.currentPage, in: parent.document)
            } else {
                memory.release(pdfView)
            }
        }

        private func sourcePage(for displayedPage: PDFPage, in pdfView: PDFView) -> PDFPage? {
            guard parent.fixedPageIndex != nil else { return displayedPage }
            // The copied page shares the source geometry, but only the source page owns the selection.
            return displayedPage === pdfView.currentPage ? fixedSourcePage : nil
        }

        func updateSelection(in pdfView: PDFView) {
            if self.pdfView !== pdfView { stopTrackingSelection() }
            self.pdfView = pdfView
            guard let word = parent.selectedWord,
                  let page = word.selection.pages.first,
                  let displayedPage = pdfView.currentPage,
                  page === sourcePage(for: displayedPage, in: pdfView) else {
                stopTrackingSelection()
                return
            }
            // Native PDF highlights are unpadded rectangles and omit attached
            // ruby. The overlay uses the tokenizer's separate visual geometry.
            pdfView.highlightedSelections = nil
            if displayedSelection !== word.selection {
                displayedSelection = word.selection
                lastAnchorBounds = nil
            }
            updateHighlight(notifyAnchor: false)
            if displayLink == nil {
                let link = CADisplayLink(target: DisplayLinkTarget(self), selector: #selector(DisplayLinkTarget.tick))
                link.preferredFramesPerSecond = 60
                link.add(to: .main, forMode: .common)
                displayLink = link
            }
        }

        func stopTrackingSelection() {
            displayLink?.invalidate()
            displayLink = nil
            pdfView?.highlightedSelections = nil
            displayedSelection = nil
            lastAnchorBounds = nil
            highlightView.clear()
            highlightView.removeFromSuperview()
        }

        @objc private func updateAnchorBounds() {
            updateHighlight(notifyAnchor: true)
        }

        private func updateHighlight(notifyAnchor: Bool) {
            guard let pdfView, let selection = displayedSelection,
                  let page = selection.pages.first,
                  let displayedPage = pdfView.currentPage,
                  page === sourcePage(for: displayedPage, in: pdfView),
                  let word = parent.selectedWord,
                  word.selection === selection else {
                stopTrackingSelection()
                return
            }
            // PDFView converts rotation, crop-box origin, zoom and scrolling together.
            // Apply the same screen-space margin after conversion on every side.
            let rectangles = word.highlightBounds.compactMap { source -> CGRect? in
                guard source.isFiniteAndVisible else { return nil }
                let converted = pdfView.convert(source, from: displayedPage)
                guard converted.isFiniteAndVisible else { return nil }
                return converted.insetBy(dx: -3, dy: -3)
            }
            guard !rectangles.isEmpty else {
                highlightView.clear()
                highlightView.removeFromSuperview()
                return
            }
            if highlightView.superview !== pdfView { pdfView.addSubview(highlightView) }
            if highlightView.frame != pdfView.bounds { highlightView.frame = pdfView.bounds }
            if highlightView.bounds != pdfView.bounds { highlightView.bounds = pdfView.bounds }
            if pdfView.subviews.last !== highlightView { pdfView.bringSubviewToFront(highlightView) }
            highlightView.show(rectangles: rectangles)
            let bounds = rectangles.reduce(CGRect.null) { $0.union($1) }
            // updateUIView must not synchronously publish another SwiftUI state
            // change. Painting is immediate; the display link publishes its anchor.
            guard notifyAnchor else { return }
            guard bounds != lastAnchorBounds else { return }
            lastAnchorBounds = bounds
            parent.onSelectionBoundsChange?(bounds)
        }
        
        init(_ parent: PDFViewWrapper) {
            self.parent = parent
        }
        
        deinit {
            // Remove notification observers
            NotificationCenter.default.removeObserver(self)
            displayLink?.invalidate()
        }
        
        // MARK: - Gesture Handlers
        
        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let pdfView = gesture.view as? PDFView else { return }
            
            handleTap(at: gesture.location(in: pdfView), in: pdfView)
        }

        func handleTap(at location: CGPoint, in pdfView: PDFView) {
            guard !isDismantled else { return }
            guard let displayedPage = pdfView.page(for: location, nearest: false),
                  let page = sourcePage(for: displayedPage, in: pdfView) else {
                stopTrackingSelection()
                parent.onBlankTap?()
                return
            }
            parent.onWordTap?(pdfView.convert(location, to: displayedPage), page)
            if fixedSourcePage != nil, let leaf = pdfView as? ReaderPDFView {
                updateTrackedViewport(in: leaf)
            }
        }

        @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard !isDismantled, let pdfView = gesture.view as? PDFView,
                  let fitScale = fittedScale(of: pdfView) else { return }
            let zoomIn = pdfView.scaleFactor <= fitScale * 1.1
            let targetScale = zoomIn ? fitScale * 2 : fitScale
            (pdfView as? ReaderPDFView)?.noteZoom(active: zoomIn)

            // PDFKit's minimum can be zero; it is a limit, not the fitted scale.
            applyScaleLimits(to: pdfView, fit: fitScale)
            UIView.animate(withDuration: 0.3) {
                pdfView.scaleFactor = targetScale
            }
            if parent.fixedPageIndex == nil {
                if !zoomIn && !parent.edgeToEdge { pdfView.autoScales = true }
                publishScale(from: pdfView)
            } else if let leaf = pdfView as? ReaderPDFView {
                focusLeaf(in: leaf)
            }
        }

        fileprivate func focusLeaf(in pdfView: ReaderPDFView) {
            guard fixedSourcePage != nil else { return }
            parent.onLeafFocus?()
            updateTrackedViewport(in: pdfView)
        }

        @objc func handleLeafSwipe(_ gesture: UISwipeGestureRecognizer) {
            guard gestureRecognizerShouldBegin(gesture) else { return }
            parent.onLeafSwipe?(gesture.direction == .right)
        }

        @objc func handlePinch(_ gesture: UIPinchGestureRecognizer) {
            guard !isDismantled, let pdfView = gesture.view as? ReaderPDFView else { return }
            switch gesture.state {
            case .began:
                pdfView.noteZoom(active: true)
                focusLeaf(in: pdfView)
            case .ended, .cancelled:
                pdfView.finishPinch()
            default:
                break
            }
        }

        // MARK: - Notification Handlers
        
        @objc func handleScaleChanged(_ notification: Notification) {
            guard !isDismantled, let pdfView = notification.object as? PDFView else { return }
            (pdfView as? ReaderPDFView)?.retryPendingViewport()
            updateHighlight(notifyAnchor: false)
            publishScale(from: pdfView)
        }

        private func publishScale(from pdfView: PDFView) {
            guard parent.fixedPageIndex == nil, pdfView.document === parent.document else { return }
            let document = parent.document
            let scale = pdfView.scaleFactor
            guard scale.isFinite, scale > 0 else { return }
            DispatchQueue.main.async { [weak self, weak pdfView] in
                guard let self, let pdfView, !self.isDismantled,
                      self.parent.fixedPageIndex == nil, self.parent.document === document,
                      pdfView.document === document, pdfView.scaleFactor == scale,
                      self.parent.zoomLevel != scale else { return }
                self.parent.zoomLevel = scale
            }
        }
        
        @objc func handlePageChanged(_ notification: Notification) {
            guard let pdfView = notification.object as? PDFView else { return }
            (pdfView as? ReaderPDFView)?.retryPendingViewport()
            publishNavigation(from: pdfView)
        }

        private func publishNavigation(from pdfView: PDFView) {
            guard !isUpdatingView, !isDismantled, parent.fixedPageIndex == nil,
                  pdfView.document === parent.document, let page = pdfView.currentPage else { return }
            let document = parent.document
            let previous = parent.currentPage
            let next = document.index(for: page)
            guard next < document.pageCount else { return }
            guard next != previous else {
                pendingPageChange = nil
                parent.viewportMemory?.cancelPendingNavigation(from: navigationSource)
                return
            }
            guard pendingPageChange?.from != previous || pendingPageChange?.to != next else { return }
            stopTrackingSelection()
            (pdfView as? ReaderPDFView)?.cancelViewportRestore()
            pendingPageChange = (from: previous, to: next)
            if let memory = parent.viewportMemory {
                memory.enqueueNavigation(from: navigationSource, in: document, page: parent.$currentPage,
                                         previous: previous, next: next, isConfirmed: { [weak self, weak pdfView] in
                    guard let self, !self.isDismantled, self.parent.fixedPageIndex == nil else { return true }
                    return pdfView?.currentPage === page
                }, onPageChange: parent.onPageChange)
                return
            }
            DispatchQueue.main.async { [weak self, weak pdfView] in
                guard let self, let pdfView, !self.isDismantled,
                      self.parent.fixedPageIndex == nil, self.parent.document === document,
                      pdfView.currentPage === page, self.parent.currentPage == previous,
                      self.pendingPageChange?.from == previous, self.pendingPageChange?.to == next else { return }
                self.pendingPageChange = nil
                self.parent.currentPage = next
                self.parent.onPageChange?()
            }
        }
        
        // MARK: - PDFViewDelegate
        
        func pdfViewWillClick(onLink sender: PDFView, with url: URL) {
            // Handle link clicks if needed
        }
        
        func pdfViewPerformGo(toPage sender: PDFView) {
            publishNavigation(from: sender)
        }
        
        func pdfViewPerformFind(_ sender: PDFView) {
            // Handle find action if needed
        }
        
        // MARK: - UIGestureRecognizerDelegate

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard gestureRecognizer is UISwipeGestureRecognizer else { return true }
            guard !isDismantled, fixedSourcePage != nil, parent.onLeafSwipe != nil,
                  let pdfView = gestureRecognizer.view as? PDFView,
                  let fit = fittedScale(of: pdfView) else { return false }
            return pdfView.scaleFactor <= fit * leafSwipeZoomLimit
        }
        
        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            // PDFKit also installs tap recognizers. Running both zoom handlers
            // can immediately undo our scale change; pans and pinches may coexist.
            return !(gestureRecognizer is UITapGestureRecognizer && otherGestureRecognizer is UITapGestureRecognizer)
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            // Give the reader's zoom toggle precedence over PDFKit's native tap
            // handlers, including recognizers installed in descendant views.
            gestureRecognizer === doubleTapGesture && otherGestureRecognizer is UITapGestureRecognizer
        }
    }
}

/// One shape layer paints all fragments at once, so overlapping padding does
/// not darken the intersection or fill the gap between wrapped reading lines.
private final class PDFWordHighlightView: UIView {
    override class var layerClass: AnyClass { CAShapeLayer.self }
    private var rectangles: [CGRect] = []

    init() {
        super.init(frame: .zero)
        isOpaque = false
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        accessibilityIdentifier = "reader.word-highlight"
        clipsToBounds = true
        (layer as? CAShapeLayer)?.fillColor = UIColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 0.25).cgColor
    }

    required init?(coder: NSCoder) { nil }

    func show(rectangles: [CGRect]) {
        guard self.rectangles != rectangles else { return }
        self.rectangles = rectangles
        let path = UIBezierPath()
        for rectangle in rectangles {
            let fragment = UIBezierPath(roundedRect: rectangle, cornerRadius: min(4, min(rectangle.width, rectangle.height) / 2))
            fragment.close()
            path.append(fragment)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        (layer as? CAShapeLayer)?.path = path.cgPath
        CATransaction.commit()
    }

    func clear() {
        rectangles = []
        (layer as? CAShapeLayer)?.path = nil
    }
}

private extension CGRect {
    var isFiniteAndVisible: Bool {
        !isNull && !isInfinite && origin.x.isFinite && origin.y.isFinite
            && width.isFinite && height.isFinite && width > 0 && height > 0
    }
}
