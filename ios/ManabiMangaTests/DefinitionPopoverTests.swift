import SwiftUI
import Testing
import UIKit
@testable import ManabiManga

@MainActor
struct DefinitionPopoverTests {
    private let viewport = CGSize(width: 390, height: 600)

    @Test(arguments: [false, true])
    func shortCardFitsItsContentAndStaysBesideWord(above: Bool) throws {
        let anchor = CGRect(x: 160, y: above ? 450 : 120, width: 64, height: 30)
        try withHostedCard(anchor: anchor, glossCount: 1) { view, placement in
            let rows = try materialRows(in: view, x: placement.frame.minX + 16)
            #expect(rows.count > 90)
            #expect(CGFloat(rows.count) < placement.frame.height - 90)
            #expect(descendantScrollView(of: view) == nil)
            if above {
                #expect(abs(CGFloat(rows.upperBound + 1) - placement.frame.maxY) < 3)
            } else {
                #expect(abs(CGFloat(rows.lowerBound) - placement.frame.minY) < 3)
            }
        }
    }

    @Test func rightToLeftCardUsesThePhysicalWordAnchor() throws {
        let size = CGSize(width: 700, height: 600)
        let anchor = CGRect(x: 610, y: 120, width: 40, height: 30)
        try withHostedCard(anchor: anchor, glossCount: 1, size: size, direction: .rightToLeft) { view, placement in
            let rows = try materialRows(in: view, x: placement.frame.maxX - 20)
            #expect(rows.count > 90)
        }
    }

    @Test func longCardCapsItsHeightAndScrollsToTheEnd() throws {
        let anchor = CGRect(x: 160, y: 120, width: 64, height: 30)
        try withHostedCard(anchor: anchor, glossCount: 24) { view, placement in
            let rows = try materialRows(in: view, x: placement.frame.minX + 16)
            #expect(abs(CGFloat(rows.count) - placement.frame.height) < 3)
            #expect(abs(CGFloat(rows.lowerBound) - placement.frame.minY) < 3)

            let scroll = try #require(descendantScrollView(of: view))
            #expect(scroll.isScrollEnabled)
            let scrollFrame = scroll.convert(scroll.bounds, to: view)
            #expect(scrollFrame.minY >= placement.frame.minY + 44)
            #expect(scrollFrame.maxY <= placement.frame.maxY)
            let bottom = scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom
            #expect(bottom > 100)
            scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: bottom), animated: false)
            scroll.layoutIfNeeded()
            #expect(abs(scroll.contentOffset.y - bottom) < 1)
        }
    }

    private func withHostedCard(anchor: CGRect, glossCount: Int, size: CGSize? = nil, direction: LayoutDirection = .leftToRight, verify: (UIView, DefinitionCardPlacement) throws -> Void) throws {
        let viewport = size ?? self.viewport
        let keyWindow = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
        let window = try #require(keyWindow)
        let result = DictionaryResult(word: "学校", reading: "がっこう", glosses: (1...glossCount).map { index in
            Gloss(definition: index == 1 ? "school" : "Dictionary sense \(index) with a longer explanatory line",
                  partOfSpeech: ["noun"])
        }, source: .local)
        let host = UIHostingController(rootView: ZStack {
            Color.blue
            DefinitionPopoverContainer(result: result, anchorBounds: anchor, fontSize: .medium, onDismiss: {})
        }.environment(\.layoutDirection, direction).environment(\.colorScheme, .light).ignoresSafeArea())
        host.view.frame = CGRect(origin: .zero, size: viewport)
        window.addSubview(host.view)
        defer { host.view.removeFromSuperview() }
        host.view.layoutIfNeeded()
        try verify(host.view, DefinitionCardPlacement(size: viewport, anchor: anchor))
    }

    private func descendantScrollView(of view: UIView) -> UIScrollView? {
        if let scroll = view as? UIScrollView { return scroll }
        return view.subviews.lazy.compactMap { descendantScrollView(of: $0) }.first
    }

    /// Sample one column through the material over a solid blue reader background.
    private func materialRows(in view: UIView, x: CGFloat) throws -> ClosedRange<Int> {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: view.bounds.size, format: format).image { _ in
            view.drawHierarchy(in: view.bounds, afterScreenUpdates: true)
        }
        let raster = try #require(image.cgImage)
        var data = [UInt8](repeating: 0, count: raster.height * 4)
        try data.withUnsafeMutableBytes { bytes in
            let context = try #require(CGContext(data: bytes.baseAddress, width: 1, height: raster.height,
                                                 bitsPerComponent: 8, bytesPerRow: 4,
                                                 space: CGColorSpaceCreateDeviceRGB(),
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
            context.draw(raster, in: CGRect(x: -x, y: 0, width: CGFloat(raster.width), height: CGFloat(raster.height)))
        }
        let rows = (0..<raster.height).filter { row in
            data[row * 4] > 60 && data[row * 4 + 1] > 60
        }
        let first = try #require(rows.first, "The definition's material must be visible")
        let last = try #require(rows.last)
        return first...last
    }
}
