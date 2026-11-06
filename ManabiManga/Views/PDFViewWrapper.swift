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
    var onWordTap: ((CGPoint, PDFPage) -> Void)?
    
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
        
        init(_ parent: PDFViewWrapper) {
            self.parent = parent
        }
        
        deinit {
            // Remove notification observers
            NotificationCenter.default.removeObserver(self)
        }
        
        // MARK: - Gesture Handlers
        
        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let pdfView = gesture.view as? PDFView else { return }
            
            let location = gesture.location(in: pdfView)
            
            // Convert to PDF page coordinates
            guard let page = pdfView.page(for: location, nearest: true) else { return }
            let pagePoint = pdfView.convert(location, to: page)
            
            // Call the tap callback
            parent.onWordTap?(pagePoint, page)
        }
        
        @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard let pdfView = gesture.view as? PDFView else { return }
            
            // Toggle between fit-to-screen and zoomed-in
            let currentScale = pdfView.scaleFactor
            let minScale = pdfView.minScaleFactor
            let maxScale = pdfView.maxScaleFactor
            
            let targetScale: CGFloat
            if abs(currentScale - minScale) < 0.1 {
                // Currently at min scale (fit to screen), zoom in to 2x
                targetScale = min(minScale * 2.0, maxScale)
            } else {
                // Currently zoomed, return to fit to screen
                targetScale = minScale
            }
            
            // Animate zoom
            UIView.animate(withDuration: 0.3) {
                pdfView.scaleFactor = targetScale
            }
            
            // Update binding
            DispatchQueue.main.async {
                self.parent.zoomLevel = targetScale
            }
        }
        
        // MARK: - Notification Handlers
        
        @objc func handleScaleChanged(_ notification: Notification) {
            guard let pdfView = notification.object as? PDFView else { return }
            
            // Update zoom level binding when scale changes (pinch-to-zoom, double-tap, etc.)
            DispatchQueue.main.async {
                self.parent.zoomLevel = pdfView.scaleFactor
            }
        }
        
        @objc func handlePageChanged(_ notification: Notification) {
            guard let pdfView = notification.object as? PDFView else { return }
            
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
            // Allow pinch-to-zoom to work alongside tap gestures
            return true
        }
    }
}

