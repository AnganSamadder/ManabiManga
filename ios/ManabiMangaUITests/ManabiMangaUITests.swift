import XCTest
import UIKit

final class ManabiMangaUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testLibraryOpensAnImportedManga() throws {
        let app = launchApp()
        let manga = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "yotsuba-v04-pages")).firstMatch
        for _ in 0..<6 {
            if manga.exists { break }
            app.swipeUp()
        }
        guard manga.waitForExistence(timeout: 5) else {
            throw XCTSkip("Seed the optional private corpus library before running this UI scenario.")
        }
        manga.tap()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 5))
        let blankMargin = app.coordinate(withNormalizedOffset: CGVector(dx: 0.87, dy: 0.1))
        showReaderControls(in: app, at: blankMargin)
        assertProgress("4 / 9", readerProgress(in: app))
        blankMargin.tap()
        assertReaderControlsHidden(in: app)
        XCTAssertGreaterThan(try readerBrightPixelFraction(app.screenshot()), 0.05,
                             "The imported manga should render in the reader")
        let pageCenter = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        for _ in 0..<2 {
            pageCenter.doubleTap()
            XCTAssertGreaterThan(try readerBrightPixelFraction(app.screenshot()), 0.05,
                                 "Double-tap zoom must preserve rendered page content")
        }
    }

    @MainActor
    func testSwipedLibraryCardDeletesOnlyItsDocument() throws {
        let app = launchApp()
        let title = "Swipe deletion QA"
        let card = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        guard card.waitForExistence(timeout: 5) else {
            throw XCTSkip("Run LocalMangaCorpusTests.seedSwipeDeletionFixtures on the dedicated QA simulator first.")
        }
        let kept = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Keep deletion QA")).firstMatch
        // The five synthetic library fixtures provide enough content to scroll.
        // Drag on the card itself to catch a swipe recognizer blocking scrolling.
        let initialY = card.frame.minY
        let start = card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -140)), withVelocity: XCUIGestureVelocity(rawValue: 200), thenHoldForDuration: 0.2)
        XCTAssertLessThan(card.frame.minY, initialY - 30, "Dragging vertically on a card must scroll the library")
        card.tap()
        let paper = pdfPage(in: app, word: title)
        showReaderControls(in: app, at: blankCoordinate(on: paper))
        assertProgress("1 / 1", readerProgress(in: app))
        app.buttons["reader.back"].tap()
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        let topBeforeSwipe = card.frame.minY
        card.swipeLeft()
        let delete = app.buttons["Delete " + title]
        XCTAssertTrue(delete.waitForExistence(timeout: 5), "Swiping must reveal an actionable delete control")
        XCTAssertEqual(card.frame.minY, topBeforeSwipe, accuracy: 2, "Revealing Delete should keep the cover at the same height")
        delete.tap()
        let removed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: card)
        XCTAssertEqual(XCTWaiter.wait(for: [removed], timeout: 5), .completed)
        XCTAssertTrue(app.navigationBars["Library"].exists, "Deleting must not open the reader")
        XCTAssertTrue(kept.exists, "Deleting one card must preserve its neighbor")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: 5))
        XCTAssertFalse(card.exists, "The deletion must persist after relaunch")
        if !kept.exists { app.swipeUp() }
        XCTAssertTrue(kept.exists)
    }

    @MainActor
    func testReaderCopiesWordsAndKeepsPDFTextUnselectable() throws {
        let app = launchApp()
        let fixture = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Copy word QA")).firstMatch
        guard fixture.waitForExistence(timeout: 5) else {
            throw XCTSkip("Run LocalMangaCorpusTests.seedWordCopyFixture on the QA simulator first.")
        }
        fixture.tap()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 5))
        let page = try fittedPage(in: app)
        // SwiftUI exposes a menu with a primary action as a pop-up button.
        let copy = app.descendants(matching: .any)["Copy word"].firstMatch
        let options = app.descendants(matching: .any)["Copy options"].firstMatch
        let close = app.buttons["Close definition"]
        let school = coordinate(in: app, at: page.point(114, 137))
        school.tap()
        assertDefinition(in: app, surface: "学校", meaning: "school", timeout: 15)
        XCTAssertTrue(copy.waitForExistence(timeout: 10), "The definition should offer a copy button")
        guard copy.exists else { return }
        copy.tap()
        assertCopied("学校", via: copy)
        copy.press(forDuration: 0.7)
        copyMenuItem("Copy Hiragana", in: app).tap()
        assertCopied("がっこう", via: copy)
        close.tap()

        school.press(forDuration: 0.8, thenDragTo: coordinate(in: app, at: page.point(205, 365)))
        assertDefinitionDismissed(in: app)
        let pixels = try ReaderScreenshot(XCUIScreen.main.screenshot(), screenFrame: app.frame)
        XCTAssertLessThan(pixels.selectionBlueFraction(in: page.frame), 0.001)
        XCTAssertFalse(app.buttons["Select All"].exists)
        showReaderControls(in: app, at: page.point(250, 55))
        assertProgress("1 / 1", readerProgress(in: app))

        tap(in: app, at: page.point(114, 252))
        assertDefinition(in: app, surface: "こんにちは", meaning: "hello")
        copy.tap()
        assertCopied("こんにちは", via: copy)
        copy.press(forDuration: 0.7)
        XCTAssertFalse(copyMenuItem("Copy Hiragana", in: app).exists)
        XCTAssertFalse(copyMenuItem("Dictionary Form", in: app).exists)
        close.tap()

        tap(in: app, at: page.point(114, 367))
        assertDefinition(in: app, surface: "食べた", meaning: "to eat")
        XCTAssertFalse(options.exists, "Copy options should be available on the copy icon itself")
        copy.tap()
        assertCopied("食べた", via: copy)
        copy.press(forDuration: 0.7)
        copyMenuItem("Copy Reading", in: app).tap()
        assertCopied("たべた", via: copy)
        copy.press(forDuration: 0.7)
        copyMenuItem("Dictionary Form", in: app).tap()
        copyMenuItem("Copy Kanji", in: app).tap()
        assertCopied("食べる", via: copy)
        copy.press(forDuration: 0.7)
        copyMenuItem("Dictionary Form", in: app).tap()
        copyMenuItem("Copy Hiragana", in: app).tap()
        assertCopied("たべる", via: copy)
        copy.press(forDuration: 0.7)
        copyMenuItem("As Written", in: app).tap()
        copyMenuItem("Copy Hiragana", in: app).tap()
        assertCopied("たべた", via: copy)
        close.tap()

        tap(in: app, at: page.point(114, 482))
        assertDefinition(in: app, surface: "しませんでした", meaning: "to do")
        copy.press(forDuration: 0.7)
        copyMenuItem("Copy Dictionary Form", in: app).tap()
        assertCopied("する", via: copy)
    }

    @MainActor
    private func copyMenuItem(_ title: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    @MainActor
    private func assertCopied(_ text: String, via button: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let confirmation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Copied " + text), object: button)
        XCTAssertEqual(XCTWaiter.wait(for: [confirmation], timeout: 5), .completed,
                       "Expected copy confirmation for \(text)", file: file, line: line)
    }

    @MainActor
    func testReaderWordSelectionHighlightNavigationAndZoom() async throws {
        let app = launchApp()
        let fixture = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Reader interaction QA")).firstMatch
        guard fixture.waitForExistence(timeout: 5) else {
            throw XCTSkip("Stage ValidationCorpus/.seed-reader-ui and run LocalMangaCorpusTests.seedReaderInteractionFixture first.")
        }
        fixture.tap()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 5))
        assertReaderControlsHidden(in: app)
        var page = try fittedPage(in: app)
        assertPageFitsWindow(page.frame, window: app.windows.firstMatch.frame)
        var blank = page.point(250, 55)
        let progress = readerProgress(in: app)
        showReaderControls(in: app, at: blank)
        assertSamePageFrame(page.frame, try fittedPage(in: app).frame)
        let previous = app.buttons["reader.previous"]
        if previous.isEnabled {
            previous.tap()
            showReaderControls(in: app, at: blank)
            assertProgress("1 / 2", progress)
            page = try fittedPage(in: app)
            blank = page.point(250, 55)
        }
        assertProgress("1 / 2", progress)
        XCTAssertFalse(previous.isEnabled)
        XCTAssertTrue(app.buttons["reader.next"].isEnabled)
        tap(in: app, at: blank)
        assertReaderControlsHidden(in: app)
        assertSamePageFrame(page.frame, try fittedPage(in: app).frame)
        showReaderControls(in: app, at: blank)

        let japanese = CGRect(x: 40, y: 120, width: 84, height: 36)
        let translator = CGRect(x: 200, y: 120, width: 84, height: 36)
        let ambiguous = CGRect(x: 360, y: 120, width: 84, height: 36)
        let firstTapStarted = Date()
        tap(in: app, at: page.point(japanese.midX, japanese.midY))
        assertDefinition(in: app, surface: "日本語", meaning: "Japanese (language)", timeout: 20)
        assertReaderControlsHidden(in: app)
        assertReadingAbovePossibleMeanings("にほんご", in: app)
        print("READER_UI_FIRST_LOOKUP_ELAPSED_SECONDS", Date().timeIntervalSince(firstTapStarted))
        await assertHighlight(in: app, region: page.rect(japanese), present: true)
        // Each glyph must be highlighted, rather than only the tapped character.
        for offset in 0..<3 {
            await assertHighlight(in: app, region: page.rect(CGRect(x: 40 + offset * 28, y: 120, width: 28, height: 36)), present: true)
        }

        tap(in: app, at: page.point(translator.midX, translator.midY))
        assertDefinition(in: app, surface: "翻訳家", meaning: "translator")
        XCTAssertTrue(app.staticTexts["ほんやくか"].exists)
        await assertHighlight(in: app, region: page.rect(translator), present: true)
        await assertHighlight(in: app, region: page.rect(japanese), present: false)

        // This point is blank page content above both the words and the card.
        tap(in: app, at: blank)
        assertDefinitionDismissed(in: app)
        assertProgress("1 / 2", progress)
        await assertHighlight(in: app, region: page.rect(translator), present: false)

        tap(in: app, at: page.point(ambiguous.midX, ambiguous.midY))
        assertDefinition(in: app, surface: "かいて", meaning: "to write")
        XCTAssertTrue(app.staticTexts["Possible meanings"].waitForExistence(timeout: 5))
        assertReadingAbovePossibleMeanings("かく", in: app)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Dictionary form:")).firstMatch.exists)
        assertVisibleDictionaryHeadword("書く", in: app)
        assertVisibleDictionaryHeadword("描く", in: app)
        await assertHighlight(in: app, region: page.rect(ambiguous), present: true)

        // Manga advances with a rightward drag. The gesture starts above the card.
        drag(in: app, from: page.point(100, 70), to: page.point(420, 70))
        assertDefinitionDismissed(in: app)
        showReaderControls(in: app, at: blank)
        assertProgress("2 / 2", progress)
        page = try fittedPage(in: app)
        await assertHighlight(in: app, region: page.rect(CGRect(x: 20, y: 20, width: 460, height: 660)), present: false)
        let school = CGRect(x: 222, y: 340, width: 56, height: 36)
        tap(in: app, at: page.point(school.midX, school.midY))
        assertDefinition(in: app, surface: "学校", meaning: "school")
        await assertHighlight(in: app, region: page.rect(school), present: true)
        app.buttons["Close definition"].tap()
        assertDefinitionDismissed(in: app)

        coordinate(in: app, at: page.point(250, 350)).doubleTap()
        let zoomed = try registrationPage(in: app)
        XCTAssertGreaterThan(zoomed.frame.width, page.frame.width * 1.4, "Double tap must actually enlarge the page")
        tap(in: app, at: zoomed.point(school.midX, school.midY))
        assertDefinition(in: app, surface: "学校", meaning: "school")
        await assertHighlight(in: app, region: zoomed.rect(school), present: true)
        app.buttons["Close definition"].tap()
        assertDefinitionDismissed(in: app)
        await assertHighlight(in: app, region: zoomed.rect(school), present: false)
        coordinate(in: app, at: zoomed.point(250, 350)).doubleTap()
    }

    @MainActor
    func testBubbleContextSeparatesParticleAndVerbAndHighlightsNameWithPrintedRuby() async throws {
        let app = launchApp()
        let fixture = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Bubble interaction QA")).firstMatch
        for _ in 0..<6 {
            if fixture.isHittable { break }
            app.swipeUp()
        }
        guard fixture.waitForExistence(timeout: 5), fixture.isHittable else {
            throw XCTSkip("Stage ValidationCorpus/.seed-reader-ui and run LocalMangaCorpusTests.seedBubbleInteractionFixture first.")
        }
        fixture.tap()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 5))
        let page = try fittedPage(in: app)
        let particle = CGRect(x: 185, y: 192, width: 24, height: 28)
        let verb = CGRect(x: 185, y: 220, width: 24, height: 56)
        let name = CGRect(x: 220, y: 108, width: 24, height: 56)
        let ruby = CGRect(x: 249, y: 108, width: 11, height: 42)

        // Establish an unselected baseline independently from PDFKit geometry.
        for region in [particle, verb, name, ruby] {
            await assertHighlight(in: app, region: page.rect(region), present: false)
        }
        tap(in: app, at: page.point(197, 205))
        assertDefinition(in: app, surface: "に", meaning: "particle", timeout: 20)
        await assertHighlight(in: app, region: page.rect(particle), present: true)
        let definitionPixels = try ReaderScreenshot(XCUIScreen.main.screenshot(), screenFrame: app.frame)
        for text in ["particle", "indicates place or time", "1."] {
            let label = app.staticTexts[text].firstMatch
            XCTAssertTrue(label.isHittable)
            XCTAssertGreaterThan(definitionPixels.contrastingTextFraction(in: label.frame), 0.01,
                                 "Expected visible text for the definition label \(text)")
        }
        // Check the neighbor's interior, outside the intentional 3-point padding.
        await assertHighlight(in: app, region: page.rect(verb.insetBy(dx: 4, dy: 6)), present: false)
        app.buttons["Close definition"].tap()
        assertDefinitionDismissed(in: app)

        // Both verb glyphs must resolve to the same whole inflection, not にき.
        for y: CGFloat in [233, 261] {
            tap(in: app, at: page.point(197, y))
            assertDefinition(in: app, surface: "きた", meaning: "to come")
            let lemma = app.staticTexts.matching(NSPredicate(format: "label == %@ OR label == %@", "Dictionary form: 来る", "来る")).firstMatch
            XCTAssertTrue(lemma.waitForExistence(timeout: 5), "きた must resolve to the dictionary form 来る")
            await assertHighlight(in: app, region: page.rect(verb), present: true)
            await assertHighlight(in: app, region: page.rect(particle.insetBy(dx: 4, dy: 6)), present: false)
            app.buttons["Close definition"].tap()
            assertDefinitionDismissed(in: app)
        }

        tap(in: app, at: page.point(232, 121))
        assertDefinition(in: app, surface: "恵那", meaning: "Likely a name")
        XCTAssertFalse(app.staticTexts["えな"].exists, "Image-only ruby must not become an invented dictionary reading")
        XCTAssertFalse(app.staticTexts["Reading from furigana"].exists)
        await assertHighlight(in: app, region: page.rect(name), present: true)
        await assertHighlight(in: app, region: page.rect(ruby), present: true)
        let selectedPixels = try ReaderScreenshot(XCUIScreen.main.screenshot(), screenFrame: app.frame)
        XCTAssertLessThan(selectedPixels.yellowFraction(in: page.rect(name.union(ruby))), 0.005, "The selected name and ruby must have no yellow fill")
        app.buttons["Close definition"].tap()
        assertDefinitionDismissed(in: app)
        await assertHighlight(in: app, region: page.rect(name), present: false)
        await assertHighlight(in: app, region: page.rect(ruby), present: false)
    }

    @MainActor
    func testReaderSelectionSurvivesRotationAndPinch() async throws {
        let app = launchApp()
        let fixture = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Reader interaction QA")).firstMatch
        guard fixture.waitForExistence(timeout: 5) else {
            throw XCTSkip("Seed the optional Reader interaction QA fixture before this scenario.")
        }
        fixture.tap()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 5))
        var page = try fittedPage(in: app)
        let blank = page.point(250, 55)
        showReaderControls(in: app, at: blank)
        let next = app.buttons["reader.next"]
        if next.isEnabled {
            next.tap()
            showReaderControls(in: app, at: blank)
            assertProgress("2 / 2", readerProgress(in: app))
            page = try fittedPage(in: app)
        }
        let school = CGRect(x: 222, y: 340, width: 56, height: 36)
        tap(in: app, at: page.point(school.midX, school.midY))
        assertDefinition(in: app, surface: "学校", meaning: "school", timeout: 20)
        await assertHighlight(in: app, region: page.rect(school), present: true)

        for orientation: UIDeviceOrientation in [.landscapeLeft, .portrait] {
            XCUIDevice.shared.orientation = orientation
            let isLandscape = orientation == .landscapeLeft
            let rotated = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                (app.frame.width > app.frame.height) == isLandscape
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [rotated], timeout: 5), .completed)
            page = try fittedPage(in: app)
            assertPageFitsWindow(page.frame, window: app.windows.firstMatch.frame)
            assertDefinition(in: app, surface: "学校", meaning: "school")
            await assertHighlight(in: app, region: page.rect(school), present: true)
            let close = app.buttons["Close definition"]
            XCTAssertTrue(app.frame.insetBy(dx: -1, dy: -1).contains(close.frame), "Rotation must keep the close button on screen")
            XCTAssertFalse(close.frame.intersects(page.rect(school)), "The card close button must not cover the selected word")
            close.tap()
            assertDefinitionDismissed(in: app)
            await assertHighlight(in: app, region: page.rect(school), present: false)
            if isLandscape {
                let readerWindow = app.windows.firstMatch
                let window = readerWindow.frame
                // Tap the camera-side matte, above the camera and clear of the system back edge.
                let point = CGPoint(x: window.minX + 28, y: window.minY + window.height * 0.18)
                XCTAssertFalse(page.frame.contains(point), "Expected the tap to fall outside the printed page")
                let matte = readerWindow.coordinate(withNormalizedOffset: CGVector(dx: 28 / window.width, dy: 0.18))
                showReaderControls(in: app, at: matte)
                assertProgress("2 / 2", readerProgress(in: app))
                assertSamePageFrame(page.frame, try fittedPage(in: app).frame)
                matte.tap()
                assertReaderControlsHidden(in: app)
            }
            // A fresh tap must use the new coordinate transform, not the old one.
            tap(in: app, at: page.point(school.midX, school.midY))
            assertDefinition(in: app, surface: "学校", meaning: "school")
            await assertHighlight(in: app, region: page.rect(school), present: true)
        }

        app.buttons["Close definition"].tap()
        assertDefinitionDismissed(in: app)
        let beforePinch = try registrationPage(in: app)
        app.pinch(withScale: 1.7, velocity: 1)
        let pinched = try registrationPage(in: app)
        XCTAssertGreaterThan(pinched.frame.width, beforePinch.frame.width * 1.25, "A real pinch must enlarge the PDF")
        tap(in: app, at: pinched.point(school.midX, school.midY))
        assertDefinition(in: app, surface: "学校", meaning: "school")
        await assertHighlight(in: app, region: pinched.rect(school), present: true)
        app.buttons["Close definition"].tap()
        assertDefinitionDismissed(in: app)
        await assertHighlight(in: app, region: pinched.rect(school), present: false)
        coordinate(in: app, at: pinched.point(250, 350)).doubleTap()
    }

    @MainActor
    func testDuoSpreadReadsRightToLeftAndLooksUpBothLeaves() throws {
        let app = launchApp(inPortrait: false)
        let title = "Duo spread QA"
        let fixture = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        guard fixture.waitForExistence(timeout: 5) else {
            throw XCTSkip("Stage Documents/.seed-duo-ui and run LocalMangaCorpusTests.seedDuoSpreadFixture on an open landscape iPhone Duo.")
        }
        fixture.tap()
        let next = app.buttons["reader.next"]
        let previous = app.buttons["reader.previous"]
        let progress = readerProgress(in: app)
        let firstVisibleLeaf = app.textViews.firstMatch
        XCTAssertTrue(firstVisibleLeaf.waitForExistence(timeout: 5))
        assertReaderControlsHidden(in: app)
        showReaderControls(in: app, at: blankCoordinate(on: firstVisibleLeaf))

        XCTAssertTrue(next.waitForExistence(timeout: 5), "The Duo book should provide a next spread control")
        XCTAssertTrue(previous.exists)
        let layoutMenu = app.buttons["reader.first-page"]
        func chooseFirstPage(_ label: String) {
            layoutMenu.tap()
            let option = app.buttons[label]
            XCTAssertTrue(option.waitForExistence(timeout: 4))
            option.tap()
        }
        chooseFirstPage("Right-hand page")
        for _ in 0..<2 where previous.isEnabled { previous.tap() }
        assertProgress("1–2 / 5", progress)
        // On Duo, the application frame can describe the outer display. Use the reader window for screen coordinates.
        let readerWindow = app.windows.firstMatch
        let window = readerWindow.frame
        let pose = ProcessInfo.processInfo.environment["MANABI_DUO_POSE"]
        let firstLeft = pdfPage(in: app, word: "日本語")
        let firstRight = pdfPage(in: app, word: "漫画")
        XCTAssertGreaterThan(firstRight.frame.midX, firstLeft.frame.midX)
        let spreadFrame = firstRight.frame
        let firstBlank = blankCoordinate(on: firstRight)
        firstBlank.tap()
        assertReaderControlsHidden(in: app)
        assertSamePageFrame(spreadFrame, firstRight.frame)
        showReaderControls(in: app, at: firstBlank)
        if pose == "flat" {
            XCTAssertLessThan(firstLeft.frame.maxX, firstRight.frame.minX)
            let spineX = (firstLeft.frame.maxX + firstRight.frame.minX) / 2
            let spine = readerWindow.coordinate(withNormalizedOffset: CGVector(dx: (spineX - window.minX) / window.width, dy: 0.5))
            spine.tap()
            assertReaderControlsHidden(in: app)
            showReaderControls(in: app, at: spine)
            assertProgress("1–2 / 5", progress)
            assertSamePageFrame(spreadFrame, firstRight.frame)
        }
        next.tap()
        assertProgress("3–4 / 5", progress)
        // Change the pairing while a printed page has handled an actual word tap.
        // Both visible PDF pages move, and the menu must dismiss with the reader responsive.
        tapWord("学校", on: pdfPage(in: app, word: "学校"))
        assertBookDefinition(in: app, surface: "学校", meaning: "school", timeout: 20)
        assertReaderControlsHidden(in: app)
        app.buttons["Close definition"].tap()
        showReaderControls(in: app, at: blankCoordinate(on: pdfPage(in: app, word: "学校")))
        chooseFirstPage("Cover")
        assertProgress("2–3 / 5", progress)
        chooseFirstPage("Right-hand page")
        assertProgress("3–4 / 5", progress)
        previous.tap()
        chooseFirstPage("Cover")
        for _ in 0..<2 where previous.isEnabled {
            previous.tap()
        }
        assertProgress("1 / 5", progress)
        XCTAssertTrue(next.isEnabled)
        XCTAssertFalse(previous.isEnabled)
        let cover = pdfPage(in: app, word: "漫画").frame
        XCTAssertEqual(cover.width / cover.height, 500.0 / 700.0, accuracy: 0.04)
        switch pose {
        case "book":
            XCTAssertLessThan(cover.maxX, window.midX, "The folded cover must stay on one side of the hinge")
        case "flat":
            XCTAssertLessThan(cover.minX, window.midX)
            XCTAssertGreaterThan(cover.maxX, window.midX, "The flat cover must be allowed to cross the display midpoint")
            let gutter = window.maxX - cover.maxX
            if gutter > 56 {
                let matte = readerWindow.coordinate(withNormalizedOffset: CGVector(dx: 1 - gutter / (2 * window.width), dy: 0.25))
                matte.tap()
                assertReaderControlsHidden(in: app)
                showReaderControls(in: app, at: matte)
                assertProgress("1 / 5", progress)
                assertSamePageFrame(cover, pdfPage(in: app, word: "漫画").frame)
            }
        default: break
        }

        if pose == "book" {
            // Swipe on the folded cover's empty right leaf. System back
            // navigation must not intercept a rightward manga page turn.
            let start = readerWindow.coordinate(withNormalizedOffset: CGVector(dx: 0.60, dy: 0.5))
            let end = readerWindow.coordinate(withNormalizedOffset: CGVector(dx: 0.84, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: end)
        } else {
            next.tap()
        }
        assertProgress("2–3 / 5", progress)
        let left = pdfPage(in: app, word: "学校")
        let right = pdfPage(in: app, word: "日本語")
        XCTAssertLessThanOrEqual(left.frame.maxX, right.frame.minX, "Page 3 must be on the left of page 2")
        if pose == "book" {
            XCTAssertLessThan(left.frame.maxX, window.midX, "Page 3 must stay clear of the hinge")
            XCTAssertGreaterThan(right.frame.minX, window.midX, "Page 2 must stay clear of the hinge")
        }
        for leaf in [left, right] {
            XCTAssertEqual(leaf.frame.width / leaf.frame.height, 500.0 / 700.0, accuracy: 0.04)
        }
        let leftPageWidth = left.frame.width
        tapWord("日本語", on: right)
        assertBookDefinition(in: app, surface: "日本語", meaning: "Japanese (language)", timeout: 20)
        assertReaderControlsHidden(in: app)

        tapWord("学校", on: left)
        assertBookDefinition(in: app, surface: "学校", meaning: "school")
        XCTAssertEqual(app.buttons.matching(identifier: "Close definition").count, 1, "The new lookup must replace the first card")
        assertReaderControlsHidden(in: app)

        // The Duo simulator exposes two displays. A host driving the lit inner
        // panel can rotate it during these activities and verify the handoff.
        if ProcessInfo.processInfo.environment["MANABI_DUO_ROTATE_DURING_TEST"] == "1" {
            XCTContext.runActivity(named: "Rotate inner display upright") { _ in
                assertRenderedPageCount(1, in: app, timeout: 40)
            }
            assertBookDefinition(in: app, surface: "学校", meaning: "school")
            let portraitPage = pdfPage(in: app, word: "学校")
            if pose == "book" {
                let hingeY = readerWindow.frame.midY
                XCTAssertLessThanOrEqual(portraitPage.frame.maxY, hingeY, "The tabletop paper belongs above the hinge")
                XCTAssertGreaterThan(app.buttons["Close definition"].frame.minY, hingeY, "The tabletop definition belongs below the hinge")
                let paperBefore = portraitPage.frame
                showReaderControls(in: app, at: blankCoordinate(on: portraitPage))
                assertDefinitionDismissed(in: app)
                assertProgress("3 / 5", progress)
                XCTAssertGreaterThan(app.buttons["reader.back"].frame.minY, hingeY, "The tabletop back control belongs below the hinge")
                XCTAssertGreaterThan(progress.frame.minY, hingeY, "The tabletop pager belongs below the hinge")
                assertSamePageFrame(paperBefore, portraitPage.frame)
                tapWord("学校", on: portraitPage)
                assertBookDefinition(in: app, surface: "学校", meaning: "school")
            } else {
                XCTAssertGreaterThan(portraitPage.frame.width, leftPageWidth, "Upright should enlarge the selected leaf")
            }
            XCTContext.runActivity(named: "Rotate inner display back to landscape") { _ in
                assertRenderedPageCount(2, in: app, timeout: 40)
            }
            assertBookDefinition(in: app, surface: "学校", meaning: "school")
        }

        // The right page is fitted and its top margin is clear of the
        // definition anchored on the left. Exercise PDFKit's page-turn gesture.
        let swipeStart = right.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.12))
        let swipeEnd = right.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.12))
        swipeStart.press(forDuration: 0.05, thenDragTo: swipeEnd)
        assertDefinitionDismissed(in: app)
        let finalLeft = pdfPage(in: app, word: "水")
        let finalRight = pdfPage(in: app, word: "翻訳家")
        XCTAssertLessThanOrEqual(finalLeft.frame.maxX, finalRight.frame.minX, "Page 5 must be on the left of page 4")
        let finalBlank = blankCoordinate(on: finalRight)
        showReaderControls(in: app, at: finalBlank)
        assertProgress("4–5 / 5", progress)
        XCTAssertFalse(next.isEnabled)
        tapWord("翻訳家", on: finalRight)
        assertBookDefinition(in: app, surface: "翻訳家", meaning: "translator")

        showReaderControls(in: app, at: finalBlank)
        app.buttons["reader.back"].tap()
        XCTAssertTrue(fixture.waitForExistence(timeout: 5))
        fixture.tap()
        let reopenedRight = pdfPage(in: app, word: "翻訳家")
        assertReaderControlsHidden(in: app)
        showReaderControls(in: app, at: blankCoordinate(on: reopenedRight))
        assertProgress("4–5 / 5", progress)
        assertDefinitionDismissed(in: app)
        previous.tap()
        assertProgress("2–3 / 5", progress)
        previous.tap()
        assertProgress("1 / 5", progress)
        XCTAssertFalse(previous.isEnabled)
    }

    @MainActor
    private func launchApp(inPortrait: Bool = true) -> XCUIApplication {
        if inPortrait { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchArguments += ["-com.apple.CoreData.ConcurrencyDebug", "1"]
        app.launch()
        return app
    }

    @MainActor
    private func readerProgress(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "reader.progress").firstMatch
    }

    @MainActor
    private func showReaderControls(in app: XCUIApplication, at point: CGPoint, file: StaticString = #filePath, line: UInt = #line) {
        showReaderControls(in: app, at: coordinate(in: app, at: point), file: file, line: line)
    }

    @MainActor
    private func showReaderControls(in app: XCUIApplication, at point: XCUICoordinate, file: StaticString = #filePath, line: UInt = #line) {
        let back = app.buttons["reader.back"]
        if !back.exists { point.tap() }
        let shown = back.waitForExistence(timeout: 5)
        if !shown { attachReaderFailure(app) }
        XCTAssertTrue(shown, "A blank tap must reveal the reader controls", file: file, line: line)
    }

    @MainActor
    private func assertReaderControlsHidden(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let back = app.buttons["reader.back"]
        let hidden = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: back)
        XCTAssertEqual(XCTWaiter.wait(for: [hidden], timeout: 5), .completed, "The reader back control must be hidden", file: file, line: line)
        XCTAssertFalse(readerProgress(in: app).exists, file: file, line: line)
        for control in ["reader.next", "reader.previous", "reader.first-page"] {
            XCTAssertFalse(app.buttons[control].exists, "The control \(control) must be hidden", file: file, line: line)
        }
    }

    private func assertSamePageFrame(_ expected: CGRect, _ actual: CGRect, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.minX, expected.minX, accuracy: 2, "Controls must not shift the paper horizontally", file: file, line: line)
        XCTAssertEqual(actual.minY, expected.minY, accuracy: 2, "Controls must not shift the paper vertically", file: file, line: line)
        XCTAssertEqual(actual.width, expected.width, accuracy: 2, "Controls must not resize the paper", file: file, line: line)
        XCTAssertEqual(actual.height, expected.height, accuracy: 2, "Controls must not resize the paper", file: file, line: line)
    }

    private func assertPageFitsWindow(_ page: CGRect, window: CGRect, file: StaticString = #filePath, line: UInt = #line) {
        // The rendered border should match the largest centered 500×700 paper the window can hold.
        let scale = min(window.width / 500, window.height / 700)
        XCTAssertEqual(page.width, 500 * scale, accuracy: 8, file: file, line: line)
        XCTAssertEqual(page.height, 700 * scale, accuracy: 8, file: file, line: line)
        XCTAssertEqual(page.midX, window.midX, accuracy: 8, file: file, line: line)
        XCTAssertEqual(page.midY, window.midY, accuracy: 8, file: file, line: line)
    }

    @MainActor
    private func blankCoordinate(on paper: XCUIElement) -> XCUICoordinate {
        // These fixtures print their text toward the left or center of the paper.
        paper.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.12))
    }

    @MainActor
    private func assertRenderedPageCount(_ count: Int, in app: XCUIApplication, timeout: TimeInterval, file: StaticString = #filePath, line: UInt = #line) {
        let expected = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            app.textViews.count == count
        }, object: nil)
        let outcome = XCTWaiter.wait(for: [expected], timeout: timeout)
        if outcome != .completed { attachReaderFailure(app) }
        XCTAssertEqual(outcome, .completed, "Expected \(count) visible PDF text views", file: file, line: line)
    }

    @MainActor
    private func assertProgress(_ text: String, _ progress: XCUIElement, timeout: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line) {
        let expected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND (label == %@ OR value == %@)", text, text), object: progress)
        let outcome = XCTWaiter.wait(for: [expected], timeout: timeout)
        if outcome != .completed { attachReaderFailure(XCUIApplication()) }
        XCTAssertEqual(outcome, .completed, "Expected reader progress \(text)", file: file, line: line)
    }

    @MainActor
    private func pdfPage(in app: XCUIApplication, word: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        // A fixed leaf exposes one page, while the upright PDF text view
        // exposes the whole document and only renders the current page's glyphs.
        let page = app.textViews.containing(.staticText, identifier: word).firstMatch
        let exists = page.waitForExistence(timeout: 5)
        if !exists { attachReaderFailure(app) }
        XCTAssertTrue(exists, "Expected the rendered PDF page containing \(word)", file: file, line: line)
        return page
    }

    @MainActor
    private func tapWord(_ word: String, on page: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let glyphs = page.staticTexts[word].firstMatch
        XCTAssertTrue(glyphs.exists, "Expected the PDF glyphs for \(word)", file: file, line: line)
        glyphs.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
    }

    @MainActor
    private func assertBookDefinition(in app: XCUIApplication, surface: String, meaning: String, timeout: TimeInterval = 6, file: StaticString = #filePath, line: UInt = #line) {
        // Both the PDF and the definition expose the surface. Restrict the
        // assertion to the card on the selected leaf, including its gloss.
        let header = app.staticTexts.matching(NSPredicate(format: "identifier == %@ AND label == %@", "definition.card", surface)).firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: timeout), "Expected a definition for \(surface)", file: file, line: line)
        XCTAssertTrue(app.buttons["Close definition"].exists, file: file, line: line)
        let gloss = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", meaning)).firstMatch
        XCTAssertTrue(gloss.waitForExistence(timeout: 5), "Expected a definition containing \(meaning)", file: file, line: line)
    }

    @MainActor
    private func assertDefinition(in app: XCUIApplication, surface: String, meaning: String, timeout: TimeInterval = 6, file: StaticString = #filePath, line: UInt = #line) {
        // SwiftUI can propagate a container accessibilityIdentifier to its descendants.
        // Locate the actual visible header beside the close button, rather than relying
        // on an identifier that PDF or SwiftUI accessibility may override.
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let close = app.buttons["Close definition"]
            guard close.exists else { return false }
            let closeFrame = close.frame
            return app.staticTexts.matching(NSPredicate(format: "label == %@", surface)).allElementsBoundByIndex.contains { label in
                let frame = label.frame
                return label.isHittable && frame.minY >= closeFrame.minY - 5
                    && frame.maxY <= closeFrame.maxY + 30 && frame.minX < closeFrame.minX
            }
        }, object: nil)
        let outcome = XCTWaiter.wait(for: [expectation], timeout: timeout)
        if outcome != .completed { attachReaderFailure(app) }
        XCTAssertEqual(outcome, .completed, "Expected visible selected surface \(surface) beside the definition close button", file: file, line: line)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", meaning)).firstMatch.waitForExistence(timeout: 5), "Expected definition containing \(meaning)", file: file, line: line)
    }

    @MainActor
    private func assertDefinitionDismissed(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.buttons["Close definition"])
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 5), .completed, file: file, line: line)
    }

    @MainActor
    private func assertReadingAbovePossibleMeanings(_ reading: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let possibleMeanings = app.staticTexts["Possible meanings"]
        XCTAssertTrue(possibleMeanings.waitForExistence(timeout: 5), file: file, line: line)
        let readings = app.staticTexts.matching(NSPredicate(format: "label == %@", reading))
        XCTAssertTrue(readings.allElementsBoundByIndex.contains { label in
            label.isHittable && label.frame.maxY <= possibleMeanings.frame.minY
                && label.frame.minY >= app.buttons["Close definition"].frame.minY
        }, "Expected hiragana \(reading) in the header above Possible meanings, even when it also appears in the scrollable entries", file: file, line: line)
    }

    @MainActor
    private func assertVisibleDictionaryHeadword(_ word: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        for attempt in 0..<40 {
            if app.staticTexts.matching(NSPredicate(format: "label == %@", word)).allElementsBoundByIndex.contains(where: { $0.isHittable }) { return }
            guard attempt < 39 else { break }
            let identified = app.scrollViews.matching(identifier: "definition.senses").firstMatch
            let inheritedIdentifier = app.scrollViews.matching(identifier: "definition.card").firstMatch
            let scroll = identified.exists ? identified : inheritedIdentifier
            guard scroll.exists else { break }
            // Small, held drags keep adjacent viewports overlapping so a short
            // headword cannot be skipped by an inertial full-card swipe.
            let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.78))
            let end = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.52))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: XCUIGestureVelocity(rawValue: 100), thenHoldForDuration: 0.2)
        }
        attachReaderFailure(app)
        XCTFail("Expected an inspectable dictionary headword \(word)", file: file, line: line)
    }

    @MainActor
    private func attachReaderFailure(_ app: XCUIApplication) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.lifetime = .keepAlways
        add(screenshot)
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = "Reader accessibility hierarchy"
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
    }

    @MainActor
    private func assertHighlight(in app: XCUIApplication, region: CGRect, present: Bool, file: StaticString = #filePath, line: UInt = #line) async {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(5))
        var fraction = -1.0
        repeat {
            if let pixels = try? ReaderScreenshot(XCUIScreen.main.screenshot(), screenFrame: app.frame) {
                fraction = pixels.highlightGrayFraction(in: region)
                // Screenshots can outlast an XCTest predicate's deadline. Inspect
                // the returned pixels directly before deciding to time out;
                // nesting a synchronous capture in XCTWaiter can report timeout
                // even after its predicate observed the correct highlight.
                if fraction >= 0, present ? fraction > 0.20 : fraction < 0.10 { return }
            }
            if clock.now >= deadline { break }
            try? await Task.sleep(for: .milliseconds(100))
        } while true
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTFail("Expected light-gray highlight present=\(present) in \(region); measured fraction \(fraction)", file: file, line: line)
    }

    @MainActor
    private func fittedPage(in app: XCUIApplication) throws -> ReaderPageCoordinates {
        let pixels = try ReaderScreenshot(XCUIScreen.main.screenshot(), screenFrame: app.frame)
        let bounds = try XCTUnwrap(pixels.bounds(of: .magenta), "Expected the fixture's magenta page border")
        return ReaderPageCoordinates(frame: bounds)
    }

    @MainActor
    private func registrationPage(in app: XCUIApplication) throws -> ReaderPageCoordinates {
        let pixels = try ReaderScreenshot(XCUIScreen.main.screenshot(), screenFrame: app.frame)
        let bounds = try XCTUnwrap(pixels.bounds(of: .cyan), "Expected both cyan zoom registration marks")
        let scale = bounds.width / 100
        return ReaderPageCoordinates(frame: CGRect(x: bounds.minX - 200 * scale, y: bounds.minY - 322 * scale, width: 500 * scale, height: 700 * scale))
    }

    @MainActor
    private func coordinate(in app: XCUIApplication, at point: CGPoint) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: point.x - app.frame.minX, dy: point.y - app.frame.minY))
    }

    @MainActor
    private func tap(in app: XCUIApplication, at point: CGPoint) {
        coordinate(in: app, at: point).tap()
    }

    @MainActor
    private func drag(in app: XCUIApplication, from start: CGPoint, to end: CGPoint) {
        coordinate(in: app, at: start).press(forDuration: 0.05, thenDragTo: coordinate(in: app, at: end))
    }

    /// Sample the reader interior where the imported paper should be visible.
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

private struct ReaderPageCoordinates {
    let frame: CGRect
    func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: frame.minX + x / 500 * frame.width, y: frame.minY + y / 700 * frame.height)
    }
    func rect(_ rect: CGRect) -> CGRect {
        CGRect(origin: point(rect.minX, rect.minY), size: CGSize(width: rect.width / 500 * frame.width, height: rect.height / 700 * frame.height))
    }
}

/// Screenshot-only geometry and highlight measurements; no production selection
/// bounds, PDF accessibility ranges, or app testing hooks are used here.
private struct ReaderScreenshot {
    enum Marker { case magenta, cyan }
    let width: Int
    let height: Int
    let screenFrame: CGRect
    let bytes: [UInt8]

    init(_ screenshot: XCUIScreenshot, screenFrame: CGRect) throws {
        // XCUIScreen captures the full native raster and carries rotation in
        // UIImage.imageOrientation. Drawing the UIImage applies that metadata;
        // reading cgImage directly would use portrait pixels for landscape taps.
        // XCUIApplication.screenshot() can crop that native raster incorrectly
        // during landscape capture, so callers use XCUIScreen.main instead.
        let source = screenshot.image
        let format = UIGraphicsImageRendererFormat()
        format.scale = source.scale
        format.opaque = true
        let normalized = UIGraphicsImageRenderer(size: source.size, format: format).image { _ in
            source.draw(in: CGRect(origin: .zero, size: source.size))
        }
        let image = try XCTUnwrap(normalized.cgImage)
        width = image.width
        height = image.height
        self.screenFrame = screenFrame
        var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
        try data.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: image.width, height: image.height,
                                                 bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                                 space: CGColorSpaceCreateDeviceRGB(),
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        bytes = data
    }

    func bounds(of marker: Marker) -> CGRect? {
        var minX = width, minY = height, maxX = -1, maxY = -1
        for y in stride(from: 0, to: height, by: 2) {
            for x in stride(from: 0, to: width, by: 2) {
                let index = (y * width + x) * 4
                let red = bytes[index], green = bytes[index + 1], blue = bytes[index + 2]
                let matches: Bool
                switch marker {
                case .magenta: matches = red > 200 && green < 90 && blue > 200
                case .cyan: matches = red < 90 && green > 180 && blue > 180
                }
                if matches { minX = min(minX, x); minY = min(minY, y); maxX = max(maxX, x); maxY = max(maxY, y) }
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        return CGRect(x: screenFrame.minX + CGFloat(minX) / CGFloat(width) * screenFrame.width,
                      y: screenFrame.minY + CGFloat(minY) / CGFloat(height) * screenFrame.height,
                      width: CGFloat(maxX - minX + 2) / CGFloat(width) * screenFrame.width,
                      height: CGFloat(maxY - minY + 2) / CGFloat(height) * screenFrame.height)
    }

    func highlightGrayFraction(in rect: CGRect) -> Double {
        fraction(in: rect) { red, green, blue in
            (216...235).contains(red) && abs(red - green) <= 2 && abs(green - blue) <= 2
        }
    }

    func yellowFraction(in rect: CGRect) -> Double {
        fraction(in: rect) { red, green, blue in
            red > 170 && green > 150 && red - blue > 25 && green - blue > 20
        }
    }

    func selectionBlueFraction(in rect: CGRect) -> Double {
        fraction(in: rect) { red, green, blue in
            blue > 140 && blue - red > 32 && green - red > 20
        }
    }

    func contrastingTextFraction(in rect: CGRect) -> Double {
        let dark = fraction(in: rect) { red, green, blue in
            max(red, green, blue) < 160
        }
        let light = fraction(in: rect) { red, green, blue in
            min(red, green, blue) > 190
        }
        return min(dark, light)
    }

    private func fraction(in rect: CGRect, matching predicate: (Int, Int, Int) -> Bool) -> Double {
        let minX = max(0, min(width, Int((rect.minX - screenFrame.minX) / screenFrame.width * CGFloat(width))))
        let maxX = max(0, min(width, Int((rect.maxX - screenFrame.minX) / screenFrame.width * CGFloat(width))))
        let minY = max(0, min(height, Int((rect.minY - screenFrame.minY) / screenFrame.height * CGFloat(height))))
        let maxY = max(0, min(height, Int((rect.maxY - screenFrame.minY) / screenFrame.height * CGFloat(height))))
        guard minX < maxX, minY < maxY else { return -1 }
        var highlighted = 0
        for y in minY..<maxY {
            for x in minX..<maxX {
                let index = (y * width + x) * 4
                let red = Int(bytes[index]), green = Int(bytes[index + 1]), blue = Int(bytes[index + 2])
                if predicate(red, green, blue) { highlighted += 1 }
            }
        }
        return Double(highlighted) / Double((maxX - minX) * (maxY - minY))
    }
}
