//
//  HistoryEntry+CoreDataClass.swift
//  ManabiManga
//
//  Core Data entity for reading history
//

import Foundation
import CoreData

@objc(HistoryEntry)
public class HistoryEntry: NSManagedObject {
    @nonobjc public class func fetchRequest() -> NSFetchRequest<HistoryEntry> {
        return NSFetchRequest<HistoryEntry>(entityName: "HistoryEntry")
    }
    
    @NSManaged public var id: UUID
    @NSManaged public var word: String
    @NSManaged public var reading: String
    @NSManaged public var documentTitle: String
    @NSManaged public var pageNumber: Int32
    @NSManaged public var timestamp: Date
}
