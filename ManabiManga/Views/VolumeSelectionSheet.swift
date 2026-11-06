//
//  VolumeSelectionSheet.swift
//  ManabiManga
//
//  Sheet view for selecting a specific volume from a series
//

import SwiftUI

struct VolumeSelectionSheet: View {
    let series: Series
    let onSelectVolume: (Document) -> Void
    @Environment(\.dismiss) var dismiss
    
    var body: some View {
        NavigationStack {
            List(series.sortedVolumes, id: \.id) { volume in
                VolumeRowView(
                    volume: volume,
                    isLastRead: volume.id == series.lastReadVolume?.id
                )
                .contentShape(Rectangle())
                .onTapGesture {
                    onSelectVolume(volume)
                    dismiss()
                }
            }
            .navigationTitle(series.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
        }
    }
}

struct VolumeRowView: View {
    let volume: Document
    let isLastRead: Bool
    
    var body: some View {
        HStack(spacing: 12) {
            // Small thumbnail
            thumbnailView
            
            // Volume info
            VStack(alignment: .leading, spacing: 4) {
                // Volume number and title
                HStack(spacing: 6) {
                    Text("Vol \(volume.volumeNumber)")
                        .font(.headline)
                        .foregroundColor(.primary)
                    
                    if isLastRead {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundColor(.green)
                    }
                }
                
                Text(volume.title)
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .lineLimit(2)
                
                // Last opened date
                if volume.lastOpened > Date.distantPast {
                    Text("Last opened: \(volume.lastOpened, style: .relative) ago")
                        .font(.caption)
                        .foregroundColor(.secondary)
                } else {
                    Text("Not yet opened")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            
            Spacer()
            
            // Chevron indicator
            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding(.vertical, 4)
    }
    
    private var thumbnailView: some View {
        Group {
            if let thumbnailData = volume.thumbnailData,
               let uiImage = UIImage(data: thumbnailData) {
                Image(uiImage: uiImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 60, height: 80)
                    .clipped()
                    .cornerRadius(6)
            } else {
                Rectangle()
                    .fill(Color.gray.opacity(0.2))
                    .frame(width: 60, height: 80)
                    .overlay {
                        Image(systemName: "book.closed")
                            .font(.title3)
                            .foregroundColor(.secondary)
                    }
                    .cornerRadius(6)
            }
        }
    }
}
