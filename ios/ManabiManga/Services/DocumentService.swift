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
    // Documents belong to the main-queue view context.
    @MainActor func importDocument(from url: URL) async throws -> Document
    @MainActor func fetchAllDocuments() async throws -> [Document]
    @MainActor func deleteDocument(_ id: UUID) async throws
    @MainActor func updateReadingPosition(_ id: UUID, page: Int, zoom: CGFloat) async throws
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
        let documentId = UUID()
        let fileName = "\(documentId.uuidString).pdf"
        let destinationURL = getPDFDirectory().appendingPathComponent(fileName)
        let prepared = try await Self.prepareImport(from: url, to: destinationURL)

        let context = persistenceController.container.viewContext
        let document = Document(context: context)
        document.id = documentId
        document.title = prepared.title
        document.fileName = fileName
        document.currentPage = 0
        document.zoomLevel = 1.0
        document.thumbnailData = prepared.thumbnailData
        document.dateAdded = Date()
        document.lastOpened = Date()

        if let seriesInfo = prepared.seriesInfo {
            document.seriesName = seriesInfo.seriesName
            document.volumeNumber = Int32(seriesInfo.volumeNumber)
        }

        do {
            try context.save()
        } catch {
            context.delete(document)
            try? fileManager.removeItem(at: destinationURL)
            throw DocumentServiceError.storageError(underlying: error)
        }

        return document
    }

    @concurrent
    private static func prepareImport(from url: URL, to destinationURL: URL) async throws
        -> (title: String, thumbnailData: Data, seriesInfo: SeriesInfo?) {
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
        
        let thumbnailData = try DocumentThumbnail.make(from: pdfDocument)
        let title = extractTitle(from: pdfDocument, fallbackURL: url)
        let seriesInfo = SeriesParser.parse(filename: url.lastPathComponent)
        
        // Copy file to app storage
        do {
            try FileManager.default.copyItem(at: url, to: destinationURL)
        } catch {
            throw DocumentServiceError.copyFailed(underlying: error)
        }
        
        return (title, thumbnailData, seriesInfo)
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
    
    private static func extractTitle(from pdfDocument: PDFDocument, fallbackURL: URL) -> String {
        // Try to get title from PDF metadata
        if let title = pdfDocument.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String,
           !title.isEmpty {
            return title
        }
        
        // Fall back to filename without extension
        return fallbackURL.deletingPathExtension().lastPathComponent
    }
}

enum DocumentThumbnail {
    static func make(from document: PDFDocument) throws -> Data {
        guard let page = document.page(at: 0) else { throw DocumentServiceError.thumbnailGenerationFailed }
        let bounds = page.bounds(for: .cropBox).standardized
        guard bounds.width > 0, bounds.height > 0 else { throw DocumentServiceError.thumbnailGenerationFailed }
        let size = CGSize(width: 200, height: 200)
        guard let data = page.thumbnail(of: size, for: .cropBox).pngData() else {
            throw DocumentServiceError.thumbnailGenerationFailed
        }
        return data
    }

    static func image(from data: Data?) -> UIImage? {
        guard let data, let image = UIImage(data: data) else { return nil }
        // Older versions wrote JPEG covers in PDF's bottom-up coordinate space.
        // Correct their display without rewriting the library or reopening its PDFs.
        guard data.starts(with: [0xff, 0xd8]), let pixels = image.cgImage else { return image }
        return UIImage(cgImage: pixels, scale: image.scale, orientation: .downMirrored)
    }
}
