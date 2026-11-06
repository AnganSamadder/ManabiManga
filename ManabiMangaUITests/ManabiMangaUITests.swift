import XCTest
import UIKit

final class ManabiMangaUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testLibraryOpensAnImportedManga() throws {
        let app = XCUIApplication()
        app.launch()
        let manga = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "yotsuba-v04-pages")).firstMatch
        guard manga.waitForExistence(timeout: 5) else {
            throw XCTSkip("Seed the optional private corpus library before running this UI scenario.")
        }
        manga.tap()
        XCTAssertTrue(app.navigationBars["yotsuba-v04-pages"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["4 / 9"].exists)
        XCTAssertGreaterThan(try readerBrightPixelFraction(app.screenshot()), 0.05,
                             "The imported manga should render below the navigation bar")
        let pageCenter = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        for _ in 0..<2 {
            pageCenter.doubleTap()
            XCTAssertGreaterThan(try readerBrightPixelFraction(app.screenshot()), 0.05,
                                 "Double-tap zoom must preserve rendered page content")
        }
    }

    /// Check the reader interior rather than the navigation bar, which remains
    /// visible when a broken zoom leaves the PDF view entirely black.
    private func readerBrightPixelFraction(_ screenshot: XCUIScreenshot) throws -> Double {
        let image = try XCTUnwrap(UIImage(data: screenshot.pngRepresentation)?.cgImage)
        let side = 64
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        return try pixels.withUnsafeMutableBytes { bytes in
            let context = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: side, height: side,
                                                 bitsPerComponent: 8, bytesPerRow: side * 4,
                                                 space: CGColorSpaceCreateDeviceRGB(),
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            let data = bytes.bindMemory(to: UInt8.self)
            var bright = 0
            var sampled = 0
            // Exclude both ends so the check is independent of bitmap Y orientation.
            for row in 13..<51 {
                for column in 4..<60 {
                    let offset = (row * side + column) * 4
                    if Int(data[offset]) + Int(data[offset + 1]) + Int(data[offset + 2]) > 300 { bright += 1 }
                    sampled += 1
                }
            }
            return Double(bright) / Double(sampled)
        }
    }
}
