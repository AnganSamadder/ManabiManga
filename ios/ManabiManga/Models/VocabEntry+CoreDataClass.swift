//
//  VocabEntry+CoreDataClass.swift
//  ManabiManga
//
//  Core Data entity for vocabulary entries
//

import Foundation
import CoreData

@objc(VocabEntry)
public class VocabEntry: NSManagedObject {
    @nonobjc public class func fetchRequest() -> NSFetchRequest<VocabEntry> {
        return NSFetchRequest<VocabEntry>(entityName: "VocabEntry")
    }
    
    @NSManaged public var id: UUID
    @NSManaged public var word: String
    @NSManaged public var reading: String
    @NSManaged public var glosses: String  // JSON string
    @NSManaged public var documentTitle: String
    @NSManaged public var pageNumber: Int32
    @NSManaged public var timestamp: Date
}
