//
//  DocumentLibraryView.swift
//  ManabiManga
//
//  Document library view with import functionality
//

import SwiftUI

struct DocumentLibraryView: View {
    @StateObject private var viewModel = DocumentViewModel()
    @State private var selectedDocument: Document?
    
    var body: some View {
        NavigationStack {
            Group {
                if viewModel.isImporting {
                    importProgressView
                } else if viewModel.isLoading {
                    ProgressView("Loading documents...")
                } else if viewModel.documents.isEmpty {
                    emptyStateView
                } else {
                    documentGridView
                }
            }
            .navigationTitle("Library")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        viewModel.showImportPicker()
                    } label: {
                        Label("Import PDF", systemImage: "plus")
                    }
                }
            }
            .sheet(isPresented: $viewModel.showDocumentPicker) {
                DocumentPicker(isPresented: $viewModel.showDocumentPicker) { urls in
                    Task {
                        if urls.count == 1 {
                            await viewModel.importDocument(from: urls[0])
                        } else {
                            await viewModel.importDocuments(from: urls)
                        }
                    }
                }
            }
            .sheet(isPresented: $viewModel.showVolumeSelector) {
                if let series = viewModel.selectedSeries {
                    VolumeSelectionSheet(series: series) { volume in
                        selectedDocument = volume
                    }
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
                await viewModel.loadDocuments()
            }
        }
    }
    
    private var importProgressView: some View {
        VStack(spacing: 20) {
            ProgressView(value: viewModel.importProgress) {
                Text("Importing PDFs...")
                    .font(.headline)
            } currentValueLabel: {
                Text(viewModel.importStatusMessage)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            .progressViewStyle(.linear)
            .padding(.horizontal, 40)
            
            Text("\(Int(viewModel.importProgress * 100))%")
                .font(.title2)
                .fontWeight(.semibold)
                .foregroundColor(.blue)
        }
        .padding()
    }
    
    private var emptyStateView: some View {
        VStack(spacing: 20) {
            Image(systemName: "doc.text")
                .font(.system(size: 60))
                .foregroundColor(.secondary)
            
            Text("No Documents")
                .font(.title2)
                .fontWeight(.semibold)
            
            Text("Import a PDF to get started")
                .font(.body)
                .foregroundColor(.secondary)
            
            Button {
                viewModel.showImportPicker()
            } label: {
                Label("Import PDF", systemImage: "plus.circle.fill")
                    .font(.headline)
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
    }
    
    private var documentGridView: some View {
        ScrollView {
            LazyVGrid(columns: [
                GridItem(.adaptive(minimum: 150), spacing: 16)
            ], spacing: 16) {
                // Series cards
                ForEach(viewModel.series) { series in
                    SeriesCardView(
                        series: series,
                        onTap: {
                            // Open last-read volume or first volume
                            let volumeToOpen = viewModel.getLastReadVolume(for: series)
                            selectedDocument = volumeToOpen
                        },
                        onLongPress: {
                            // Show volume selector
                            viewModel.showVolumeSelector(for: series)
                        }
                    )
                    .buttonStyle(.plain)
                }
                
                // Standalone documents
                ForEach(viewModel.standaloneDocuments, id: \.id) { document in
                    DocumentCardView(document: document, onOpen: {
                        selectedDocument = document
                    }, onDelete: {
                        Task {
                            await viewModel.deleteDocument(document)
                        }
                    })
                }
            }
            .padding()
        }
        .navigationDestination(for: Document.self) { document in
            PDFReaderView(document: document)
        }
        .navigationDestination(item: $selectedDocument) { document in
            PDFReaderView(document: document)
        }
    }
}

// MARK: - Document Card View

struct DocumentCardView: View {
    let document: Document
    let onOpen: () -> Void
    let onDelete: () -> Void
    @State private var offset: CGSize = .zero
    @State private var didDrag = false
    
    var body: some View {
        ZStack(alignment: .trailing) {
            // Delete button background (shown when swiped)
            if offset.width < -10 {
                deleteBackground
            }
            
            // Main card content
            Button {
                guard !didDrag else { return }
                if offset.width < 0 {
                    withAnimation(.spring()) { offset = .zero }
                } else {
                    onOpen()
                }
            } label: {
                cardContent
            }
                .buttonStyle(LibraryCardButtonStyle(onPress: { didDrag = false }))
                .offset(x: offset.width)
                .accessibilityAction {
                    onOpen()
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 20)
                        .onChanged { gesture in
                            // A simultaneous drag leaves vertical library scrolling
                            // available, while its release must not activate the card.
                            didDrag = true
                            if gesture.translation.width < 0 && abs(gesture.translation.width) > abs(gesture.translation.height) {
                                offset = CGSize(width: max(gesture.translation.width, -80), height: 0)
                            }
                        }
                        .onEnded { gesture in
                            didDrag = true
                            if gesture.translation.width < -60 && abs(gesture.translation.width) > abs(gesture.translation.height) {
                                // Keep the delete action revealed until it is tapped
                                withAnimation(.spring()) {
                                    offset = CGSize(width: -80, height: 0)
                                }
                            } else {
                                // Reset to original position
                                withAnimation(.spring()) {
                                    offset = .zero
                                }
                            }
                        }
                )
        }
        .contextMenu {
            Button(role: .destructive) {
                onDelete()
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }
    
    private var cardContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Thumbnail
            if let thumbnailData = document.thumbnailData,
               let uiImage = UIImage(data: thumbnailData) {
                Image(uiImage: uiImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(height: 200)
                    .background(Color.gray.opacity(0.1))
                    .cornerRadius(8)
            } else {
                Rectangle()
                    .fill(Color.gray.opacity(0.2))
                    .frame(height: 200)
                    .overlay {
                        Image(systemName: "doc.text")
                            .font(.system(size: 40))
                            .foregroundColor(.secondary)
                    }
                    .cornerRadius(8)
            }
            
            // Title
            Text(document.title)
                .font(.headline)
                .lineLimit(2)
                .foregroundColor(.primary)
            
            // Last opened
            Text("Last opened: \(document.lastOpened, style: .relative) ago")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .background(Color(uiColor: .systemBackground))
    }
    
    private var deleteBackground: some View {
        HStack {
            Spacer()
            Button(role: .destructive, action: onDelete) {
                Image(systemName: "trash.fill")
                    .foregroundColor(.white)
                    .font(.title2)
                    .frame(width: 80)
                    .frame(maxHeight: .infinity)
                    .background(Color.red)
                    .cornerRadius(8)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Delete \(document.title)")
        }
    }
}



private struct LibraryCardButtonStyle: ButtonStyle {
    let onPress: () -> Void

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .onChange(of: configuration.isPressed) { _, pressed in
                // A fresh press may open the card even after a preceding drag.
                if pressed { onPress() }
            }
    }
}

#Preview {
    DocumentLibraryView()
}
