//
//  SeriesMigrationHelper.swift
//  ManabiManga
//
//  Helper for migrating existing documents to include series information
//

import Foundation
import CoreData
import OSLog

class SeriesMigrationHelper {
    private static let logger = Logger(subsystem: "com.manabimanga", category: "SeriesMigration")
    private static let migrationCompletedKey = "SeriesMigrationCompleted"
    
    /// Check if migration has already been completed
    static var isMigrationCompleted: Bool {
        UserDefaults.standard.bool(forKey: migrationCompletedKey)
    }
    
    /// Mark migration as completed
    private static func markMigrationCompleted() {
        UserDefaults.standard.set(true, forKey: migrationCompletedKey)
    }
    
    /// Migrate existing documents to populate series information
    /// - Parameter context: The Core Data managed object context
    /// - Returns: Number of documents successfully migrated
    /// - Throws: Core Data errors if save fails
    @discardableResult
    static func migrateExistingDocuments(context: NSManagedObjectContext) async throws -> Int {
        try await context.perform {
            try migrate(context: context)
        }
    }

    private static func migrate(context: NSManagedObjectContext) throws -> Int {
        logger.info("Starting series migration for existing documents")
        
        let fetchRequest: NSFetchRequest<Document> = Document.fetchRequest()
        
        do {
            let documents = try context.fetch(fetchRequest)
            logger.info("Found \(documents.count) documents to process")
            
            var migratedCount = 0
            var skippedCount = 0
            let failedCount = 0
            
            for document in documents {
                // Skip documents that already have series information
                if document.seriesName != nil {
                    skippedCount += 1
                    continue
                }
                
                // Parse the filename to extract series information
                if let seriesInfo = SeriesParser.parse(filename: document.fileName) {
                    document.seriesName = seriesInfo.seriesName
                    document.volumeNumber = Int32(seriesInfo.volumeNumber)
                    migratedCount += 1
                    logger.debug("Migrated: \(document.fileName) -> \(seriesInfo.seriesName) vol \(seriesInfo.volumeNumber)")
                } else {
                    // Document doesn't match series pattern, leave as standalone
                    logger.debug("No series pattern found for: \(document.fileName)")
                    skippedCount += 1
                }
            }
            
            // Save all changes
            if context.hasChanges {
                try context.save()
                logger.info("Migration completed: \(migratedCount) migrated, \(skippedCount) skipped, \(failedCount) failed")
            } else {
                logger.info("No changes to save")
            }
            
            // Mark migration as completed
            markMigrationCompleted()
            
            return migratedCount
            
        } catch {
            logger.error("Migration failed: \(error.localizedDescription)")
            throw error
        }
    }
    
    /// Reset migration status (useful for testing or re-running migration)
    static func resetMigrationStatus() {
        UserDefaults.standard.removeObject(forKey: migrationCompletedKey)
        logger.info("Migration status reset")
    }
}
