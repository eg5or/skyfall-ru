import Testing
@testable import SkyfallCore

struct ScopedCommandTests {
    private let app = AppRef(bundleId: "com.apple.calculator", name: "Calculator", url: "/System/Applications/Calculator.app")

    @Test func requiresAnExplicitMatch() {
        #expect(ScopedCommand.parse("Открой Калькулятор.", allowed: [app]) == .open(app))
        #expect(ScopedCommand.parse("Открой калькулятор", allowed: []) == .unavailable)
        #expect(ScopedCommand.parse("Открой Сафари", allowed: [app]) == .unavailable)
        #expect(ScopedCommand.parse("Открой калькулятор и терминал", allowed: [app]) == .unavailable)
        #expect(ScopedCommand.parse("Закрой все окна", allowed: [app]) == .unavailable)
        #expect(ScopedCommand.parse("Не открывай калькулятор", allowed: [app]) == .cancel)
        #expect(ScopedCommand.parse("Да.", allowed: [app]) == .cancel)
        #expect(ScopedCommand.parse("Стоп!", allowed: [app]) == .cancel)
    }

    @Test func calculatorOnly() {
        #expect(ScopedCommand.parse("Нажми пять.", allowed: [app]) == .press("пять"))
        #expect(ScopedCommand.exactIndex("пять", labels: ["4", "5", "6"], calculator: true) == 1)
        #expect(ScopedCommand.exactIndex("пять", labels: ["5", "five"], calculator: true) == nil)
        #expect(ScopedCommand.exactIndex("пять", labels: ["5"], calculator: false) == nil)
        #expect(ScopedCommand.exactIndex("плюс", labels: ["+", "−"], calculator: true) == 0)
        #expect(ScopedCommand.exactIndex("стереть", labels: ["AC"], calculator: true) == nil)
        #expect(ScopedButton.buttonName(title: nil, description: "Пять", identifier: "numberButton-5", calculator: true) == "5")
        #expect(ScopedButton.buttonName(title: "1", description: "2", identifier: nil, calculator: true) == nil)
    }

    @Test @MainActor func deniedPidNeverFallsBackToSystemWide() {
        #expect(throws: (any Error).self) { try ScopedButton.read(pid: 0) }
        #expect(throws: (any Error).self) { try ScopedButton.read(pid: -1) }
    }
}
