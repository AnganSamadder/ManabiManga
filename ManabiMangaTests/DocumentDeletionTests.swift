import CoreData
import Foundation
import Testing
@testable import ManabiManga

@MainActor
struct DocumentDeletionTests {
    @Test func removesTheCardBeforeItsManagedObjectIsInvalidated() async throws {
        let fixture = try makeFixture()
        let viewModel = DocumentViewModel(documentService: fixture.service)
        await viewModel.loadDocuments()
        let id = fixture.document.id
        let objectID = fixture.document.objectID
        fixture.service.onDelete = { receivedID in
            #expect(receivedID == id)
            let removed = !viewModel.documents.contains { $0.objectID == objectID }
            #expect(removed)
            #expect(!viewModel.standaloneDocuments.contains { $0.objectID == objectID })
            guard removed else { return }
            fixture.context.delete(fixture.document)
            try fixture.context.save()
            await Task.yield()
        }
        defer { fixture.service.onDelete = nil }
        await viewModel.deleteDocument(fixture.document)
        #expect(viewModel.documents.map(\.id) == [fixture.neighbor.id])
        #expect(viewModel.showError == false)
    }

    @Test func failedDeletionRestoresAvailableDocumentsAndShowsTheError() async throws {
        let fixture = try makeFixture()
        let viewModel = DocumentViewModel(documentService: fixture.service)
        await viewModel.loadDocuments()
        fixture.service.onDelete = { _ in throw DocumentServiceError.fileAccessDenied }
        defer { fixture.service.onDelete = nil }
        await viewModel.deleteDocument(fixture.document)
        #expect(Set(viewModel.documents.map(\.id)) == Set([fixture.document.id, fixture.neighbor.id]))
        #expect(viewModel.standaloneDocuments.count == 2)
        #expect(viewModel.showError)
        #expect(viewModel.errorMessage == DocumentServiceError.fileAccessDenied.localizedDescription)
    }

    private func makeFixture() throws -> (context: NSManagedObjectContext, document: Document, neighbor: Document, service: DeletionDocumentService) {
        let persistence = PersistenceController(inMemory: true)
        let context = persistence.container.viewContext
        let helper = SeriesGroupingTests()
        let document = helper.createTestDocument(context: context, title: "Delete fixture", fileName: "delete.pdf", seriesName: nil, volumeNumber: 0, lastOpened: Date())
        let neighbor = helper.createTestDocument(context: context, title: "Keep fixture", fileName: "keep.pdf", seriesName: nil, volumeNumber: 0, lastOpened: Date())
        try context.save()
        return (context, document, neighbor, DeletionDocumentService(documents: [document, neighbor]))
    }
}

private final class DeletionDocumentService: MockDocumentService {
    var onDelete: (@MainActor (UUID) async throws -> Void)?
    override func deleteDocument(_ id: UUID) async throws {
        try await onDelete?(id)
    }
}
