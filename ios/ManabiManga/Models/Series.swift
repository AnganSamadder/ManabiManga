//
//  Series.swift
//  ManabiManga
//
//  Model representing a grouped series of manga volumes
//

import Foundation

struct Series: Identifiable, Hashable {
    let id: String // series name
    let name: String
    let volumes: [Document]
    
    var sortedVolumes: [Document] {
        volumes.sorted { ($0.volumeNumber) < ($1.volumeNumber) }
    }
    
    var lastReadVolume: Document? {
        volumes.max { $0.lastOpened < $1.lastOpened }
    }
    
    var currentVolumeNumber: Int? {
        lastReadVolume.map { Int($0.volumeNumber) }
    }
    
    var totalVolumes: Int {
        volumes.count
    }
    
    var thumbnail: Data? {
        lastReadVolume?.thumbnailData ?? sortedVolumes.first?.thumbnailData
    }
    
    // Hashable conformance
    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
    
    static func == (lhs: Series, rhs: Series) -> Bool {
        lhs.id == rhs.id
    }
}
