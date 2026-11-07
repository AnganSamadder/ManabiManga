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

        func updateSelection(in pdfView: PDFView) {
            self.pdfView = pdfView
            guard let word = parent.selectedWord,
                  let page = word.selection.pages.first,
                  page.document === pdfView.document,
                  page === pdfView.currentPage else {
                pdfView.highlightedSelections = nil
                displayedSelection = nil
                stopTrackingSelection()
                return
            }
            if displayedSelection !== word.selection {
                word.selection.color = UIColor.systemYellow.withAlphaComponent(0.4)
                pdfView.highlightedSelections = [word.selection]
                displayedSelection = word.selection
                lastAnchorBounds = nil
            }
            if displayLink == nil {
                let link = CADisplayLink(target: self, selector: #selector(updateAnchorBounds))
                link.preferredFramesPerSecond = 15
                link.add(to: .main, forMode: .common)
                displayLink = link
            }
        }

        func stopTrackingSelection() {
            displayLink?.invalidate()
            displayLink = nil
            lastAnchorBounds = nil
        }

        @objc private func updateAnchorBounds() {
            guard let pdfView, let selection = displayedSelection,
                  let page = selection.pages.first,
                  page === pdfView.currentPage,
                  parent.selectedWord?.selection === selection else { return }
            // PDFView converts rotation, crop-box origin, zoom and scrolling together.
            let bounds = pdfView.convert(selection.bounds(for: page), from: page)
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
            pdfView.highlightedSelections = nil
            displayedSelection = nil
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

