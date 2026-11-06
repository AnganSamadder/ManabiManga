//
//  DictionaryServiceTests.swift
//  ManabiMangaTests
//
//  Tests for DictionaryService implementation
//

import Testing
@testable import ManabiManga

struct DictionaryServiceTests {
    
    @Test func testLocalDictionaryLookup() async throws {
        // Test basic dictionary lookup with local database
        let service = DictionaryServiceImpl()
        
        // Test exact match
        let result = await service.lookup("本", lemma: nil)
        #expect(result != nil)
        #expect(result?.word == "本")
        #expect(result?.reading == "ほん")
        #expect(result?.source == .local)
        #expect(result?.glosses.count ?? 0 > 0)
    }
    
    @Test func testDeinflection() async throws {
        // Test verb de-inflection
        let service = DictionaryServiceImpl()
        
        // Test past tense verb (読んだ -> 読む)
        let result = await service.lookup("読んだ", lemma: nil)
        #expect(result != nil)
        #expect(result?.word == "読む")
    }
    
    @Test func testCaching() async throws {
        // Test LRU cache functionality
        let service = DictionaryServiceImpl()
        
        // First lookup
        let result1 = await service.lookup("漫画", lemma: nil)
        #expect(result1 != nil)
        
        // Second lookup should use cache (faster)
        let result2 = await service.lookup("漫画", lemma: nil)
        #expect(result2 != nil)
        #expect(result2?.word == result1?.word)
    }
    
    @Test func testLemmaLookup() async throws {
        // Test lookup with lemma parameter
        let service = DictionaryServiceImpl()
        
        let result = await service.lookup("読んで", lemma: "読む")
        #expect(result != nil)
        #expect(result?.word == "読む")
    }
}
