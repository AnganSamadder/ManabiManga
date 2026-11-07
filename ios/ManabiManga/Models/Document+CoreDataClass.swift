//
//  Document+CoreDataClass.swift
//  ManabiManga
//
//  Core Data entity for PDF documents
//

import Foundation
import CoreData

@objc(Document)
public class Document: NSManagedObject {
    @nonobjc public class func fetchRequest() -> NSFetchRequest<Document> {
        return NSFetchRequest<Document>(entityName: "Document")
    }
    
    @NSManaged public var id: UUID
    @NSManaged public var title: String
    @NSManaged public var fileName: String
    @NSManaged public var currentPage: Int32
    @NSManaged public var zoomLevel: Float
    @NSManaged public var thumbnailData: Data?
    @NSManaged public var lastOpened: Date
    @NSManaged public var dateAdded: Date
    @NSManaged public var seriesName: String?
    @NSManaged public var volumeNumber: Int32
    
    var fileURL: URL {
        let documentsPath = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documentsPath.appendingPathComponent("PDFs").appendingPathComponent(fileName)
    }
}
