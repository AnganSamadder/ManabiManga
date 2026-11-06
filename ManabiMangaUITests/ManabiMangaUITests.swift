import XCTest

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
    }
}
