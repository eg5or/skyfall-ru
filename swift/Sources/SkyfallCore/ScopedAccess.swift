import AppKit
import ApplicationServices
import Foundation

/// A selected target must also have a macOS grant. A broader system grant
/// does not expand this list. No scan of installed or running apps is needed.
public enum ScopedAccess {
    private static let appID = "io.github.skyfall-ru.app"
    private static let selectionKey = "skyfall.selectedApplications.v1"
    static let calculator = AppRef(
        bundleId: "com.apple.calculator", name: "Calculator", url: "/System/Applications/Calculator.app"
    )

    public static var enabled: Bool {
        AccessibilityAccess.isSplit && Bundle.main.bundleIdentifier == appID
    }

    /// Missing preferences on the first launch select just Calculator.
    /// Explicitly removing the last application must leave the list empty.
    public static var targets: [AppRef] {
        let saved = UserDefaults.standard.persistentDomain(forName: appID)?[selectionKey]
        return decode(saved)
    }

    public static var selectedNames: [String] {
        targets.map { $0.bundleId == calculator.bundleId ? "Калькулятор" : $0.name }
    }

    /// Changing the list grants no access in System Settings.
    public static func select(_ apps: [AppRef]) {
        guard enabled else { return }
        UserDefaults.standard.set(encode(apps), forKey: selectionKey)
    }

    public static var ready: Bool {
        enabled && targets.contains { trusted($0.bundleId, prompt: false) }
    }

    /// One prompt per explicit request. Never fall back to a general AX request.
    public static func requestSelected() {
        guard enabled, let pending = targets.first(where: { !trusted($0.bundleId, prompt: false) }) else { return }
        _ = trusted(pending.bundleId, prompt: true)
    }

    public static func permits(_ bundleID: String) -> Bool {
        enabled && targets.contains { $0.bundleId == bundleID } && trusted(bundleID, prompt: false)
    }

    public static func permits(_ app: AppRef) -> Bool {
        enabled && matches(app, in: targets) && trusted(app.bundleId, prompt: false)
    }

    public static func permits(pid: Int32) -> Bool {
        target(pid: pid) != nil
    }

    /// Resolve the actual PID immediately before each read or action. A
    /// duplicate bundle ID in another path is not a selected application.
    public static func target(pid: Int32) -> AppRef? {
        guard enabled, pid > 0, pid != ProcessInfo.processInfo.processIdentifier,
              let process = NSRunningApplication(processIdentifier: pid), !process.isTerminated,
              process.activationPolicy == .regular,
              let id = process.bundleIdentifier, let path = process.bundleURL?.path,
              let selected = targets.first(where: { $0.bundleId == id && $0.url == path }),
              trusted(id, prompt: false)
        else { return nil }
        return selected
    }

    private static func trusted(_ id: String, prompt: Bool) -> Bool {
        guard enabled, validID(id),
              let target = AccessibilityAccess.systemConstant("kAXTrustedCheckOptionTargetBundleIdentifier"),
              let all = AccessibilityAccess.systemConstant("kAXTrustedCheckTargetAllApplications"),
              id != (all as String)
        else { return false }
        let options: [CFString: Any] = [
            "AXTrustedCheckOptionPrompt" as CFString: prompt,
            target: id as CFString,
        ]
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    static func matches(_ app: AppRef, in selected: [AppRef]) -> Bool {
        guard let path = app.url else { return false }
        return selected.contains { $0.bundleId == app.bundleId && $0.url == path }
    }

    static func validID(_ id: String) -> Bool {
        let parts = id.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2, parts.allSatisfy({ !$0.isEmpty }),
              id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == ".") })
        else { return false }
        let excluded = [
            appID, "com.apple.windowserver", "com.apple.systemuiserver", "com.apple.dock",
            "com.apple.loginwindow", "com.apple.securityagent", "com.apple.systemevents",
        ]
        return !excluded.contains(id.lowercased())
    }

    private static func validated(_ apps: [AppRef]) -> [AppRef] {
        var seen = Set<String>()
        return apps.filter { app in
            guard validID(app.bundleId), let path = app.url, path.hasPrefix("/"),
                  !app.name.isEmpty, !path.contains("\0") else { return false }
            let url = URL(fileURLWithPath: path, isDirectory: true)
            return url.pathExtension == "app" && url.standardizedFileURL.resolvingSymlinksInPath().path == path
                && Bundle(url: url)?.bundleIdentifier == app.bundleId && seen.insert(app.bundleId).inserted
        }
    }

    static func encode(_ apps: [AppRef]) -> [[String: String]] {
        validated(apps).map { app in
            ["id": app.bundleId, "path": app.url ?? "", "name": app.name]
        }
    }

    static func decode(_ saved: Any?) -> [AppRef] {
        guard let saved else { return [calculator] }
        guard let entries = saved as? [[String: String]] else { return [] }
        let apps = entries.compactMap { entry -> AppRef? in
            guard let id = entry["id"], let path = entry["path"], let name = entry["name"] else { return nil }
            return AppRef(bundleId: id, name: name, url: path)
        }
        // Validate again on read in case the user moved or replaced the app.
        return validated(apps)
    }
}
