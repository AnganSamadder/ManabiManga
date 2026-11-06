//
//  SeriesParserTests.swift
//  ManabiMangaTests
//
//  Tests for series name and volume number parsing
//

import Testing
@testable import ManabiManga

struct SeriesParserTests {
    
    // MARK: - Basic Parsing Tests
    
    @Test func testBasicVolFormat() async throws {
        let result = SeriesParser.parse(filename: "One Piece vol01.pdf")
        #expect(result != nil)
        #expect(result?.seriesName == "One Piece")
        #expect(result?.volumeNumber == 1)
    }
    
    @Test func testVolWithSpace() async throws {
        let result = SeriesParser.parse(filename: "Naruto vol 23.pdf")
        #expect(result != nil)
        #expect(result?.seriesName == "Naruto")
        #expect(result?.volumeNumber == 23)
    }
    
    @Test func testVolumeKeyword() async throws {
        let result = SeriesParser.parse(filename: "Attack on Titan volume 5.pdf")
        #expect(result != nil)
        #expect(result?.seriesName == "Attack on Titan")
        #expect(result?.volumeNumber == 5)
    }
    
    @Test func testVolumeWithSpace() async throws {
        let result = SeriesParser.parse(filename: "My Hero Academia volume 12.pdf")
        #expect(result != nil)
        #expect(result?.seriesName == "My Hero Academia")
        #expect(result?.volumeNumber == 12)
    }
    
    // MARK: - Case Insensitive Tests
    
    @Test func testUppercaseVol() async throws {
        let result = SeriesParser.parse(filename: "Bleach VOL15.pdf")
        #expect(result != nil)
        #expect(result?.seriesName == "Bleach")
        #expect(result?.volumeNumber == 15)
    }
    
    @Test func testCapitalizedVol() async throws {
        let result = SeriesParser.parse(filename: "Death Note Vol03.pdf")
        #expect(result != nil)
        #expect(result?.seriesName == "Death Note")
        #expect(result?.volumeNumber == 3)
    }
    
    @Test func testMixedCaseVolume() async throws {
        let result = SeriesParser.parse(filename: "Tokyo Ghoul VoLuMe 7.pdf")
        #expect(result != nil)
        #expect(result?.seriesName == "Tokyo Ghoul")
        #expect(result?.volumeNumber == 7)
    }
    
    // MARK: - Edge Cases
    
    @Test func testNoVolumeNumber() async throws {
        let result = SeriesParser.parse(filename: "Random Document.pdf")
        #expect(result == nil)
    }
    
    @Test func testMultipleVolOccurrences() async throws {
        // Should match the first occurrence
        let result = SeriesParser.parse(filename: "Evolution vol02 vol03.pdf")
        #expect(result != nil)
        #expect(result?.seriesName == "Evolution")
        #expect(result?.volumeNumber == 2)
    }
    
    @Test func testVolWithoutNumber() async throws {
        let result = SeriesParser.parse(filename: "Series vol.pdf")
        #expect(result == nil)
    }
    
    @Test func testEmptySeriesName() async throws {
        let result = SeriesParser.parse(filename: "vol01.pdf")
        #expect(result == nil)
    }
    
    @Test func testSeriesWithNumbers() async throws {
        let result = SeriesParser.parse(filename: "20th Century Boys vol05.pdf")
        #expect(result != nil)
        #expect(result?.seriesName == "20th Century Boys")
        #expect(result?.volumeNumber == 5)
    }
    
    @Test func testSeriesWithSpecialCharacters() async throws {
        let result = SeriesParser.parse(filename: "JoJo's Bizarre Adventure vol10.pdf")
        #expect(result != nil)
        #expect(result?.seriesName == "JoJo's Bizarre Adventure")
        #expect(result?.volumeNumber == 10)
    }
    
    @Test func testAdditionalTextAfterVolume() async throws {
        let result = SeriesParser.parse(filename: "One Piece vol01 chapter 1-7.pdf")
        #expect(result != nil)
        #expect(result?.seriesName == "One Piece")
        #expect(result?.volumeNumber == 1)
    }
    
    @Test func testLeadingTrailingSpaces() async throws {
        let result = SeriesParser.parse(filename: "  Hunter x Hunter  vol  08  .pdf")
        #expect(result != nil)
        #expect(result?.seriesName == "Hunter x Hunter")
        #expect(result?.volumeNumber == 8)
    }
    
    @Test func testDoubleDigitVolume() async throws {
        let result = SeriesParser.parse(filename: "Fullmetal Alchemist vol27.pdf")
        #expect(result != nil)
        #expect(result?.seriesName == "Fullmetal Alchemist")
        #expect(result?.volumeNumber == 27)
    }
    
    @Test func testTripleDigitVolume() async throws {
        let result = SeriesParser.parse(filename: "Detective Conan vol100.pdf")
        #expect(result != nil)
        #expect(result?.seriesName == "Detective Conan")
        #expect(result?.volumeNumber == 100)
    }
    
    // MARK: - Parse Title Method Tests
    
    @Test func testParseTitleWithoutExtension() async throws {
        let result = SeriesParser.parse(title: "Demon Slayer vol11")
        #expect(result != nil)
        #expect(result?.seriesName == "Demon Slayer")
        #expect(result?.volumeNumber == 11)
    }
    
    @Test func testParseTitleNoMatch() async throws {
        let result = SeriesParser.parse(title: "Just a regular title")
        #expect(result == nil)
    }
}
