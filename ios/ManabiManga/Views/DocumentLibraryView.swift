//
//  DocumentLibraryView.swift
//  ManabiManga
//
//  Document library view with import functionality
//

import SwiftUI

struct DocumentLibraryView: View {
    @Environment(\.layoutDirection) private var direction
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @StateObject private var viewModel = DocumentViewModel()
    @State private var selectedDocument: Document?
    
    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                let regions = geometry.activeFoldLayout
                let trailingOnLeft = direction == .rightToLeft
                let layout = LibraryLayout(regions: regions, trailingOnLeft: trailingOnLeft,
                                           largeText: dynamicTypeSize.isAccessibilitySize)
                libraryContent(layout: layout)
                    .toolbar {
                        if layout.importRegion == nil && !viewModel.isImporting {
                            ToolbarItem(placement: .primaryAction) {
                                Button("Import PDF", systemImage: "plus", action: viewModel.showImportPicker)
                                    .labelStyle(.iconOnly)
                            }
                        }
                    }
            }
            .navigationTitle("Library")
            .navigationDestination(item: $selectedDocument) { document in
                PDFReaderView(document: document)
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

    private func libraryContent(layout: LibraryLayout) -> some View {
        ZStack(alignment: .topLeading) {
            if viewModel.isImporting {
                FoldStatusPanel(frame: layout.statusRegion) { importProgressView }
            } else if viewModel.isLoading {
                FoldStatusPanel(frame: layout.statusRegion) { ProgressView("Loading documents...") }
            } else {
                if viewModel.documents.isEmpty {
                    FoldStatusPanel(frame: layout.statusRegion) {
                        emptyStateView(showImportButton: layout.importRegion == nil)
                    }
                } else {
                    documentGridView(columns: layout.columns)
                        .inFoldRegion(layout.gridRegion)
                }
                if let importRegion = layout.importRegion {
                    FoldStatusPanel(frame: importRegion) { importButton.padding() }
                }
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
            .frame(maxWidth: 400)
            
            Text("\(Int(viewModel.importProgress * 100))%")
                .font(.title2)
                .fontWeight(.semibold)
                .foregroundColor(.blue)
        }
        .padding()
    }
    
    private func emptyStateView(showImportButton: Bool) -> some View {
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
            
            if showImportButton { importButton }
        }
        .multilineTextAlignment(.center)
        .padding()
    }

    private var importButton: some View {
        Button("Import PDF", systemImage: "plus.circle.fill", action: viewModel.showImportPicker)
            .font(.headline)
            .buttonStyle(.borderedProminent)
    }

    private func documentGridView(columns: [GridItem]) -> some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: LibraryLayout.spacing) {
                // Series cards
                ForEach(viewModel.series) { series in
                    SeriesCardView(
                        series: series,
                        onTap: {
                            // Open last-read volume or first volume
                            let volumeToOpen = viewModel.getLastReadVolume(for: series)
                            selectedDocument = volumeToOpen
                        },
                        onShowVolumes: {
                            viewModel.showVolumeSelector(for: series)
                        }
                    )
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
                    .clipped()
                    .contentShape(Rectangle())
                }
            }
            .padding(LibraryLayout.spacing)
        }
    }
}

struct LibraryLayout {
    static let spacing: CGFloat = 16
    private static let minimumCardWidth: CGFloat = 150

    let statusRegion: CGRect
    let gridRegion: CGRect
    let importRegion: CGRect?
    let columns: [GridItem]

    init(regions: MangaBookLayout, trailingOnLeft: Bool, largeText: Bool) {
        let control = regions.interactionRegion(trailingOnLeft: trailingOnLeft)
        let standardColumns = [GridItem(largeText ? .flexible() : .adaptive(minimum: Self.minimumCardWidth),
                                        spacing: Self.spacing, alignment: .top)]
        switch regions {
        case let .book(left, right, folded) where folded && !largeText:
            statusRegion = control
            gridRegion = left.union(right)
            importRegion = nil
            let (leading, trailing) = trailingOnLeft ? (right, left) : (left, right)
            let foldWidth = right.minX - left.maxX
            columns = Self.panelColumns(width: leading.width, gapAfterPanel: foldWidth) +
                Self.panelColumns(width: trailing.width, gapAfterPanel: 0)
        case let .tabletop(page, desk):
            statusRegion = page
            gridRegion = page
            importRegion = desk
            columns = standardColumns
        default:
            statusRegion = control
            gridRegion = control
            importRegion = nil
            columns = standardColumns
        }
    }

    private static func panelColumns(width: CGFloat, gapAfterPanel: CGFloat) -> [GridItem] {
        let available = width - 2 * spacing
        let count = max(1, Int((available + spacing) / (minimumCardWidth + spacing)))
        let columnWidth = (available - CGFloat(count - 1) * spacing) / CGFloat(count)
        return (0..<count).map { index in
            let gap = index == count - 1 ? gapAfterPanel + 2 * spacing : spacing
            return GridItem(.fixed(columnWidth), spacing: gap, alignment: .top)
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
            if let uiImage = DocumentThumbnail.image(from: document.thumbnailData) {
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



struct LibraryCardButtonStyle: ButtonStyle {
    let onPress: () -> Void

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .onChange(of: configuration.isPressed) { _, pressed in
                // Let the card clear the preceding gesture before the next tap.
                if pressed { onPress() }
            }
    }
}

#Preview {
    DocumentLibraryView()
}
