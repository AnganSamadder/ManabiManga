//
//  DictionaryService.swift
//  ManabiManga
//
//  Dictionary lookup service with system and local dictionary support
//

import Foundation
import UIKit
import SQLite3

// MARK: - Protocol

protocol DictionaryService {
    func lookup(_ word: String, lemma: String?) async -> DictionaryResult?
}

// MARK: - Models

struct DictionaryResult {
    let word: String
    let reading: String
    let glosses: [Gloss]
    let source: DictionarySource
}

struct Gloss {
    let definition: String
    let partOfSpeech: [String]
}

enum DictionarySource {
    case system
    case local
}

// MARK: - Errors

enum DictionaryError: LocalizedError {
    case databaseNotFound
    case databaseOpenFailed
    case queryFailed
    case noResultsFound
    
    var errorDescription: String? {
        switch self {
        case .databaseNotFound:
            return "Dictionary database not found"
        case .databaseOpenFailed:
            return "Failed to open dictionary database"
        case .queryFailed:
            return "Dictionary query failed"
        case .noResultsFound:
            return "No definition found"
        }
    }
}

// MARK: - Implementation

class DictionaryServiceImpl: DictionaryService {
    
    // LRU Cache for recent lookups
    private let cache = LRUCache<String, DictionaryResult>(capacity: 100)
    private var db: OpaquePointer?
    private var hasShownDictionaryPrompt = false
    
    init() {
        // Initialize database connection
        Task {
            await openDatabase()
        }
    }
    
    deinit {
        closeDatabase()
    }
    
    // MARK: - Main Lookup Method
    
    func lookup(_ word: String, lemma: String?) async -> DictionaryResult? {
        print("\n🔍 === DICTIONARY LOOKUP ===")
        print("Word: \(word)")
        print("Lemma: \(lemma ?? "nil")")
        
        // Check cache first
        let cacheKey = "\(word)_\(lemma ?? "")"
        if let cachedResult = cache.get(cacheKey) {
            print("✅ Found in cache")
            print("=== END LOOKUP ===\n")
            return cachedResult
        }
        
        // Use local JMdict database only
        print("🔍 Querying JMdict database...")
        if let localResult = await lookupLocalDictionary(word, lemma: lemma) {
            cache.set(cacheKey, localResult)
            print("=== END LOOKUP ===\n")
            return localResult
        }
        
        print("❌ No definition found")
        print("=== END LOOKUP ===\n")
        return nil
    }
    
    // MARK: - Local Dictionary Lookup
    
    private func lookupLocalDictionary(_ word: String, lemma: String?) async -> DictionaryResult? {
        guard db != nil else {
            print("⚠️ Local dictionary database not available")
            return nil
        }
        
        print("🔍 Querying local dictionary for: \(word)")
        
        // Try exact match first
        if let result = await queryDatabase(word: word, matchType: .exact) {
            print("✅ Found exact match in local dictionary")
            return result
        }
        
        // Try lemma match if available
        if let lemma = lemma, lemma != word {
            print("🔍 Trying lemma: \(lemma)")
            if let result = await queryDatabase(word: lemma, matchType: .exact) {
                print("✅ Found lemma match in local dictionary")
                return result
            }
        }
        
        // Try de-inflection
        let deinflectedForms = deinflect(word)
        if !deinflectedForms.isEmpty {
            print("🔍 Trying de-inflected forms: \(deinflectedForms)")
        }
        for form in deinflectedForms {
            if let result = await queryDatabase(word: form, matchType: .exact) {
                print("✅ Found de-inflected match in local dictionary")
                return result
            }
        }
        
        // Try prefix match as last resort
        if let result = await queryDatabase(word: word, matchType: .prefix) {
            print("✅ Found prefix match in local dictionary")
            return result
        }
        
        print("❌ No match found in local dictionary")
        return nil
    }
    
    // MARK: - Database Operations
    
    private func openDatabase() async {
        // Try to open the database from the app bundle
        guard let dbPath = Bundle.main.path(forResource: "jmdict", ofType: "db") else {
            print("⚠️ Dictionary database not found in bundle - will use system dictionary only")
            return
        }
        
        let result = sqlite3_open_v2(dbPath, &db, SQLITE_OPEN_READONLY, nil)
        if result != SQLITE_OK {
            print("❌ Failed to open dictionary database: \(result)")
            db = nil
        } else {
            print("✅ Dictionary database opened successfully")
        }
    }
    
    private func closeDatabase() {
        if let db = db {
            sqlite3_close(db)
            self.db = nil
        }
    }
    
    private enum MatchType {
        case exact
        case prefix
    }
    
    private func queryDatabase(word: String, matchType: MatchType) async -> DictionaryResult? {
        guard let db = db else {
            return nil
        }
        
        let query: String
        switch matchType {
        case .exact:
            query = """
                SELECT kanji, reading, glosses, pos
                FROM entries
                WHERE kanji = ? OR reading = ?
                LIMIT 1
                """
        case .prefix:
            query = """
                SELECT kanji, reading, glosses, pos
                FROM entries
                WHERE kanji LIKE ? || '%' OR reading LIKE ? || '%'
                LIMIT 1
                """
        }
        
        var statement: OpaquePointer?
        let prepareResult = sqlite3_prepare_v2(db, query, -1, &statement, nil)
        guard prepareResult == SQLITE_OK else {
            if let errorMsg = sqlite3_errmsg(db) {
                print("❌ SQL prepare error: \(String(cString: errorMsg))")
            }
            print("❌ SQL prepare failed with code: \(prepareResult)")
            return nil
        }
        
        defer {
            sqlite3_finalize(statement)
        }
        
        // Bind parameters
        let bindResult1 = sqlite3_bind_text(statement, 1, (word as NSString).utf8String, -1, nil)
        let bindResult2 = sqlite3_bind_text(statement, 2, (word as NSString).utf8String, -1, nil)
        
        if bindResult1 != SQLITE_OK || bindResult2 != SQLITE_OK {
            print("❌ SQL bind failed: \(bindResult1), \(bindResult2)")
            return nil
        }
        
        print("🔍 Executing query: \(query)")
        print("🔍 With parameter: \(word)")
        
        // Execute query
        let stepResult = sqlite3_step(statement)
        guard stepResult == SQLITE_ROW else {
            if stepResult == SQLITE_DONE {
                print("❌ Query returned no rows (SQLITE_DONE)")
            } else {
                if let errorMsg = sqlite3_errmsg(db) {
                    print("❌ SQL step error: \(String(cString: errorMsg))")
                }
                print("❌ SQL step failed with code: \(stepResult)")
            }
            return nil
        }
        
        print("✅ Query returned a row")
        
        // Extract results
        let kanji = String(cString: sqlite3_column_text(statement, 0))
        let reading = String(cString: sqlite3_column_text(statement, 1))
        let glossesJSON = String(cString: sqlite3_column_text(statement, 2))
        let posJSON = String(cString: sqlite3_column_text(statement, 3))
        
        // Parse JSON arrays
        guard let glossesArray = parseJSONArray(glossesJSON),
              let posArray = parseJSONArray(posJSON) else {
            return nil
        }
        
        // Create glosses
        let glosses = glossesArray.enumerated().map { index, definition in
            let pos = index < posArray.count ? [posArray[index]] : []
            return Gloss(definition: definition, partOfSpeech: pos)
        }
        
        return DictionaryResult(
            word: kanji,
            reading: reading,
            glosses: glosses,
            source: .local
        )
    }
    
    private func parseJSONArray(_ jsonString: String) -> [String]? {
        guard let data = jsonString.data(using: .utf8),
              let array = try? JSONDecoder().decode([String].self, from: data) else {
            return nil
        }
        return array
    }
    
    // MARK: - De-inflection
    
    private func deinflect(_ word: String) -> [String] {
        var forms: [String] = []
        
        // Common verb suffixes
        let verbSuffixes = [
            ("た", "る"),      // past tense
            ("って", "る"),    // te-form
            ("んで", "む"),    // te-form
            ("いて", "く"),    // te-form
            ("して", "する"),  // te-form
            ("ます", "る"),    // polite form
            ("ません", "る"),  // negative polite
            ("ました", "る"),  // past polite
            ("ない", "る"),    // negative
            ("なかった", "る"), // past negative
        ]
        
        // Common adjective suffixes
        let adjectiveSuffixes = [
            ("かった", "い"),  // past
            ("くない", "い"),  // negative
            ("くて", "い"),    // te-form
        ]
        
        // Try verb de-inflection
        for (suffix, replacement) in verbSuffixes {
            if word.hasSuffix(suffix) {
                let base = String(word.dropLast(suffix.count))
                forms.append(base + replacement)
            }
        }
        
        // Try adjective de-inflection
        for (suffix, replacement) in adjectiveSuffixes {
            if word.hasSuffix(suffix) {
                let base = String(word.dropLast(suffix.count))
                forms.append(base + replacement)
            }
        }
        
        return forms
    }
}

// MARK: - LRU Cache

private class LRUCache<Key: Hashable, Value> {
    private class Node {
        let key: Key
        var value: Value
        var prev: Node?
        var next: Node?
        
        init(key: Key, value: Value) {
            self.key = key
            self.value = value
        }
    }
    
    private let capacity: Int
    private var cache: [Key: Node] = [:]
    private var head: Node?
    private var tail: Node?
    
    init(capacity: Int) {
        self.capacity = capacity
    }
    
    func get(_ key: Key) -> Value? {
        guard let node = cache[key] else {
            return nil
        }
        
        // Move to front (most recently used)
        moveToFront(node)
        return node.value
    }
    
    func set(_ key: Key, _ value: Value) {
        if let existingNode = cache[key] {
            // Update existing node
            existingNode.value = value
            moveToFront(existingNode)
        } else {
            // Create new node
            let newNode = Node(key: key, value: value)
            cache[key] = newNode
            addToFront(newNode)
            
            // Evict if over capacity
            if cache.count > capacity {
                evictLRU()
            }
        }
    }
    
    private func moveToFront(_ node: Node) {
        guard node !== head else { return }
        
        // Remove from current position
        remove(node)
        
        // Add to front
        addToFront(node)
    }
    
    private func addToFront(_ node: Node) {
        node.next = head
        node.prev = nil
        
        if let head = head {
            head.prev = node
        }
        
        head = node
        
        if tail == nil {
            tail = node
        }
    }
    
    private func remove(_ node: Node) {
        if let prev = node.prev {
            prev.next = node.next
        } else {
            head = node.next
        }
        
        if let next = node.next {
            next.prev = node.prev
        } else {
            tail = node.prev
        }
        
        node.prev = nil
        node.next = nil
    }
    
    private func evictLRU() {
        guard let tail = tail else { return }
        
        cache.removeValue(forKey: tail.key)
        remove(tail)
    }
}
