import XCTest
@testable import Timewick

final class ThemeTests: XCTestCase {
    @MainActor func testThemeFollowsSystemUntilChosenAndSurvivesRelaunch() throws {
        let suite = "Timewick.theme.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(defaults: defaults)
        XCTAssertNil(model.theme)
        for theme in [AppTheme.dark, .light] {
            model.theme = theme
            XCTAssertEqual(AppModel(defaults: defaults).theme, theme)
        }
    }
}
