//
//  DocumentImportCoordinator.swift
//  ManabiManga
//
//  Coordinates document import from Files app and Share Sheet
//

import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Document Picker Coordinator

class DocumentPickerCoordinator: NSObject, UIDocumentPickerDelegate {
    let onDocumentsPicked: ([URL]) -> Void
    let onCancel: () -> Void
    
    init(onDocumentsPicked: @escaping ([URL]) -> Void, onCancel: @escaping () -> Void) {
        self.onDocumentsPicked = onDocumentsPicked
        self.onCancel = onCancel
    }
    
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard !urls.isEmpty else {
            onCancel()
            return
        }
        onDocumentsPicked(urls)
    }
    
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        onCancel()
    }
}

// MARK: - SwiftUI Document Picker

struct DocumentPicker: UIViewControllerRepresentable {
    @Binding var isPresented: Bool
    let onDocumentsPicked: ([URL]) -> Void
    
    func makeCoordinator() -> DocumentPickerCoordinator {
        DocumentPickerCoordinator(
            onDocumentsPicked: { urls in
                self.onDocumentsPicked(urls)
                self.isPresented = false
            },
            onCancel: {
                self.isPresented = false
            }
        )
    }
    
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.pdf])
        picker.allowsMultipleSelection = true
        picker.delegate = context.coordinator
        return picker
    }
    
    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {
        // No updates needed
    }
}

// MARK: - Document Import Handler

@MainActor
class DocumentImportHandler: ObservableObject {
    @Published var isImporting = false
    @Published var errorMessage: String?
    @Published var showError = false
    
    private let documentService: DocumentService
    
    init(documentService: DocumentService = DocumentServiceImpl()) {
        self.documentService = documentService
    }
    
    func importDocument(from url: URL) async {
        isImporting = true
        errorMessage = nil
        
        do {
            _ = try await documentService.importDocument(from: url)
            isImporting = false
        } catch {
            isImporting = false
            errorMessage = error.localizedDescription
            showError = true
        }
    }
    
    func handleIncomingURL(_ url: URL) async {
        await importDocument(from: url)
    }
}
