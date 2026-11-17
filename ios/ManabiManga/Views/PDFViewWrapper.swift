//
//  PDFViewWrapper.swift
//  ManabiManga
//
//  UIViewRepresentable wrapper for PDFKit's PDFView
//  Configured for manga reading with right-to-left page swiping
//

import SwiftUI
import PDFKit

struct PDFViewWrapper: UIViewRepresentable {
    let document: PDFDocument
    @Binding var currentPage: Int
    @Binding var zoomLevel: CGFloat
    var selectedWord: TokenizedWord? = nil
    var onWordTap: ((CGPoint, PDFPage) -> Void)?
    var onPageChange: (() -> Void)? = nil
    var onBlankTap: (() -> Void)? = nil
    var onSelectionBoundsChange: ((CGRect) -> Void)? = nil
    
    func makeUIView(context: Context) -> PDFView {
        let pdfView = PDFView()
        
        // Configure for manga reading - single page with horizontal swiping
        pdfView.displayMode = .singlePage
        pdfView.displayDirection = .horizontal
        pdfView.displaysRTL = true  // Right-to-left for Japanese manga
        pdfView.usePageViewController(true, withViewOptions: nil)
        
        // Auto-scale to fit page to screen
        pdfView.autoScales = true
        pdfView.backgroundColor = .black
        
        // Enable user interactions
        pdfView.isUserInteractionEnabled = true
        
        // Set document
        pdfView.document = document
        
        // Set up gesture recognizers
        setupGestureRecognizers(for: pdfView, context: context)
        
        // Set delegate
        pdfView.delegate = context.coordinator
        
        // Register for notifications
        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.handleScaleChanged(_:)),
            name: .PDFViewScaleChanged,
            object: pdfView
        )
        
        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.handlePageChanged(_:)),
            name: .PDFViewPageChanged,
            object: pdfView
        )
        
        // Restore reading position
        if currentPage >= 0, currentPage < document.pageCount, 
           let page = document.page(at: currentPage) {
            pdfView.go(to: page)
        }
        
        return pdfView
    }
    
    func updateUIView(_ pdfView: PDFView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.isUpdatingView = true
        defer { context.coordinator.isUpdatingView = false }
        // Update document if changed
        if pdfView.document != document {
            pdfView.document = document
            
            // Restore page after document change
            if currentPage >= 0, currentPage < document.pageCount,
               let page = document.page(at: currentPage) {
                pdfView.go(to: page)
            }
        }
        
        // Update page if changed externally
        if let currentPDFPage = pdfView.currentPage,
           let currentIndex = pdfView.document?.index(for: currentPDFPage),
           currentIndex != currentPage,
           currentPage >= 0, currentPage < document.pageCount,
           let newPage = document.page(at: currentPage) {
            pdfView.go(to: newPage)
        }
        context.coordinator.updateSelection(in: pdfView)
    }

    static func dismantleUIView(_ pdfView: PDFView, coordinator: Coordinator) {
        coordinator.stopTrackingSelection()
        NotificationCenter.default.removeObserver(coordinator)
        pdfView.highlightedSelections = nil
        pdfView.delegate = nil
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }
    
    private func setupGestureRecognizers(for pdfView: PDFView, context: Context) {
        // Single tap gesture for word selection
        let tapGesture = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleTap(_:))
        )
        tapGesture.cancelsTouchesInView = false
        tapGesture.numberOfTapsRequired = 1
        tapGesture.delegate = context.coordinator
        pdfView.addGestureRecognizer(tapGesture)
        
        // Double tap gesture for zoom toggle
        let doubleTapGesture = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleDoubleTap(_:))
        )
        doubleTapGesture.numberOfTapsRequired = 2
        doubleTapGesture.delegate = context.coordinator
        pdfView.addGestureRecognizer(doubleTapGesture)
        
        // Make single tap wait for double tap to fail
        tapGesture.require(toFail: doubleTapGesture)
        
        // Store gesture recognizers in coordinator for reference
        context.coordinator.tapGesture = tapGesture
        context.coordinator.doubleTapGesture = doubleTapGesture
    }
    
    // MARK: - Coordinator
    
    class Coordinator: NSObject, PDFViewDelegate, UIGestureRecognizerDelegate {
        var parent: PDFViewWrapper
        var tapGesture: UITapGestureRecognizer?
        var doubleTapGesture: UITapGestureRecognizer?
        var isUpdatingView = false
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

        func updateSelection(in pdfView: PDFView) {
            if self.pdfView !== pdfView { stopTrackingSelection() }
            self.pdfView = pdfView
            guard let word = parent.selectedWord,
                  let page = word.selection.pages.first,
                  page.document === pdfView.document,
                  page === pdfView.currentPage else {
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
                  page === pdfView.currentPage,
                  let word = parent.selectedWord,
                  word.selection === selection else {
                stopTrackingSelection()
                return
            }
            // PDFView converts rotation, crop-box origin, zoom and scrolling together.
            // Apply the same screen-space margin after conversion on every side.
            let rectangles = word.highlightBounds.compactMap { source -> CGRect? in
                guard source.isFiniteAndVisible else { return nil }
                let converted = pdfView.convert(source, from: page)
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
            guard let page = pdfView.page(for: location, nearest: false) else {
                stopTrackingSelection()
                parent.onBlankTap?()
                return
            }
            parent.onWordTap?(pdfView.convert(location, to: page), page)
        }

        @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard let pdfView = gesture.view as? PDFView,
                  let fitScale = Self.fittedScale(for: pdfView) else { return }
            let zoomIn = pdfView.scaleFactor <= fitScale * 1.1
            let targetScale = zoomIn ? fitScale * 2 : fitScale

            // PDFKit's minimum can be zero; it is a limit, not the fitted scale.
            // Establish valid bounds before assigning scaleFactor, which PDFKit clamps.
            pdfView.maxScaleFactor = fitScale * 4
            pdfView.minScaleFactor = fitScale
            UIView.animate(withDuration: 0.3) {
                pdfView.scaleFactor = targetScale
            }
            if !zoomIn { pdfView.autoScales = true }
            let appliedScale = pdfView.scaleFactor
            guard appliedScale.isFinite, appliedScale > 0 else { return }
            DispatchQueue.main.async {
                self.parent.zoomLevel = appliedScale
            }
        }

        private static func fittedScale(for pdfView: PDFView) -> CGFloat? {
            let fit = pdfView.scaleFactorForSizeToFit
            if fit.isFinite, fit > 0 { return fit }
            // PDFKit can report zero before its page-view-controller layout completes.
            guard let page = pdfView.currentPage else { return nil }
            let bounds = page.bounds(for: pdfView.displayBox)
            let rotated = abs(page.rotation % 180) == 90
            let width = rotated ? bounds.height : bounds.width
            let height = rotated ? bounds.width : bounds.height
            guard width > 0, height > 0 else { return nil }
            let fallback = min(pdfView.bounds.width / width, pdfView.bounds.height / height)
            return fallback.isFinite && fallback > 0 ? fallback : nil
        }

        // MARK: - Notification Handlers
        
        @objc func handleScaleChanged(_ notification: Notification) {
            guard let pdfView = notification.object as? PDFView else { return }
            updateHighlight(notifyAnchor: false)
            
            let scale = pdfView.scaleFactor
            guard scale.isFinite, scale > 0 else { return }
            // Capture the validated value; PDFKit may change again before the binding update.
            DispatchQueue.main.async {
                self.parent.zoomLevel = scale
            }
        }
        
        @objc func handlePageChanged(_ notification: Notification) {
            guard let pdfView = notification.object as? PDFView else { return }
            
            guard !isUpdatingView else { return }
            stopTrackingSelection()
            parent.onPageChange?()
            // Update current page when user navigates
            if let currentPage = pdfView.currentPage,
               let pageIndex = pdfView.document?.index(for: currentPage) {
                DispatchQueue.main.async {
                    self.parent.currentPage = pageIndex
                }
            }
        }
        
        // MARK: - PDFViewDelegate
        
        func pdfViewWillClick(onLink sender: PDFView, with url: URL) {
            // Handle link clicks if needed
        }
        
        func pdfViewPerformGo(toPage sender: PDFView) {
            // Update current page when user navigates
            // Note: This is also handled by PDFViewPageChanged notification
            if let currentPage = sender.currentPage,
               let pageIndex = sender.document?.index(for: currentPage) {
                DispatchQueue.main.async {
                    self.parent.currentPage = pageIndex
                }
            }
        }
        
        func pdfViewPerformFind(_ sender: PDFView) {
            // Handle find action if needed
        }
        
        // MARK: - UIGestureRecognizerDelegate
        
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
