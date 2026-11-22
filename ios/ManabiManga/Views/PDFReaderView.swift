//
//  PDFReaderView.swift
//  ManabiManga
//
//  Main PDF reader view with document viewing and interaction
//

import SwiftUI
import PDFKit

struct PDFReaderView: View {
    @StateObject private var viewModel: PDFReaderViewModel
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.scenePhase) private var scenePhase
    @State private var posture = DuoPosture.unavailable
    
    init(document: Document) {
        _viewModel = StateObject(wrappedValue: PDFReaderViewModel(document: document))
    }
    
    var body: some View {
        ZStack {
            if viewModel.isLoading {
                FoldSafeStatus { loadingView }
            } else if let pdfDocument = viewModel.pdfDocument {
                pdfReaderContent(pdfDocument: pdfDocument)
            } else {
                FoldSafeStatus { errorView }
            }
        }
        .navigationTitle(viewModel.document.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(viewModel.pdfDocument == nil ? .visible : .hidden, for: .navigationBar)
        .statusBarHidden(viewModel.pdfDocument != nil)
        .alert("Error", isPresented: $viewModel.showError) {
            Button("OK", role: .cancel) { }
        } message: {
            if let errorMessage = viewModel.errorMessage {
                Text(errorMessage)
            }
        }
        .task {
            await viewModel.loadPDF()
        }
        .onDuoPostureChange { posture = $0 }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { viewModel.saveCurrentPosition() }
        }
        .onDisappear {
            viewModel.saveCurrentPosition()
            viewModel.dismissPopover()
        }
    }
    
    // MARK: - Subviews
    
    private var loadingView: some View {
        VStack(spacing: 20) {
            ProgressView()
            Text("Loading PDF...")
                .font(.body)
                .foregroundColor(.secondary)
        }
    }
    
    private var errorView: some View {
        VStack(spacing: 20) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 60))
                .foregroundColor(.red)
            
            Text("Failed to Load PDF")
                .font(.title2)
                .fontWeight(.semibold)
            
            if let errorMessage = viewModel.errorMessage {
                Text(errorMessage)
                    .font(.body)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }
            
            Button {
                Task {
                    await viewModel.loadPDF()
                }
            } label: {
                Label("Retry", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
    }
    
    private func pdfReaderContent(pdfDocument: PDFDocument) -> some View {
        // Keep floating controls inside the system safe area while the paper extends to the glass.
        GeometryReader { safeGeometry in
            GeometryReader { geometry in
                let origin = geometry.frame(in: .global).origin
                let safeFrame = safeGeometry.frame(in: .global).offsetBy(dx: -origin.x, dy: -origin.y)
                let regions = geometry.readerDisplayRegions
                let layout = MangaBookLayout(size: geometry.size, division: regions.division, posture: posture,
                                             compactHeight: verticalSizeClass == .compact,
                                             flatDivision: regions.flatDivision)
                MangaReaderCanvas(model: viewModel, document: pdfDocument, layout: layout,
                                  safeFrame: safeFrame, occlusions: geometry.readerPaperOcclusions(regions, safe: safeFrame))
            }
            .ignoresSafeArea()
        }
    }

}

#Preview {
    NavigationStack {
        // Create a preview document
        let context = PersistenceController.preview.container.viewContext
        let document = Document(context: context)
        document.id = UUID()
        document.title = "Sample Manga"
        document.fileName = "sample.pdf"
        document.currentPage = 0
        document.zoomLevel = 1.0
        document.lastOpened = Date()
        document.dateAdded = Date()
        
        return PDFReaderView(document: document)
    }
}

