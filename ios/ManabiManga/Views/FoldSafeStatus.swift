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
        modifier(PhysicalRegionFrame(rect: frame))
    }
}

private struct PhysicalRegionFrame: ViewModifier {
    @Environment(\.layoutDirection) private var direction
    let rect: CGRect

    func body(content: Content) -> some View {
        content
            .environment(\.layoutDirection, direction)
            .frame(width: rect.width, height: rect.height)
            .clipped()
            .contentShape(Rectangle())
            .position(x: rect.midX, y: rect.midY)
            .environment(\.layoutDirection, .leftToRight)
    }
}

extension GeometryProxy {
    var activeFoldLayout: MangaBookLayout {
        let regions = readerDisplayRegions
        return MangaBookLayout(size: size, division: regions.division, posture: .unavailable,
                               compactHeight: false, occlusions: regions.occlusions)
    }
}
