import AppKit
import XCTest
@testable import Timewick
@testable import TimewickCore

final class CountdownTests: XCTestCase {
    @MainActor func testClockTicksOnlyWhileRunning() {
        let clock = Clock()
        var ticks = 0
        let watch = clock.$now.dropFirst().sink { _ in ticks += 1 }
        defer { watch.cancel() }
        RunLoop.current.run(until: Date().addingTimeInterval(1.3))
        XCTAssertEqual(ticks, 0, "a stopped clock, as for a hidden window, never wakes the app")

        clock.running = true
        XCTAssertEqual(ticks, 1, "starting refreshes the time at once")
        XCTAssertLessThan(abs(clock.now.timeIntervalSinceNow), 0.1)
        RunLoop.current.run(until: Date().addingTimeInterval(2.3))
        XCTAssertGreaterThanOrEqual(ticks, 3)

        clock.running = false
        let stopped = ticks
        RunLoop.current.run(until: Date().addingTimeInterval(1.3))
        XCTAssertEqual(ticks, stopped)
    }

    @MainActor func testDashesFollowTheRemainingTime() throws {
        let record = Credential(issuer: "Fixture", account: "dashes", secret: Data("Timewick dashes".utf8), period: 30)
        let clock = Clock()
        let view = CountdownView(record: record, clock: clock)
        view.frame = NSRect(x: 0, y: 0, width: 105, height: 2) // six dashes of 15 pt with 3 pt gaps
        let fills = try XCTUnwrap(view.layer?.sublayers).enumerated().filter { $0.offset % 2 == 1 }.map(\.element)

        // Half the period left: three full dashes, three empty.
        view.refresh(at: Date(timeIntervalSince1970: 15))
        XCTAssertEqual(fills.map(\.frame.width), [15, 15, 15, 0, 0, 0])
        XCTAssertNotEqual(fills[0].backgroundColor, NSColor.systemOrange.cgColor)

        // Four seconds left: the last part of the first dash, in orange.
        view.refresh(at: Date(timeIntervalSince1970: 26))
        XCTAssertEqual(Double(fills[0].frame.width), 15 * 0.8, accuracy: 0.01)
        XCTAssertEqual(fills[1...].map(\.frame.width), [0, 0, 0, 0, 0])
        XCTAssertEqual(fills[0].backgroundColor, NSColor.systemOrange.cgColor)

        // The dashes move with the clock while it runs, and not at all once it stops.
        clock.running = true
        let moving = fills.map(\.frame.width)
        clock.running = false
        RunLoop.current.run(until: Date().addingTimeInterval(1.2))
        XCTAssertEqual(fills.map(\.frame.width), moving)
    }
}
