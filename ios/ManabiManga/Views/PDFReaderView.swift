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
    @Environment(\.dismiss) private var dismiss
    
    init(document: Document) {
        _viewModel = StateObject(wrappedValue: PDFReaderViewModel(document: document))
    }
    
    var body: some View {
        ZStack {
            if viewModel.isLoading {
                loadingView
            } else if let pdfDocument = viewModel.pdfDocument {
                pdfReaderContent(pdfDocument: pdfDocument)
            } else {
                errorView
            }
            
            // Definition popover overlay
            if viewModel.showDefinitionPopover, let result = viewModel.dictionaryResult {
                DefinitionPopoverContainer(
                    result: result,
                    anchorBounds: viewModel.wordAnchorBounds,
                    fontSize: viewModel.popoverFontSize,
                    surface: viewModel.selectedWord?.surface,
                    onDismiss: {
                        viewModel.dismissPopover()
                    }
                )
                .transition(.opacity.combined(with: .scale(scale: 0.95)))
                .animation(.easeInOut(duration: 0.2), value: viewModel.showDefinitionPopover)
            }
            
            // Loading indicator for dictionary lookup
            if viewModel.isLookingUp {
                VStack {
                    Spacer()
                    HStack {
                        ProgressView()
                            .progressViewStyle(CircularProgressViewStyle())
                        Text("Looking up...")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(.regularMaterial)
                    )
                    .shadow(radius: 4)
                    .padding(.bottom, 40)
                }
                .transition(.opacity)
                .animation(.easeInOut(duration: 0.2), value: viewModel.isLookingUp)
            }
        }
        .navigationTitle(viewModel.document.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                pageIndicator
            }
        }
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
        .onDisappear {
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
        PDFViewWrapper(
            document: pdfDocument,
            currentPage: $viewModel.currentPage,
            zoomLevel: $viewModel.zoomLevel,
            selectedWord: viewModel.selectedWord,
            onWordTap: { point, page in
                viewModel.handleWordTap(at: point, on: page)
            },
            onPageChange: {
                viewModel.dismissPopover()
            },
            onBlankTap: {
                viewModel.dismissPopover()
            },
            onSelectionBoundsChange: { bounds in
                viewModel.wordAnchorBounds = bounds
            }
        )
        .ignoresSafeArea(edges: .bottom)
    }
    
    private var pageIndicator: some View {
        Group {
            if let pdfDocument = viewModel.pdfDocument {
                let totalPages = pdfDocument.pageCount
                let displayPage = min(viewModel.currentPage + 1, totalPages)
                
                Text("\(displayPage) / \(totalPages)")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        Capsule()
                            .fill(Color(uiColor: .systemGray5))
                    )
            }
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

