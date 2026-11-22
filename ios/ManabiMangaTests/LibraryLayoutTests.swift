import SwiftUI
import Testing
@testable import ManabiManga

struct LibraryLayoutTests {
    @Test(arguments: [false, true])
    func offCenterVerticalFoldGapsTheGridAndKeepsStatusOnOneSide(trailingOnLeft: Bool) {
        let size = CGSize(width: 840, height: 640)
        let fold = CGRect(x: 470, y: -20, width: 36, height: 680)
        let regions = MangaBookLayout(size: size, division: fold, posture: .partiallyOpen, compactHeight: false)
        let layout = LibraryLayout(regions: regions, trailingOnLeft: trailingOnLeft, largeText: false)

        #expect(layout.gridRegion == CGRect(origin: .zero, size: size))
        #expect(layout.statusRegion == (trailingOnLeft ? CGRect(x: 0, y: 0, width: 470, height: 640)
                                                      : CGRect(x: 506, y: 0, width: 334, height: 640)))
        #expect(layout.importRegion == nil)

        var leadingEdge: CGFloat = 16
        var columnPositions: [ClosedRange<CGFloat>] = []
        for column in layout.columns {
            guard case .fixed(let width) = column.size else {
                Issue.record("A fold-aware column must have a known width")
                return
            }
            let trailingEdge = leadingEdge + width
            columnPositions.append(trailingOnLeft ? (size.width - trailingEdge)...(size.width - leadingEdge)
                                                  : leadingEdge...trailingEdge)
            leadingEdge = trailingEdge + (column.spacing ?? 0)
        }
        let expected: [ClosedRange<CGFloat>] = [16...227, 243...454, 522...824]
        #expect(columnPositions.sorted { $0.lowerBound < $1.lowerBound } == expected)
    }

    @MainActor @Test func rightToLeftStatusRendersOnItsPhysicalPanel() throws {
        let content = ZStack {
            Color.white
            FoldStatusPanel(frame: CGRect(x: 0, y: 0, width: 470, height: 100)) {
                HStack(spacing: 0) { Color.black; Color.gray }.frame(width: 450, height: 60)
            }
        }
        .frame(width: 840, height: 100)
        .environment(\.layoutDirection, .rightToLeft)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        func shade(_ x: Int) throws -> UInt8 {
            let sample = try #require(image.cropping(to: CGRect(x: x, y: 50, width: 1, height: 1)))
            var gray: UInt8 = 0
            let context = try #require(CGContext(data: &gray, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1,
                                                 space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
            context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return gray
        }
        // RTL puts the first (black) item on the right within the left physical panel.
        #expect(try shade(400) < 20)
        #expect(try shade(80) > 40)
        #expect(try shade(480) > 245)
        #expect(try shade(800) > 245)
    }

    @Test func tabletopKeepsTheImportActionBelowTheScrollableLibrary() {
        let size = CGSize(width: 640, height: 840)
        let fold = CGRect(x: -20, y: 334, width: 680, height: 28)
        let regions = MangaBookLayout(size: size, division: fold, posture: .partiallyOpen, compactHeight: false)
        let layout = LibraryLayout(regions: regions, trailingOnLeft: false, largeText: false)

        #expect(layout.statusRegion == CGRect(x: 0, y: 0, width: 640, height: 334))
        #expect(layout.gridRegion == layout.statusRegion)
        #expect(layout.importRegion == CGRect(x: 0, y: 362, width: 640, height: 478))
        #expect(regions.interactionRegion(trailingOnLeft: false) == layout.importRegion)
    }

    @Test func narrowPanelLeavesTheGridOnTheUsableSide() {
        let size = CGSize(width: 380, height: 700)
        let fold = CGRect(x: -6, y: 0, width: 28, height: 700)
        let regions = MangaBookLayout(size: size, division: fold, posture: .partiallyOpen, compactHeight: false)
        let layout = LibraryLayout(regions: regions, trailingOnLeft: false, largeText: false)

        #expect(layout.gridRegion == CGRect(x: 22, y: 0, width: 358, height: 700))
        #expect(layout.statusRegion == layout.gridRegion)
        #expect(layout.importRegion == nil)
    }

    @Test func accessibilityTextUsesOneColumnInOnePanel() {
        let size = CGSize(width: 840, height: 640)
        let fold = CGRect(x: 405, y: 0, width: 30, height: 640)
        let regions = MangaBookLayout(size: size, division: fold, posture: .partiallyOpen, compactHeight: false)
        let layout = LibraryLayout(regions: regions, trailingOnLeft: false, largeText: true)

        #expect(layout.gridRegion == CGRect(x: 435, y: 0, width: 405, height: 640))
        #expect(layout.columns.count == 1)
        guard case .flexible = layout.columns.first?.size else {
            Issue.record("Accessibility text must use a single flexible column")
            return
        }
    }
}
