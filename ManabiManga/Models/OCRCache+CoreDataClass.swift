//
//  OCRCache+CoreDataClass.swift
//  ManabiManga
//
//  Core Data entity for OCR results cache
//

import Foundation
import CoreData

@objc(OCRCache)
public class OCRCache: NSManagedObject {
    @nonobjc public class func fetchRequest() -> NSFetchRequest<OCRCache> {
        return NSFetchRequest<OCRCache>(entityName: "OCRCache")
    }
    
    @NSManaged public var id: UUID
    @NSManaged public var documentID: UUID
    @NSManaged public var pageNumber: Int32
    @NSManaged public var textBlocks: String  // JSON string
    @NSManaged public var processedDate: Date
}
