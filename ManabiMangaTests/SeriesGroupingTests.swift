//
//  SeriesGroupingTests.swift
//  ManabiMangaTests
//
//  Tests for series grouping logic in DocumentViewModel
//

import Testing
import CoreData
@testable import ManabiManga

@MainActor
struct SeriesGroupingTests {
    
    // MARK: - Helper Methods
    
    func createTestPersistenceController() -> PersistenceController {
        return PersistenceController(inMemory: true)
    }
    
    func createTestDocument(
        context: NSManagedObjectContext,
        title: String,
        fileName: String,
        seriesName: String?,
        volumeNumber: Int32,
        lastOpened: Date
    ) -> Document {
        let document = Document(context: context)
        document.id = UUID()
        document.title = title
        document.fileName = fileName
        document.seriesName = seriesName
        document.volumeNumber = volumeNumber
        document.currentPage = 0
        document.zoomLevel = 1.0
        document.dateAdded = Date()
        document.lastOpened = lastOpened
        return document
    }
    
    func createMockDocumentService(documents: [Document]) -> DocumentService {
        return MockDocumentService(documents: documents)
    }
    
    // MARK: - Tests
    
    @Test func testDocumentsGroupedBySeriesName() async throws {
        let persistence = createTestPersistenceController()
        let context = persistence.container.viewContext
        
        // Create test documents
        let doc1 = createTestDocument(
            context: context,
            title: "One Piece Vol 1",
            fileName: "one-piece-vol01.pdf",
            seriesName: "One Piece",
            volumeNumber: 1,
            lastOpened: Date()
        )
        
        let doc2 = createTestDocument(
            context: context,
            title: "One Piece Vol 2",
            fileName: "one-piece-vol02.pdf",
            seriesName: "One Piece",
            volumeNumber: 2,
            lastOpened: Date()
        )
        
        let doc3 = createTestDocument(
            context: context,
            title: "Naruto Vol 1",
            fileName: "naruto-vol01.pdf",
            seriesName: "Naruto",
            volumeNumber: 1,
            lastOpened: Date()
        )
        
        try context.save()
        
        let mockService = createMockDocumentService(documents: [doc1, doc2, doc3])
        let viewModel = DocumentViewModel(documentService: mockService)
        
        await viewModel.loadDocuments()
        
        #expect(viewModel.series.count == 2)
        #expect(viewModel.standaloneDocuments.count == 0)
        
        let onePieceSeries = viewModel.series.first { $0.name == "One Piece" }
        #expect(onePieceSeries != nil)
        #expect(onePieceSeries?.volumes.count == 2)
        
        let narutoSeries = viewModel.series.first { $0.name == "Naruto" }
        #expect(narutoSeries != nil)
        #expect(narutoSeries?.volumes.count == 1)
    }
    
    @Test func testStandaloneDocumentsSeparated() async throws {
        let persistence = createTestPersistenceController()
        let context = persistence.container.viewContext
        
        // Create test documents
        let doc1 = createTestDocument(
            context: context,
            title: "One Piece Vol 1",
            fileName: "one-piece-vol01.pdf",
            seriesName: "One Piece",
            volumeNumber: 1,
            lastOpened: Date()
        )
        
        let doc2 = createTestDocument(
            context: context,
            title: "Random Document",
            fileName: "random.pdf",
            seriesName: nil,
            volumeNumber: 0,
            lastOpened: Date()
        )
        
        let doc3 = createTestDocument(
            context: context,
            title: "Another Standalone",
            fileName: "standalone.pdf",
            seriesName: "",
            volumeNumber: 0,
            lastOpened: Date()
        )
        
        try context.save()
        
        let mockService = createMockDocumentService(documents: [doc1, doc2, doc3])
        let viewModel = DocumentViewModel(documentService: mockService)
        
        await viewModel.loadDocuments()
        
        #expect(viewModel.series.count == 1)
        #expect(viewModel.standaloneDocuments.count == 2)
        
        let onePieceSeries = viewModel.series.first { $0.name == "One Piece" }
        #expect(onePieceSeries != nil)
        #expect(onePieceSeries?.volumes.count == 1)
    }
    
    @Test func testVolumeSortingWithinSeries() async throws {
        let persistence = createTestPersistenceController()
        let context = persistence.container.viewContext
        
        // Create test documents in random order
        let doc3 = createTestDocument(
            context: context,
            title: "One Piece Vol 3",
            fileName: "one-piece-vol03.pdf",
            seriesName: "One Piece",
            volumeNumber: 3,
            lastOpened: Date()
        )
        
        let doc1 = createTestDocument(
            context: context,
            title: "One Piece Vol 1",
            fileName: "one-piece-vol01.pdf",
            seriesName: "One Piece",
            volumeNumber: 1,
            lastOpened: Date()
        )
        
        let doc2 = createTestDocument(
            context: context,
            title: "One Piece Vol 2",
            fileName: "one-piece-vol02.pdf",
            seriesName: "One Piece",
            volumeNumber: 2,
            lastOpened: Date()
        )
        
        try context.save()
        
        let mockService = createMockDocumentService(documents: [doc3, doc1, doc2])
        let viewModel = DocumentViewModel(documentService: mockService)
        
        await viewModel.loadDocuments()
        
        let onePieceSeries = viewModel.series.first { $0.name == "One Piece" }
        #expect(onePieceSeries != nil)
        
        let sortedVolumes = onePieceSeries!.sortedVolumes
        #expect(sortedVolumes.count == 3)
        #expect(sortedVolumes[0].volumeNumber == 1)
        #expect(sortedVolumes[1].volumeNumber == 2)
        #expect(sortedVolumes[2].volumeNumber == 3)
    }
    
    @Test func testLastReadVolumeDetermination() async throws {
        let persistence = createTestPersistenceController()
        let context = persistence.container.viewContext
        
        let now = Date()
        let yesterday = now.addingTimeInterval(-86400)
        let twoDaysAgo = now.addingTimeInterval(-172800)
        
        // Create test documents with different lastOpened dates
        let doc1 = createTestDocument(
            context: context,
            title: "One Piece Vol 1",
            fileName: "one-piece-vol01.pdf",
            seriesName: "One Piece",
            volumeNumber: 1,
            lastOpened: twoDaysAgo
        )
        
        let doc2 = createTestDocument(
            context: context,
            title: "One Piece Vol 2",
            fileName: "one-piece-vol02.pdf",
            seriesName: "One Piece",
            volumeNumber: 2,
            lastOpened: now
        )
        
        let doc3 = createTestDocument(
            context: context,
            title: "One Piece Vol 3",
            fileName: "one-piece-vol03.pdf",
            seriesName: "One Piece",
            volumeNumber: 3,
            lastOpened: yesterday
        )
        
        try context.save()
        
        let mockService = createMockDocumentService(documents: [doc1, doc2, doc3])
        let viewModel = DocumentViewModel(documentService: mockService)
        
        await viewModel.loadDocuments()
        
        let onePieceSeries = viewModel.series.first { $0.name == "One Piece" }
        #expect(onePieceSeries != nil)
        
        let lastReadVolume = viewModel.getLastReadVolume(for: onePieceSeries!)
        #expect(lastReadVolume.volumeNumber == 2)
    }
    
    @Test func testReadingPositionUpdateMaintainsSeriesContext() async throws {
        let persistence = createTestPersistenceController()
        let context = persistence.container.viewContext
        
        let now = Date()
        let yesterday = now.addingTimeInterval(-86400)
        
        // Create test documents
        let doc1 = createTestDocument(
            context: context,
            title: "One Piece Vol 1",
            fileName: "one-piece-vol01.pdf",
            seriesName: "One Piece",
            volumeNumber: 1,
            lastOpened: now
        )
        
        let doc2 = createTestDocument(
            context: context,
            title: "One Piece Vol 2",
            fileName: "one-piece-vol02.pdf",
            seriesName: "One Piece",
            volumeNumber: 2,
            lastOpened: yesterday
        )
        
        try context.save()
        
        // Create mock service that tracks updates
        let mockService = MockDocumentServiceWithUpdates(documents: [doc1, doc2], context: context)
        let viewModel = DocumentViewModel(documentService: mockService)
        
        await viewModel.loadDocuments()
        
        // Verify initial state - Vol 1 is last read
        var onePieceSeries = viewModel.series.first { $0.name == "One Piece" }
        #expect(onePieceSeries != nil)
        var lastReadVolume = viewModel.getLastReadVolume(for: onePieceSeries!)
        #expect(lastReadVolume.volumeNumber == 1)
        
        // Simulate reading Vol 2 by updating its reading position
        await mockService.updateReadingPosition(doc2.id, page: 5, zoom: 1.5)
        
        // Reload documents to simulate app restart
        await viewModel.loadDocuments()
        
        // Verify Vol 2 is now the last read volume
        onePieceSeries = viewModel.series.first { $0.name == "One Piece" }
        #expect(onePieceSeries != nil)
        lastReadVolume = viewModel.getLastReadVolume(for: onePieceSeries!)
        #expect(lastReadVolume.volumeNumber == 2)
        #expect(lastReadVolume.currentPage == 5)
        #expect(lastReadVolume.zoomLevel == 1.5)
    }
    
    @Test func testNavigationToLastReadVolumeAfterRestart() async throws {
        let persistence = createTestPersistenceController()
        let context = persistence.container.viewContext
        
        let now = Date()
        let yesterday = now.addingTimeInterval(-86400)
        let twoDaysAgo = now.addingTimeInterval(-172800)
        
        // Create test documents
        let doc1 = createTestDocument(
            context: context,
            title: "Naruto Vol 1",
            fileName: "naruto-vol01.pdf",
            seriesName: "Naruto",
            volumeNumber: 1,
            lastOpened: twoDaysAgo
        )
        doc1.currentPage = 10
        
        let doc2 = createTestDocument(
            context: context,
            title: "Naruto Vol 2",
            fileName: "naruto-vol02.pdf",
            seriesName: "Naruto",
            volumeNumber: 2,
            lastOpened: yesterday
        )
        doc2.currentPage = 15
        
        let doc3 = createTestDocument(
            context: context,
            title: "Naruto Vol 3",
            fileName: "naruto-vol03.pdf",
            seriesName: "Naruto",
            volumeNumber: 3,
            lastOpened: now
        )
        doc3.currentPage = 20
        
        try context.save()
        
        // Create mock service
        let mockService = MockDocumentServiceWithUpdates(documents: [doc1, doc2, doc3], context: context)
        
        // First session - load documents
        let viewModel1 = DocumentViewModel(documentService: mockService)
        await viewModel1.loadDocuments()
        
        var narutoSeries = viewModel1.series.first { $0.name == "Naruto" }
        #expect(narutoSeries != nil)
        var lastReadVolume = viewModel1.getLastReadVolume(for: narutoSeries!)
        #expect(lastReadVolume.volumeNumber == 3)
        #expect(lastReadVolume.currentPage == 20)
        
        // Simulate reading Vol 1 (update reading position)
        await mockService.updateReadingPosition(doc1.id, page: 25, zoom: 1.0)
        
        // Second session - simulate app restart by creating new view model
        let viewModel2 = DocumentViewModel(documentService: mockService)
        await viewModel2.loadDocuments()
        
        // Verify Vol 1 is now the last read volume with updated position
        narutoSeries = viewModel2.series.first { $0.name == "Naruto" }
        #expect(narutoSeries != nil)
        lastReadVolume = viewModel2.getLastReadVolume(for: narutoSeries!)
        #expect(lastReadVolume.volumeNumber == 1)
        #expect(lastReadVolume.currentPage == 25)
    }
    
    @Test func testMultipleSeriesReadingPositionIndependence() async throws {
        let persistence = createTestPersistenceController()
        let context = persistence.container.viewContext
        
        let now = Date()
        let yesterday = now.addingTimeInterval(-86400)
        
        // Create documents for two different series
        let onePieceVol1 = createTestDocument(
            context: context,
            title: "One Piece Vol 1",
            fileName: "one-piece-vol01.pdf",
            seriesName: "One Piece",
            volumeNumber: 1,
            lastOpened: yesterday
        )
        
        let onePieceVol2 = createTestDocument(
            context: context,
            title: "One Piece Vol 2",
            fileName: "one-piece-vol02.pdf",
            seriesName: "One Piece",
            volumeNumber: 2,
            lastOpened: now
        )
        
        let narutoVol1 = createTestDocument(
            context: context,
            title: "Naruto Vol 1",
            fileName: "naruto-vol01.pdf",
            seriesName: "Naruto",
            volumeNumber: 1,
            lastOpened: now
        )
        
        let narutoVol2 = createTestDocument(
            context: context,
            title: "Naruto Vol 2",
            fileName: "naruto-vol02.pdf",
            seriesName: "Naruto",
            volumeNumber: 2,
            lastOpened: yesterday
        )
        
        try context.save()
        
        let mockService = MockDocumentServiceWithUpdates(
            documents: [onePieceVol1, onePieceVol2, narutoVol1, narutoVol2],
            context: context
        )
        let viewModel = DocumentViewModel(documentService: mockService)
        
        await viewModel.loadDocuments()
        
        // Verify initial state
        let onePieceSeries = viewModel.series.first { $0.name == "One Piece" }
        let narutoSeries = viewModel.series.first { $0.name == "Naruto" }
        
        #expect(onePieceSeries != nil)
        #expect(narutoSeries != nil)
        
        var onePieceLastRead = viewModel.getLastReadVolume(for: onePieceSeries!)
        var narutoLastRead = viewModel.getLastReadVolume(for: narutoSeries!)
        
        #expect(onePieceLastRead.volumeNumber == 2)
        #expect(narutoLastRead.volumeNumber == 1)
        
        // Update reading position for One Piece Vol 1
        await mockService.updateReadingPosition(onePieceVol1.id, page: 30, zoom: 1.2)
        
        // Reload to simulate app restart
        await viewModel.loadDocuments()
        
        // Verify One Piece last read changed, but Naruto didn't
        onePieceLastRead = viewModel.getLastReadVolume(for: viewModel.series.first { $0.name == "One Piece" }!)
        narutoLastRead = viewModel.getLastReadVolume(for: viewModel.series.first { $0.name == "Naruto" }!)
        
        #expect(onePieceLastRead.volumeNumber == 1)
        #expect(narutoLastRead.volumeNumber == 1) // Unchanged
    }
}

// MARK: - Mock Document Service

class MockDocumentService: DocumentService {
    private let documents: [Document]
    
    init(documents: [Document]) {
        self.documents = documents
    }
    
    func importDocument(from url: URL) async throws -> Document {
        fatalError("Not implemented for tests")
    }
    
    func fetchAllDocuments() async throws -> [Document] {
        return documents
    }
    
    func deleteDocument(_ id: UUID) async throws {
        fatalError("Not implemented for tests")
    }
    
    func updateReadingPosition(_ id: UUID, page: Int, zoom: CGFloat) async throws {
        fatalError("Not implemented for tests")
    }
}

// MARK: - Mock Document Service with Updates

class MockDocumentServiceWithUpdates: DocumentService {
    private let documents: [Document]
    private let context: NSManagedObjectContext
    
    init(documents: [Document], context: NSManagedObjectContext) {
        self.documents = documents
        self.context = context
    }
    
    func importDocument(from url: URL) async throws -> Document {
        fatalError("Not implemented for tests")
    }
    
    func fetchAllDocuments() async throws -> [Document] {
        // Fetch fresh data from context to simulate app restart
        let fetchRequest = Document.fetchRequest()
        fetchRequest.sortDescriptors = [NSSortDescriptor(key: "lastOpened", ascending: false)]
        return try context.fetch(fetchRequest)
    }
    
    func deleteDocument(_ id: UUID) async throws {
        fatalError("Not implemented for tests")
    }
    
    func updateReadingPosition(_ id: UUID, page: Int, zoom: CGFloat) async throws {
        // Update the document in Core Data
        let fetchRequest = Document.fetchRequest()
        fetchRequest.predicate = NSPredicate(format: "id == %@", id as CVarArg)
        
        let documents = try context.fetch(fetchRequest)
        guard let document = documents.first else {
            throw DocumentServiceError.documentNotFound
        }
        
        document.currentPage = Int32(page)
        document.zoomLevel = Float(zoom)
        document.lastOpened = Date()
        
        try context.save()
    }
}

// MARK: - Mock Document Service

class MockDocumentService: DocumentService {
    private let documents: [Document]
    
    init(documents: [Document]) {
        self.documents = documents
    }
    
    func importDocument(from url: URL) async throws -> Document {
        fatalError("Not implemented for tests")
    }
    
    func fetchAllDocuments() async throws -> [Document] {
        return documents
    }
    
    func deleteDocument(_ id: UUID) async throws {
        fatalError("Not implemented for tests")
    }
    
    func updateReadingPosition(_ id: UUID, page: Int, zoom: CGFloat) async throws {
        fatalError("Not implemented for tests")
    }
}
