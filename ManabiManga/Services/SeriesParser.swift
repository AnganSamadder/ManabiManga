//
//  SeriesParser.swift
//  ManabiManga
//
//  Utility for parsing series names and volume numbers from filenames
//

import Foundation

struct SeriesInfo {
    let seriesName: String
    let volumeNumber: Int
}

class SeriesParser {
    /// Parse a filename to extract series information
    /// - Parameter filename: The filename to parse (e.g., "One Piece vol01.pdf")
    /// - Returns: SeriesInfo if pattern matches, nil otherwise
    static func parse(filename: String) -> SeriesInfo? {
        // Remove file extension
        let nameWithoutExtension = (filename as NSString).deletingPathExtension
        return parse(title: nameWithoutExtension)
    }
    
    /// Parse a title string to extract series information
    /// - Parameter title: The title to parse (e.g., "One Piece vol01")
    /// - Returns: SeriesInfo if pattern matches, nil otherwise
    static func parse(title: String) -> SeriesInfo? {
        // Case-insensitive regex pattern to match "vol" or "volume" followed by digits
        // Pattern: (.*?)\s*(?:vol(?:ume)?)\s*(\d+)
        // Group 1: Everything before "vol/volume" (series name)
        // Group 2: The volume number
        let pattern = #"(.*?)\s*(?:vol(?:ume)?)\s*(\d+)"#
        
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else {
            return nil
        }
        
        let nsString = title as NSString
        let range = NSRange(location: 0, length: nsString.length)
        
        guard let match = regex.firstMatch(in: title, options: [], range: range) else {
            return nil
        }
        
        // Extract series name (group 1)
        guard match.numberOfRanges >= 3 else {
            return nil
        }
        
        let seriesNameRange = match.range(at: 1)
        let volumeNumberRange = match.range(at: 2)
        
        guard seriesNameRange.location != NSNotFound,
              volumeNumberRange.location != NSNotFound else {
            return nil
        }
        
        let seriesName = nsString.substring(with: seriesNameRange).trimmingCharacters(in: .whitespaces)
        let volumeNumberString = nsString.substring(with: volumeNumberRange)
        
        // Series name must not be empty
        guard !seriesName.isEmpty,
              let volumeNumber = Int(volumeNumberString) else {
            return nil
        }
        
        return SeriesInfo(seriesName: seriesName, volumeNumber: volumeNumber)
    }
}
