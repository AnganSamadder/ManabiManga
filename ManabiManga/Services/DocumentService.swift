//
//  DocumentService.swift
//  ManabiManga
//
//  Document import and storage service
//

import Foundation
import PDFKit
import CoreData
import UIKit

// MARK: - Protocol

protocol DocumentService {
    func importDocument(from url: URL) async throws -> Document
    func fetchAllDocuments() async throws -> [Document]
    func deleteDocument(_ id: UUID) async throws
    func updateReadingPosition(_ id: UUID, page: Int, zoom: CGFloat) async throws
}

// MARK: - Errors

enum DocumentServiceError: LocalizedError {
    case invalidPDFFile
    case fileAccessDenied
    case copyFailed(underlying: Error)
    case thumbnailGenerationFailed
    case documentNotFound
    case storageError(underlying: Error)
    
    var errorDescription: String? {
        switch self {
        case .invalidPDFFile:
            return "The selected file is not a valid PDF document."
        case .fileAccessDenied:
            return "Unable to access the file. Please check permissions."
        case .copyFailed(let error):
            return "Failed to import PDF: \(error.localizedDescription)"
        case .thumbnailGenerationFailed:
            return "Failed to generate thumbnail for the document."
        case .documentNotFound:
            return "The document could not be found."
        case .storageError(let error):
            return "Storage error: \(error.localizedDescription)"
        }
    }
}

// MARK: - Implementation

class DocumentServiceImpl: DocumentService {
    private let persistenceController: PersistenceController
    private let fileManager = FileManager.default
    
    init(persistenceController: PersistenceController = .shared) {
        self.persistenceController = persistenceController
        setupPDFDirectory()
    }
    
    // MARK: - Setup
    
    private func setupPDFDirectory() {
        let pdfDirectory = getPDFDirectory()
        if !fileManager.fileExists(atPath: pdfDirectory.path) {
            try? fileManager.createDirectory(at: pdfDirectory, withIntermediateDirectories: true)
        }
    }
    
    private func getPDFDirectory() -> URL {
        let documentsPath = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documentsPath.appendingPathComponent("PDFs")
    }
    
    // MARK: - Import
    
    func importDocument(from url: URL) async throws -> Document {
        // Verify it's a PDF
        guard url.pathExtension.lowercased() == "pdf" else {
            throw DocumentServiceError.invalidPDFFile
        }
        
        // Start accessing security-scoped resource
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing {
                url.stopAccessingSecurityScopedResource()
            }
        }
        
        // Verify we can load the PDF
        guard let pdfDocument = PDFDocument(url: url) else {
            throw DocumentServiceError.invalidPDFFile
        }
        
        // Generate unique filename
        let documentId = UUID()
        let fileName = "\(documentId.uuidString).pdf"
        let destinationURL = getPDFDirectory().appendingPathComponent(fileName)
        
        // Copy file to app storage
        do {
            try fileManager.copyItem(at: url, to: destinationURL)
        } catch {
            throw DocumentServiceError.copyFailed(underlying: error)
        }
        
        // Generate thumbnail
        let thumbnailData = try generateThumbnail(from: pdfDocument)
        
        // Extract title from PDF metadata or use filename
        let title = extractTitle(from: pdfDocument, fallbackURL: url)
        
        // Parse series information from filename
        let seriesInfo = SeriesParser.parse(filename: url.lastPathComponent)
        
        // Create Core Data entity
        let context = persistenceController.container.viewContext
        let document = Document(context: context)
        document.id = documentId
        document.title = title
        document.fileName = fileName
        document.currentPage = 0
        document.zoomLevel = 1.0
        document.thumbnailData = thumbnailData
        document.dateAdded = Date()
        document.lastOpened = Date()
        
        // Set series information if parsed successfully
        if let seriesInfo = seriesInfo {
            document.seriesName = seriesInfo.seriesName
            document.volumeNumber = Int32(seriesInfo.volumeNumber)
        }
        
        // Save to Core Data
        do {
            try context.save()
        } catch {
            // Clean up file if Core Data save fails
            try? fileManager.removeItem(at: destinationURL)
            throw DocumentServiceError.storageError(underlying: error)
        }
        
        return document
    }
    
    // MARK: - Fetch
    
    func fetchAllDocuments() async throws -> [Document] {
        let context = persistenceController.container.viewContext
        let fetchRequest = Document.fetchRequest()
        fetchRequest.sortDescriptors = [NSSortDescriptor(key: "lastOpened", ascending: false)]
        
        do {
            return try context.fetch(fetchRequest)
        } catch {
            throw DocumentServiceError.storageError(underlying: error)
        }
    }
    
    // MARK: - Delete
    
    func deleteDocument(_ id: UUID) async throws {
        let context = persistenceController.container.viewContext
        let fetchRequest = Document.fetchRequest()
        fetchRequest.predicate = NSPredicate(format: "id == %@", id as CVarArg)
        
        do {
            let documents = try context.fetch(fetchRequest)
            guard let document = documents.first else {
                throw DocumentServiceError.documentNotFound
            }
            
            // Delete file from storage
            let fileURL = document.fileURL
            if fileManager.fileExists(atPath: fileURL.path) {
                try fileManager.removeItem(at: fileURL)
            }
            
            // Delete from Core Data
            context.delete(document)
            try context.save()
        } catch let error as DocumentServiceError {
            throw error
        } catch {
            throw DocumentServiceError.storageError(underlying: error)
        }
    }
    
    // MARK: - Update
    
    func updateReadingPosition(_ id: UUID, page: Int, zoom: CGFloat) async throws {
        let context = persistenceController.container.viewContext
        let fetchRequest = Document.fetchRequest()
        fetchRequest.predicate = NSPredicate(format: "id == %@", id as CVarArg)
        
        do {
            let documents = try context.fetch(fetchRequest)
            guard let document = documents.first else {
                throw DocumentServiceError.documentNotFound
            }
            
            document.currentPage = Int32(page)
            document.zoomLevel = Float(zoom)
            document.lastOpened = Date()
            
            try context.save()
        } catch let error as DocumentServiceError {
            throw error
        } catch {
            throw DocumentServiceError.storageError(underlying: error)
        }
    }
    
    // MARK: - Helper Methods
    
    private func generateThumbnail(from pdfDocument: PDFDocument) throws -> Data {
        guard let firstPage = pdfDocument.page(at: 0) else {
            throw DocumentServiceError.thumbnailGenerationFailed
        }
        
        let pageRect = firstPage.bounds(for: .mediaBox)
        let thumbnailSize = CGSize(width: 200, height: 200)
        
        // Calculate scale to fit
        let scale = min(thumbnailSize.width / pageRect.width, thumbnailSize.height / pageRect.height)
        let scaledSize = CGSize(width: pageRect.width * scale, height: pageRect.height * scale)
        
        // Render thumbnail
        let renderer = UIGraphicsImageRenderer(size: scaledSize)
        let image = renderer.image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: scaledSize))
            
            context.cgContext.saveGState()
            context.cgContext.scaleBy(x: scale, y: scale)
            firstPage.draw(with: .mediaBox, to: context.cgContext)
            context.cgContext.restoreGState()
        }
        
        guard let imageData = image.jpegData(compressionQuality: 0.8) else {
            throw DocumentServiceError.thumbnailGenerationFailed
        }
        
        return imageData
    }
    
    private func extractTitle(from pdfDocument: PDFDocument, fallbackURL: URL) -> String {
        // Try to get title from PDF metadata
        if let title = pdfDocument.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String,
           !title.isEmpty {
            return title
        }
        
        // Fall back to filename without extension
        return fallbackURL.deletingPathExtension().lastPathComponent
    }
}
