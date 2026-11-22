import SwiftUI

struct FoldSafeStatus<Content: View>: View {
    @Environment(\.layoutDirection) private var direction
    @ViewBuilder let content: () -> Content

    var body: some View {
        GeometryReader { geometry in
            let frame = geometry.activeFoldLayout.interactionRegion(trailingOnLeft: direction == .rightToLeft)
            FoldStatusPanel(frame: frame, content: content)
        }
    }
}

struct FoldStatusPanel<Content: View>: View {
    let frame: CGRect
    @ViewBuilder let content: () -> Content

    var body: some View {
        ViewThatFits(in: .vertical) {
            content()
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                content().frame(maxWidth: .infinity)
            }
        }
        .inFoldRegion(frame)
    }
}

extension View {
    func inFoldRegion(_ frame: CGRect) -> some View {
        self.frame(width: frame.width, height: frame.height)
            .clipped()
            .contentShape(Rectangle())
            .position(x: frame.midX, y: frame.midY)
    }
}

extension GeometryProxy {
    var activeFoldLayout: MangaBookLayout {
        let regions = readerDisplayRegions
        return MangaBookLayout(size: size, division: regions.division, posture: .unavailable,
                               compactHeight: false, occlusions: regions.occlusions)
    }
}
