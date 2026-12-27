import AppKit
import ApplicationServices
import Foundation

/// A proposal holds the exact AX object shown in the preview. It cannot
/// fall back to a coordinate, keystroke or another control with the same name.
public struct ScopedButton: @unchecked Sendable {
    public let label: String
    public let pid: Int32
    private let window: AXUIElement
    private let button: AXUIElement
    private let owner: NSRunningApplication

    @MainActor public static func read(pid: Int32) throws -> [ScopedButton] {
        let session = try WindowReader(pid: pid)
        let window = try session.focusedWindow()
        var pending: [(AXUIElement, Int)] = [(window, 0)]
        var buttons: [ScopedButton] = []
        var remaining = 255
        while let (element, depth) = pending.popLast() {
            if depth > 0 {
                let info = try session.structure(element)
                if info.role == "AXButton" {
                    if let label = try session.label(element, info: info, in: window) {
                        buttons.append(ScopedButton(
                            label: label, pid: pid, window: window, button: element, owner: session.owner
                        ))
                    }
                    continue
                }
                // Do not descend into menus, text controls, web content or toolbars.
                guard WindowReader.containers.contains(info.role) else { continue }
            }
            guard depth < 16 else { throw WindowReader.limit }
            let children = try session.children(element, limit: remaining)
            remaining -= children.count
            pending += children.reversed().map { ($0, depth + 1) }
        }
        try session.requireFocus(window)
        return buttons
    }

    /// The caller has obtained explicit confirmation. Check again in case
    /// focus, the window, the grant, the control or its meaning changed.
    @MainActor public func press() throws {
        let session = try WindowReader(pid: pid)
        guard !owner.isTerminated, owner.isEqual(session.owner) else { throw WindowReader.changed }
        try session.requireFocus(window)
        let info = try session.structure(button)
        guard try session.label(button, info: info, in: window) == label else { throw WindowReader.changed }
        try session.requireFocus(window)
        try session.check(button)
        guard AXUIElementPerformAction(button, "AXPress" as CFString) == .success else {
            // A timeout can mean the target already acted. Never retry a press.
            throw SkyfallError("Приложение не подтвердило нажатие. Проверьте результат.")
        }
    }

    static func buttonName(title: String?, description: String?, identifier: String?, calculator: Bool) -> String? {
        let names = [title, description].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0.count <= 100 && !$0.contains(where: { $0.isNewline }) }
        if calculator {
            let digits = names.map { ScopedCommand.canonical($0, calculator: true) }
                .filter { $0.utf8.count == 1 && $0.first?.isNumber == true }
            var candidates = Set(digits)
            if let id = identifier, id.hasPrefix("numberButton-") {
                let digit = String(id.dropFirst("numberButton-".count))
                if digit.utf8.count == 1, digit.first?.isNumber == true { candidates.insert(digit) }
            }
            if !candidates.isEmpty { return candidates.count == 1 ? candidates.first : nil }
        }
        return names.first
    }
}

@MainActor private struct WindowReader {
    typealias Attributes = [String: CFTypeRef]
    typealias Info = (role: String, subrole: String?, attributes: Attributes)
    static let containers: Set<String> = [
        "AXGroup", "AXScrollArea", "AXSplitGroup", "AXLayoutArea", "AXLayoutItem",
        "AXGrid", "AXRow", "AXColumn", "AXList", "AXUnknown",
    ]
    static let changed = SkyfallError("Проверьте доступ к выбранному приложению и его активное окно.")
    static let limit = SkyfallError("Не удалось безопасно проверить все кнопки окна.")
    private static let dialog = SkyfallError("В диалоговом окне голосовые нажатия отключены.")
    let owner: NSRunningApplication
    let app: AXUIElement
    let pid: Int32
    private let calculator: Bool
    private let deadline = ContinuousClock.now.advanced(by: .milliseconds(1500))

    init(pid: Int32) throws {
        guard pid > 0, let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier == pid, let target = ScopedAccess.target(pid: pid)
        else { throw Self.changed }
        self.owner = front
        self.pid = pid
        self.app = AXUIElementCreateApplication(pid)
        self.calculator = target.bundleId == ScopedCommand.calculator
    }

    /// Bound each remote call as well as the whole walk. No system-wide AX object.
    func check(_ element: AXUIElement) throws {
        guard ContinuousClock.now < deadline, !Task.isCancelled else { throw Self.limit }
        var actual: pid_t = 0
        guard !owner.isTerminated, owner.isActive, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              AXUIElementGetPid(element, &actual) == .success, actual == pid,
              ScopedAccess.permits(pid: pid), AXUIElementSetMessagingTimeout(element, 0.12) == .success
        else { throw Self.changed }
    }

    private func attributes(_ element: AXUIElement, _ names: [String]) throws -> Attributes {
        try check(element)
        var values: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, names as CFArray, AXCopyMultipleAttributeOptions(), &values) == .success,
              let items = values as? [CFTypeRef], items.count == names.count else { throw Self.changed }
        var result: Attributes = [:]
        for (name, value) in zip(names, items) {
            // Unsupported attributes are returned as AXValue errors.
            if CFGetTypeID(value) != AXValueGetTypeID(), CFGetTypeID(value) != CFNullGetTypeID() {
                result[name] = value
            }
        }
        return result
    }

    func focusedWindow() throws -> AXUIElement {
        let focus = try attributes(app, ["AXFocusedWindow"])
        guard let window = focus["AXFocusedWindow"].flatMap(axElement(of:)) else { throw Self.changed }
        let info = try structure(window)
        guard info.role == "AXWindow", info.subrole == "AXStandardWindow",
              (info.attributes["AXMinimized"] as? Bool) != true else { throw Self.dialog }
        return window
    }

    func requireFocus(_ window: AXUIElement) throws {
        guard CFEqual(try focusedWindow(), window) else { throw Self.changed }
    }

    func structure(_ element: AXUIElement) throws -> Info {
        let info = try attributes(element, [
            "AXRole", "AXSubrole", "AXModal", "AXMinimized", "AXEnabled", "AXHidden", "AXWindow", "AXSheets",
        ])
        guard let role = cfToString(info["AXRole"]) else { throw Self.changed }
        let subrole = cfToString(info["AXSubrole"])
        guard role != "AXSheet", role != "AXDialog", subrole?.contains("Dialog") != true,
              (info["AXModal"] as? Bool) != true, (info["AXSheets"] as? [CFTypeRef])?.isEmpty != false
        else { throw Self.dialog }
        return (role, subrole, info)
    }

    func label(_ button: AXUIElement, info: Info, in window: AXUIElement) throws -> String? {
        // Exclude the window's close, minimize, zoom and full-screen controls.
        guard info.role == "AXButton", info.subrole == nil || info.subrole == "AXUnknown",
              (info.attributes["AXEnabled"] as? Bool) == true, (info.attributes["AXHidden"] as? Bool) != true,
              let parent = info.attributes["AXWindow"].flatMap(axElement(of:)), CFEqual(parent, window)
        else { return nil }
        try check(button)
        guard supportsPress(button) else { return nil }
        let keys = calculator ? ["AXTitle", "AXDescription", "AXIdentifier"] : ["AXTitle", "AXDescription"]
        let text = try attributes(button, keys)
        return ScopedButton.buttonName(
            title: cfToString(text["AXTitle"]), description: cfToString(text["AXDescription"]),
            identifier: cfToString(text["AXIdentifier"]), calculator: calculator
        )
    }

    func children(_ element: AXUIElement, limit: Int) throws -> [AXUIElement] {
        try check(element)
        var count = 0
        let status = AXUIElementGetAttributeValueCount(element, "AXChildren" as CFString, &count)
        if status == .attributeUnsupported || status == .noValue { return [] }
        guard status == .success, count >= 0, count <= limit else { throw Self.limit }
        if count == 0 { return [] }
        try check(element)
        var array: CFArray?
        guard AXUIElementCopyAttributeValues(element, "AXChildren" as CFString, 0, count, &array) == .success,
              let values = array as? [CFTypeRef], values.count == count else { throw Self.changed }
        return try values.map { value in
            guard let element = axElement(of: value) else { throw Self.changed }
            return element
        }
    }
}
