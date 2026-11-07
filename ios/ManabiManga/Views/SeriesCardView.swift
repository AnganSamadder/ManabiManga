//
//  SeriesCardView.swift
//  ManabiManga
//
//  Card view for displaying a manga series in the library
//

import SwiftUI

struct SeriesCardView: View {
    let series: Series
    let onTap: () -> Void
    let onLongPress: () -> Void
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Thumbnail
            thumbnailView
            
            // Series name
            Text(series.name)
                .font(.headline)
                .lineLimit(2)
                .foregroundColor(.primary)
            
            // Volume count and current volume indicator
            HStack(spacing: 4) {
                Image(systemName: "books.vertical.fill")
                    .font(.caption)
                    .foregroundColor(.secondary)
                
                if let currentVolume = series.currentVolumeNumber {
                    Text("Vol \(currentVolume) of \(series.totalVolumes)")
                        .font(.caption)
                        .foregroundColor(.secondary)
                } else {
                    Text("\(series.totalVolumes) volume\(series.totalVolumes == 1 ? "" : "s")")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            
            // Last opened timestamp
            if let lastReadVolume = series.lastReadVolume {
                Text("Last opened: \(lastReadVolume.lastOpened, style: .relative) ago")
                    .font(.caption)
                    .foregroundColor(.secondary)
            } else if let firstVolume = series.sortedVolumes.first {
                Text("Added: \(firstVolume.dateAdded, style: .relative) ago")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            onTap()
        }
        .onLongPressGesture {
            onLongPress()
        }
    }
    
    private var thumbnailView: some View {
        Group {
            if let thumbnailData = series.thumbnail,
               let uiImage = UIImage(data: thumbnailData) {
                Image(uiImage: uiImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(height: 200)
                    .background(Color.gray.opacity(0.1))
                    .cornerRadius(8)
                    .overlay(alignment: .topTrailing) {
                        seriesBadge
                    }
            } else {
                Rectangle()
                    .fill(Color.gray.opacity(0.2))
                    .frame(height: 200)
                    .overlay {
                        VStack(spacing: 8) {
                            Image(systemName: "books.vertical")
                                .font(.system(size: 40))
                                .foregroundColor(.secondary)
                            Text("Series")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    .cornerRadius(8)
                    .overlay(alignment: .topTrailing) {
                        seriesBadge
                    }
            }
        }
    }
    
    private var seriesBadge: some View {
        HStack(spacing: 4) {
            Image(systemName: "square.stack.3d.up.fill")
                .font(.caption2)
            Text("\(series.totalVolumes)")
                .font(.caption2)
                .fontWeight(.semibold)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.ultraThinMaterial)
        .cornerRadius(6)
        .padding(8)
    }
}

