//
//  DocumentViewModel.swift
//  ManabiManga
//
//  ViewModel for document library management
//

import Foundation
import SwiftUI
import Combine
import CoreData

@MainActor
class DocumentViewModel: ObservableObject {
    @Published var documents: [Document] = []
    @Published var series: [Series] = []
    @Published var standaloneDocuments: [Document] = []
    @Published var selectedSeries: Series?
    @Published var showVolumeSelector = false
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published var showError = false
    @Published var showDocumentPicker = false
    @Published var importProgress: Double = 0.0
    @Published var importStatusMessage: String = ""
    @Published var isImporting = false
    
    private let documentService: DocumentService
    private var cancellables = Set<AnyCancellable>()
    private var migrationCompleted = false
    
    init(documentService: DocumentService = DocumentServiceImpl()) {
        self.documentService = documentService
    }
    
    // MARK: - Actions
    
    func loadDocuments() async {
        isLoading = true
        errorMessage = nil
        
        do {
            // Run migration if not already completed
            if !migrationCompleted && !SeriesMigrationHelper.isMigrationCompleted {
                await runMigration()
            }
            
            documents = try await documentService.fetchAllDocuments()
            groupDocumentsIntoSeries()
            isLoading = false
        } catch {
            isLoading = false
            errorMessage = error.localizedDescription
            showError = true
        }
    }
    
    // MARK: - Migration
    
    private func runMigration() async {
        do {
            let context = PersistenceController.shared.container.viewContext
            let migratedCount = try await SeriesMigrationHelper.migrateExistingDocuments(context: context)
            migrationCompleted = true
            print("Series migration completed: \(migratedCount) documents migrated")
        } catch {
            print("Migration failed: \(error.localizedDescription)")
            // Don't block app startup if migration fails
            // Migration will be attempted again on next launch
        }
    }
    
    func importDocument(from url: URL) async {
        isLoading = true
        errorMessage = nil
        
        do {
            let newDocument = try await documentService.importDocument(from: url)
            documents.insert(newDocument, at: 0)
            groupDocumentsIntoSeries()
            isLoading = false
        } catch {
            isLoading = false
            errorMessage = error.localizedDescription
            showError = true
        }
    }
    
    func importDocuments(from urls: [URL]) async {
        isImporting = true
        isLoading = true
        errorMessage = nil
        importProgress = 0.0
        
        var successCount = 0
        var failedCount = 0
        var lastError: Error?
        let totalCount = urls.count
        
        for (index, url) in urls.enumerated() {
            // Update progress
            importStatusMessage = "Importing \(index + 1) of \(totalCount): \(url.lastPathComponent)"
            importProgress = Double(index) / Double(totalCount)
            
            do {
                let newDocument = try await documentService.importDocument(from: url)
                documents.insert(newDocument, at: 0)
                successCount += 1
                
                // Update grouping periodically to show progress
                if successCount % 5 == 0 || index == urls.count - 1 {
                    groupDocumentsIntoSeries()
                }
            } catch {
                failedCount += 1
                lastError = error
                print("Failed to import \(url.lastPathComponent): \(error.localizedDescription)")
            }
            
            // Small delay to prevent overwhelming the system
            if index < urls.count - 1 {
                try? await Task.sleep(nanoseconds: 100_000_000) // 0.1 second
            }
        }
        
        // Final grouping
        groupDocumentsIntoSeries()
        
        importProgress = 1.0
        importStatusMessage = "Import complete"
        isLoading = false
        
        // Show completion message
        if failedCount > 0 {
            if successCount > 0 {
                errorMessage = "Imported \(successCount) document(s). Failed to import \(failedCount) document(s)."
            } else {
                errorMessage = lastError?.localizedDescription ?? "Failed to import documents"
            }
            showError = true
        }
        
        // Reset import state after a delay
        try? await Task.sleep(nanoseconds: 1_000_000_000) // 1 second
        isImporting = false
        importProgress = 0.0
        importStatusMessage = ""
    }
    
    func deleteDocument(_ document: Document) async {
        errorMessage = nil
        
        // Do not leave a card rendering a managed object while deletion clears
        // its nonoptional properties. Keep the ID before the object invalidates.
        let documentID = document.id
        documents.removeAll { $0.id == documentID }
        groupDocumentsIntoSeries()
        do {
            try await documentService.deleteDocument(documentID)
        } catch {
            await loadDocuments()
            errorMessage = error.localizedDescription
            showError = true
        }
    }
    
    func updateReadingPosition(for documentId: UUID, page: Int, zoom: CGFloat) async {
        do {
            try await documentService.updateReadingPosition(documentId, page: page, zoom: zoom)
            // Update local document if needed
            if let index = documents.firstIndex(where: { $0.id == documentId }) {
                documents[index].currentPage = Int32(page)
                documents[index].zoomLevel = Float(zoom)
                documents[index].lastOpened = Date()
            }
        } catch {
            // Silent failure for reading position updates
            print("Failed to update reading position: \(error)")
        }
    }
    
    func showImportPicker() {
        showDocumentPicker = true
    }
    
    // MARK: - Series Grouping
    
    func groupDocumentsIntoSeries() {
        var seriesDict: [String: [Document]] = [:]
        var standalone: [Document] = []
        
        for document in documents {
            if let seriesName = document.seriesName, !seriesName.isEmpty {
                seriesDict[seriesName, default: []].append(document)
            } else {
                standalone.append(document)
            }
        }
        
        // Convert dictionary to Series array
        series = seriesDict.map { (name, volumes) in
            Series(id: name, name: name, volumes: volumes)
        }.sorted { $0.name < $1.name }
        
        standaloneDocuments = standalone.sorted { $0.dateAdded > $1.dateAdded }
    }
    
    func getLastReadVolume(for series: Series) -> Document {
        return series.lastReadVolume ?? series.sortedVolumes.first!
    }
    
    func openSeries(_ series: Series) {
        // This method will be used by the view to determine which volume to navigate to
        // The actual navigation will be handled by the view layer
        _ = getLastReadVolume(for: series)
        // Navigation is handled by the view, this just provides the logic
    }
    
    func showVolumeSelector(for series: Series) {
        selectedSeries = series
        showVolumeSelector = true
    }
}
