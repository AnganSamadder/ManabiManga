import PDFKit
import Testing
import UIKit
@testable import ManabiManga

@MainActor
struct DocumentThumbnailTests {
    @Test func newAndPreviouslyImportedCoversShowThePrintedTopAtTheTop() throws {
        let bounds = CGRect(x: 0, y: 0, width: 120, height: 180)
        let pdf = UIGraphicsPDFRenderer(bounds: bounds).pdfData { renderer in
            renderer.beginPage()
            UIColor.white.setFill()
            renderer.fill(bounds)
            UIColor.black.setFill()
            renderer.fill(CGRect(x: 0, y: 0, width: 120, height: 90))
        }
        let document = try #require(PDFDocument(data: pdf))
        let page = try #require(document.page(at: 0))
        let oldCover = UIGraphicsImageRenderer(size: bounds.size).image { renderer in
            UIColor.white.setFill()
            renderer.fill(bounds)
            page.draw(with: .mediaBox, to: renderer.cgContext)
        }
        let legacy = try #require(oldCover.jpegData(compressionQuality: 0.8))
        let current = try DocumentThumbnail.make(from: document)
        for bytes in [legacy, current] {
            let image = try #require(DocumentThumbnail.image(from: bytes))
            let visible = UIGraphicsImageRenderer(size: bounds.size).image { _ in image.draw(in: bounds) }
            let raster = try #require(visible.cgImage)
            #expect(try shade(in: raster, yFraction: 0.25) < 40)
            #expect(try shade(in: raster, yFraction: 0.75) > 215)
        }
        page.rotation = 90
        let rotated = try #require(DocumentThumbnail.image(from: try DocumentThumbnail.make(from: document)))
        #expect(rotated.size.width > rotated.size.height)
    }

    private func shade(in image: CGImage, yFraction: CGFloat) throws -> UInt8 {
        let sample = try #require(image.cropping(to: CGRect(x: image.width / 2, y: Int(CGFloat(image.height) * yFraction), width: 1, height: 1)))
        var gray: UInt8 = 0
        let context = try #require(CGContext(data: &gray, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1,
                                             space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return gray
    }
}
