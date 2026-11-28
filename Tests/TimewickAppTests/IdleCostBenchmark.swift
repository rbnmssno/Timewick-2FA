// Opt-in measurement of what the open window costs: TIMEWICK_BENCH=1 swift test --filter IdleCostBenchmark
// Three synthetic accounts in a temporary keychain. Never reads the production keychain.
import AppKit
import Darwin
import XCTest
@testable import Timewick
@testable import TimewickCore

final class IdleCostBenchmark: XCTestCase {
    /// CPU time of the calling (main) thread: the window's work all happens there, and the test runner's
    /// own threads stay out of the number.
    private func cpuSeconds() -> Double {
        var info = thread_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<natural_t>.size)
        let thread = mach_thread_self()
        defer { mach_port_deallocate(mach_task_self_, thread) }
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { thread_info(thread, thread_flavor_t(THREAD_BASIC_INFO), $0, &count) }
        }
        func seconds(_ t: time_value_t) -> Double { Double(t.seconds) + Double(t.microseconds) / 1_000_000 }
        return seconds(info.user_time) + seconds(info.system_time)
    }

    private func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
    }

    /// CPU milliseconds per second while the main run loop runs for `seconds`.
    @MainActor private func measure(_ seconds: Double) -> Double {
        let start = cpuSeconds()
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
        return (cpuSeconds() - start) * 1000 / seconds
    }

    /// Hand window server events to AppKit as NSApplication.run does, so occlusion changes arrive.
    @MainActor private func pump(_ seconds: Double) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if let event = NSApp.nextEvent(matching: .any, until: end, inMode: .default, dequeue: true) { NSApp.sendEvent(event) }
        }
    }

    @MainActor func testOpenWindowCost() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TIMEWICK_BENCH"] == "1", "set TIMEWICK_BENCH=1 to measure")
        let application = NSApplication.shared
        application.setActivationPolicy(.regular)
        if !application.isRunning { application.finishLaunching() }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let pass = Array(UUID().uuidString.utf8)
        var keychain: SecKeychain?
        _ = pass.withUnsafeBytes { SecKeychainCreate(dir.appendingPathComponent("bench.keychain").path, UInt32(pass.count), $0.baseAddress, false, nil, &keychain) }
        let kc = try XCTUnwrap(keychain)
        defer { SecKeychainDelete(kc) }
        let vault = Vault(service: "Timewick.bench." + UUID().uuidString, directory: dir, keychain: kc)
        _ = try vault.add([("GitHub", "robert@example.com"), ("Google", "studio@example.com"), ("Figma", "robert@example.com")].enumerated().map {
            Credential(issuer: $1.0, account: $1.1, secret: Data("Timewick bench \($0)".utf8))
        })
        let suite = "Timewick.bench." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let idle = measure(3)
        let before = footprintMB()
        let model = AppModel(vault: vault, defaults: defaults)
        let controller = AppDelegate(model: model)
        controller.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        application.activate(ignoringOtherApps: true)
        let window = try XCTUnwrap(controller.window)
        defer { window.orderOut(nil) }
        pump(2)
        let early = footprintMB()
        let visible = measure(12)
        let after = footprintMB()
        print(String(format: "BENCH footprint after launch %.1f MB, after 12 s %.1f MB", early, after))

        // Cover the window completely with an opaque one.
        let cover = NSWindow(contentRect: window.frame.insetBy(dx: -40, dy: -40), styleMask: .borderless, backing: .buffered, defer: false)
        cover.isReleasedWhenClosed = false
        cover.backgroundColor = .gray
        cover.level = .floating
        cover.orderFront(nil)
        pump(3)
        if let mark = ProcessInfo.processInfo.environment["TIMEWICK_BENCH_MARK"] { FileManager.default.createFile(atPath: mark, contents: nil) }
        let covered = measure(ProcessInfo.processInfo.environment["TIMEWICK_BENCH_MARK"] == nil ? 8 : 12)
        cover.orderOut(nil)

        pump(1)
        window.miniaturize(nil)
        pump(1.5)
        let minimized = measure(8)
        window.deminiaturize(nil)
        pump(1)

        print(String(format: "BENCH idle %.2f ms/s | visible %.2f ms/s | covered %.2f ms/s | minimized %.2f ms/s | footprint %.1f -> %.1f MB",
                     idle, visible, covered, minimized, before, after))
    }
}
