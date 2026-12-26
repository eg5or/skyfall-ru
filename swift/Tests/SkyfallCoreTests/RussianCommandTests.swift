import Foundation
import Testing
@testable import SkyfallCore

/// Transcript → proposed action only. No microphone, model or posted events.
@Suite struct RussianCommandTests {
    private func args(_ task: String) -> ActArgs {
        ActArgs(
            task: task, treeFile: nil, image: nil, threshold: 0.9, noVision: true, shortlist: nil,
            model: URL(fileURLWithPath: "/nonexistent"), litertLib: nil, dispatchDir: nil
        )
    }

    private func button(_ label: String, dialog: String? = nil) -> Element {
        var item = Element(id: "1", role: "AXButton", label: label, x: 10, y: 120, width: 80, height: 24, enabled: true)
        item.dialog = dialog
        return item
    }

    private func plan(_ task: String, elements: [Element] = []) -> Decision? {
        var timings = Timings()
        return cascadeRules(
            args(task), elements: elements, frontApp: FrontAppInfo(name: "Safari", bundleId: "com.apple.Safari"),
            timings: &timings, totalStarted: .now()
        )
    }

    @Test(arguments: [
        ("Пожалуйста, прокрути вниз.", Command.scroll(.down, amount: 1)),
        ("пролистай страницу вверх", .scroll(.up, amount: 1)),
        ("Прокрутим вверх.", .scroll(.up, amount: 1)), ("прокрутим вниз", .scroll(.down, amount: 1)),
        ("Следующая вкладка", .nextTab), ("перейди на предыдущую вкладку", .prevTab),
        ("открой новую вкладку", .newTab), ("закрой вкладку", .closeTab),
        ("новое окно", .newWindow), ("закрой окно", .closeWindow(name: nil)),
        ("назад", .back), ("вперёд", .forward), ("обнови страницу", .reload),
        ("увеличь масштаб", .zoomIn), ("найди на странице Письмо", .find(text: "письмо")),
        ("найди Москву на этой странице", .find(text: "москву")),
        ("выдели всё", .selectAll), ("скопируй выделенное", .copy), ("вставь", .paste),
        ("сохрани документ", .save), ("отмени действие", .undo),
        ("нажми пробел", .press(KeyCombo(machine: "space")!)),
        ("нажми клавишу Enter", .press(KeyCombo(machine: "return")!)),
        ("нажми стрелку вниз", .press(KeyCombo(machine: "down")!)),
        ("нажми 7", .press(KeyCombo(machine: "7")!)),
        ("Стоп!", .sessionControl(verb: "stop")), ("отмена", .sessionControl(verb: "stop")),
    ])
    func grammar(said: String, expected: Command) {
        #expect(parseRequest(said) == .single(expected))
        #expect(parseRequest(said.decomposedStringWithCanonicalMapping) == .single(expected))
    }

    @Test(arguments: [
        ("Открой Сафари.", "com.apple.Safari"), ("пожалуйста, открой Safari", "com.apple.Safari"),
        ("открой калькулятор", "com.apple.calculator"), ("запусти приложение Заметки", "com.apple.Notes"),
    ])
    func apps(said: String, expected: String) throws {
        let decision = try #require(plan(said))
        guard case .open(let app)? = decision.actions.first else {
            Issue.record("Expected an open action")
            return
        }
        #expect(app.bundleId == expected)
        #expect(decision.actions.count == 1)
        #expect(!decision.continues)
    }

    @Test func dictation() throws {
        let text = "Привет, Ёжик! archive.org"
        let task = "Пожалуйста, напечатай " + text
        #expect(parseRequest(task) == .single(.type(text: text)))
        #expect(CustomWords.apply(task, user: ["Ёжик": "тест"]) == task)
        let decision = try #require(plan(task))
        guard case .type(let typed, _)? = decision.actions.first else {
            Issue.record("Expected typing")
            return
        }
        #expect(typed == text)
        #expect(decision.actions.count == 1)
        #expect(parseRequest("введи мой пароль") == nil)
    }

    @Test(arguments: ["Напечатай «Доброе утро»", "Напечатай \"Доброе утро\"", "Напечатай \"Доброе утро\"."])
    func quotedDictation(said: String) throws {
        let decision = try #require(plan(said))
        guard case .type(let typed, _)? = decision.actions.first else {
            Issue.record("Expected typing")
            return
        }
        #expect(typed == "Доброе утро")
    }

    @Test(arguments: [
        ("Нажми Сохранить", "Сохранить", false), ("нажми на кнопку «Удалить»", "Удалить", true),
        ("Пожалуйста, кликни по ссылке Отправить.", "Отправить", true), ("нажми Buy", "Buy", true),
    ])
    func clicks(said: String, label: String, confirm: Bool) throws {
        #expect(Language.isRussianClick(said))
        let decision = try #require(plan(said, elements: [button(label)]))
        guard case .click(let target, _, _)? = decision.actions.first else {
            Issue.record("Expected a click")
            return
        }
        #expect(target.label == label)
        #expect(decision.needsConfirmation == confirm)
    }

    @Test(arguments: [
        "Не открывай Сафари", "не нажимай «Удалить»", "не нажимай \"Удалить\"",
        "Нет, запусти калькулятор", "Открой Safari и не нажимай Отправить", "Пожалуйста, ничего не делай",
        "Никогда не нажимай «Купить»", "open Safari не надо", "нажми «Отправить», нет",
    ])
    func rejection(task: String) throws {
        #expect(parseRequest(task) == nil)
        #expect(!Language.isRussianClick(task))
        #expect(CustomWords.apply(task, user: ["не": "сейчас"]) == task)
        let controls = [button("Удалить"), button("Отправить"), button("Купить")]
        let first = try #require(plan(task, elements: controls))
        var model: (any Model)?
        var timings = Timings()
        let second = try cascadeDecide(
            args(task), elements: controls, frontApp: nil, model: &model, timings: &timings, totalStarted: .now()
        )
        for decision in [first, second] {
            #expect(decision.actions.count == 1)
            guard case .decline? = decision.actions.first else {
                Issue.record("Expected a refusal")
                return
            }
            #expect(decision.click == nil)
            #expect(!decision.continues)
        }
        #expect(model == nil)
    }

    @Test(arguments: [
        "Удалить навсегда", "Переместить в корзину", "Стереть", "Сбросить настройки", "Удалить приложение",
        "Купить", "Оплатить", "Оформить заказ", "Подписаться", "Подтвердить", "Опубликовать", "Отправить",
        "Выйти из учётной записи", "Отменить подписку", "Разрешить", "Установить", "Не сохранять",
    ])
    func risky(label: String) {
        let action = PlannedAction.click(element: button(label), x: 10, y: 120)
        #expect(needsConfirmationAction(task: "click this", action: action, frontAppName: "Safari"))
    }

    @Test func dialogsAndFields() {
        let warning = "Файл будет удалён. Это действие нельзя отменить."
        #expect(agreesToRiskyDialog(button("ОК", dialog: warning)))
        #expect(!agreesToRiskyDialog(button("Отмена", dialog: warning)))
        #expect(agreesToRiskyDialog(button("Не сохранять", dialog: "Изменения будут потеряны.")))
        #expect(isUnaskedChange(task: "открой сайт", element: button("Предоставить доступ")))
        #expect(!isUnaskedChange(task: "открой сайт", element: button("Не разрешать")))
        #expect(isSecretField("Введите пароль"))
        #expect(isChatOrMailApp("Сообщения"))
        #expect(isTerminalApp("Терминал"))
        #expect(requestNamesElement(task: "Удали письмо", element: button("Delete")))
        for label in ["Отправленные", "Мои заказы", "Недавно удалённые", "Сохранить", "Следующая вкладка"] {
            #expect(!isHighRisk(button(label)))
        }
    }

    @Test func vocabulary() {
        #expect(Language.russian.answers.yes.contains("да"))
        #expect(Language.russian.answers.no.contains("нет"))
        #expect(Language.isStop("Остановись!"))
        #expect(!Language.isStop("останови музыку"))
        #expect(!Language.isStop("не останавливайся"))
        #expect(Language.russian.commands.repeated.isEmpty)
        for command in Set(Language.russian.commands.whole.values) {
            #expect(parseRequest(command) != nil, "\(command)")
        }
    }
}
