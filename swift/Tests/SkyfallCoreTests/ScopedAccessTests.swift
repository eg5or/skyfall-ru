import Foundation
import Testing
@testable import SkyfallCore

/// No live permission requests, running-app scan, or changes to defaults.
@Suite struct ScopedAccessTests {
    @Test func firstLaunchAndExplicitRemoval() {
        let first = ScopedAccess.decode(nil)
        #expect(first.count == 1)
        #expect(first.first?.bundleId == "com.apple.calculator")
        #expect(first.first?.url == "/System/Applications/Calculator.app")
        #expect(ScopedAccess.decode(ScopedAccess.encode([])).isEmpty)
        #expect(ScopedAccess.decode("broken").isEmpty)
        #expect(ScopedAccess.decode([["id": "com.apple.mail"]]).isEmpty)
    }

    @Test func savedSelectionsAreValidated() {
        let calculator = ScopedAccess.calculator
        let wrongID = AppRef(bundleId: "com.apple.mail", name: "Mail", url: calculator.url)
        let missing = AppRef(bundleId: "com.apple.calculator", name: "Calculator")
        let relative = AppRef(bundleId: "com.apple.calculator", name: "Calculator", url: "Calculator.app")
        let saved = ScopedAccess.encode([wrongID, missing, relative, calculator, calculator])
        #expect(ScopedAccess.decode(saved) == [calculator])
        #expect(ScopedAccess.decode([["id": "*", "name": "All", "path": "/System/Applications/Calculator.app"]]).isEmpty)
    }

    @Test(arguments: [
        "*", "com.apple.*", "com.apple..calculator", "", "io.github.skyfall-ru.app",
        "com.apple.WindowServer", "com.apple.systemuiserver", "com.apple.loginwindow",
        "com.apple.SecurityAgent", "com.apple.systemevents", "com.apple.dock",
    ])
    func excludesBroadOrSystemTargets(_ id: String) {
        #expect(!ScopedAccess.validID(id))
    }

    @Test func checksBothIdentifierAndLocation() {
        let app = ScopedAccess.calculator
        #expect(ScopedAccess.matches(app, in: [app]))
        #expect(!ScopedAccess.matches(app, in: []))
        let duplicate = AppRef(bundleId: app.bundleId, name: app.name, url: "/tmp/Calculator.app")
        let different = AppRef(bundleId: "com.apple.mail", name: app.name, url: app.url)
        #expect(!ScopedAccess.matches(duplicate, in: [app]))
        #expect(!ScopedAccess.matches(different, in: [app]))
    }

    @Test func testRunnerCannotGrantItselfAccess() {
        #expect(!ScopedAccess.enabled)
        #expect(!ScopedAccess.ready)
        #expect(!ScopedAccess.permits(ScopedAccess.calculator))
        #expect(!ScopedAccess.permits(ScopedAccess.calculator.bundleId))
        #expect(!ScopedAccess.permits(pid: ProcessInfo.processInfo.processIdentifier))
        #expect(!ScopedAccess.permits(pid: 0))
    }
}
