import XCTest

final class BreadcrumbUITests: XCTestCase {
    func testFullPathIsVisibleAndAncestorsJump() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-library"]
        app.launch()

        let moviesFolder = app.buttons["Movies"]
        XCTAssertTrue(moviesFolder.waitForExistence(timeout: 10))
        moviesFolder.tap()
        XCTAssertTrue(app.buttons["SciFi"].waitForExistence(timeout: 5))
        app.buttons["SciFi"].tap()
        XCTAssertTrue(app.buttons["2026"].waitForExistence(timeout: 5))
        app.buttons["2026"].tap()

        let root = app.buttons["资料库"]
        let movies = app.buttons["Movies"]
        let scifi = app.buttons["SciFi"]
        let current = app.staticTexts["2026，当前位置"]

        XCTAssertTrue(root.waitForExistence(timeout: 5))
        XCTAssertTrue(movies.exists)
        XCTAssertTrue(scifi.exists)
        XCTAssertTrue(current.exists)
        XCTAssertTrue(root.isHittable)
        XCTAssertTrue(movies.isHittable)
        XCTAssertTrue(scifi.isHittable)
        XCTAssertGreaterThan(root.frame.width, 20)
        XCTAssertGreaterThan(movies.frame.width, 20)
        XCTAssertGreaterThan(scifi.frame.width, 20)

        movies.tap()
        XCTAssertTrue(app.buttons["SciFi"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Movies，当前位置"].exists)
        XCTAssertFalse(app.buttons["Movies"].exists)

        app.buttons["资料库"].tap()
        XCTAssertTrue(app.staticTexts["资料库，当前位置"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Movies"].waitForExistence(timeout: 5))
    }
}
