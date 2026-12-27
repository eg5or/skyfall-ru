import AppKit
import AVFoundation
import Combine
import UniformTypeIdentifiers
import SkyfallCore
import SkyfallSession

/// The model sees only the labels of buttons in the selected process. It cannot
/// produce an app name, coordinate, or arbitrary event to execute.
private actor ButtonPicker {
    private var model: FfiModel?

    func suggest(_ query: String, labels: [String]) throws -> Int? {
        guard !labels.isEmpty, labels.count < 64 else { return nil }
        let engine = try model ?? FfiModel(
            model: SkyfallCore.modelRoot().appendingPathComponent(LITERT_MODEL_FILENAME),
            libOverride: nil, dispatchOverride: nil
        )
        model = engine
        let elements = labels.map { ModelElement(role: "button", label: $0) }
        let pick = try engine.decide(elements, task: query, shortlist: nil)
        guard let index = pick.index, labels.indices.contains(index), pick.p >= 0.95 else { return nil }
        let check = try engine.decideShuffled(elements, task: query, shortlist: nil)
        guard check.index == index, check.p >= 0.95 else { return nil }
        return index
    }
}

@MainActor
final class ScopedSession: ObservableObject {
    enum Proposal {
        case open(AppRef)
        case button(String, ScopedButton)
        var title: String {
            switch self {
            case let .open(app): return "Открыть «\(ScopedSession.name(app))»"
            case let .button(name, button): return "Нажать «\(button.label)» в «\(name)»"
            }
        }
    }

    nonisolated static func name(_ app: AppRef) -> String {
        app.bundleId == ScopedCommand.calculator ? "Калькулятор" : app.name
    }

    @Published var text = ""
    @Published var status = "Зажмите ⌥ Пробел или нажмите на микрофон."
    @Published private(set) var listening = false
    @Published private(set) var busy = false
    @Published private(set) var proposal: Proposal?
    @Published private(set) var targets = ScopedAccess.targets
    @Published var previewOnly = true
    @Published var shortcutAvailable = true
    @Published var managing = false
    var reveal: (() -> Void)?

    private let audio = ScopedVoice()
    private let picker = ButtonPicker()
    private var generation = 0
    private var timeout: Task<Void, Never>?
    private var heldByKey = false
    private var initialPID: Int32?
    private var expires = Date.distantPast
    private var foregroundPID: Int32? { NSWorkspace.shared.frontmostApplication?.processIdentifier }

    func cancel() {
        generation += 1
        timeout?.cancel()
        timeout = nil
        audio.cancel()
        listening = false
        busy = false
        proposal = nil
        status = "Остановлено."
    }

    func start(byKey: Bool) {
        guard !listening, !busy, !managing else { return }
        cancel()
        reveal?()
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            status = "Разрешите микрофон, затем повторите команду."
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
            return
        }
        let token = generation
        initialPID = foregroundPID
        heldByKey = byKey
        do {
            try audio.start()
            listening = true
            text = ""
            status = byKey ? "Слушаю. Отпустите ⌥ Пробел, чтобы закончить." : "Слушаю. Нажмите «Готово», когда закончите."
            timeout = Task { [weak self] in
                try? await Task.sleep(for: .seconds(12))
                guard let self, self.generation == token, self.listening else { return }
                self.cancel()
                self.status = "Запись остановлена через 12 секунд. Скажите короче."
            }
        } catch { status = (error as? SkyfallError)?.description ?? error.localizedDescription }
    }

    func finish(byKey: Bool) {
        guard listening, !byKey || heldByKey else { return }
        timeout?.cancel()
        listening = false
        busy = true
        status = "Распознаю на этом Mac…"
        let token = generation
        Task {
            do {
                let phrase = try await audio.finish()
                guard generation == token else { return }
                text = phrase
                await plan(phrase, startPID: initialPID, token: token)
            } catch {
                if generation == token { status = (error as? SkyfallError)?.description ?? error.localizedDescription }
            }
            if generation == token { busy = false }
        }
    }

    func typed() {
        guard !busy, !listening, !managing else { return }
        cancel()
        let token = generation, task = text, pid = foregroundPID
        busy = true
        Task {
            await plan(task, startPID: pid, token: token)
            if generation == token { busy = false }
        }
    }

    func previewOpen(_ app: AppRef) {
        guard !busy, !listening, !managing else { return }
        cancel()
        text = "Открой " + Self.name(app)
        offer(.open(app))
    }

    private func offer(_ next: Proposal) {
        if case let .open(app) = next, !ScopedAccess.permits(app) {
            status = "Для «\(Self.name(app))» нужен отдельный доступ macOS."
            return
        }
        expires = Date().addingTimeInterval(30)
        proposal = next
        status = "Действие ещё не выполнено."
    }

    private func plan(_ spoken: String, startPID: Int32?, token: Int) async {
        guard generation == token else { return }
        switch ScopedCommand.parse(spoken, allowed: ScopedAccess.targets) {
        case .cancel:
            status = "Команда отменена."
        case .unavailable:
            status = "Попробуйте «Открой калькулятор» или «Нажми пять». Доступны только выбранные приложения."
        case let .open(app):
            offer(.open(app))
        case let .press(label):
            guard let pid = startPID, foregroundPID == pid, let app = ScopedAccess.target(pid: pid) else {
                status = "Сначала выведите на передний план разрешённое приложение."
                return
            }
            do {
                let buttons = try ScopedButton.read(pid: pid)
                let labels = buttons.map(\.label)
                let calc = app.bundleId == ScopedCommand.calculator
                var index = ScopedCommand.exactIndex(label, labels: labels, calculator: calc)
                // Never guess a number or operator, or try to resolve ambiguous labels.
                if index == nil, !calc, !labels.isEmpty,
                   !labels.contains(where: { ScopedCommand.canonical($0, calculator: false) == label }) {
                    status = "Сопоставляю команду с кнопками в «\(Self.name(app))»…"
                    index = try await picker.suggest(spoken, labels: labels)
                }
                guard generation == token else { return }
                guard foregroundPID == pid, ScopedAccess.permits(pid: pid), let index,
                      buttons.indices.contains(index), labels.filter({ $0 == labels[index] }).count == 1,
                      !needsConfirmation(task: spoken, label: labels[index]) else {
                    status = "Не нашёл однозначной безопасной кнопки. Ничего не нажато."
                    return
                }
                offer(.button(Self.name(app), buttons[index]))
            } catch {
                if generation == token { status = (error as? SkyfallError)?.description ?? error.localizedDescription }
            }
        }
    }

    /// The scoped UI has no automatic or spoken approval path.
    func confirm() {
        guard !previewOnly, let next = proposal, !busy, !listening, !managing else { return }
        proposal = nil
        guard expires > Date() else { status = "Повторите команду. Предложение устарело."; return }
        switch next {
        case let .open(app):
            guard ScopedAccess.permits(app), let path = app.url,
                  Bundle(path: path)?.bundleIdentifier == app.bundleId else {
                status = "Доступ изменился. Открытие отменено."
                return
            }
            let token = generation
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path),
                                               configuration: NSWorkspace.OpenConfiguration()) { [weak self] opened, error in
                let ok = error == nil && opened?.bundleIdentifier == app.bundleId
                Task { @MainActor in
                    guard let self, token == self.generation else { return }
                    self.status = ok ? "Открыто. Попробуйте «Нажми пять»." : "Не удалось открыть приложение."
                }
            }
        case let .button(_, button):
            guard foregroundPID == button.pid, ScopedAccess.permits(pid: button.pid) else {
                status = "Активное приложение сменилось. Нажатие отменено."
                return
            }
            do {
                try button.press()
                status = "Нажата кнопка «\(button.label)»."
            } catch { status = (error as? SkyfallError)?.description ?? error.localizedDescription }
        }
    }

    func select(_ selection: [AppRef]) {
        cancel()
        ScopedAccess.select(selection)
        targets = ScopedAccess.targets
        status = "Приложения обновлены."
    }

    func add() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.applicationBundle]
        picker.canChooseDirectories = false
        picker.allowsMultipleSelection = false
        picker.directoryURL = URL(fileURLWithPath: "/Applications")
        picker.prompt = "Выбрать"
        guard picker.runModal() == .OK, let url = picker.url?.resolvingSymlinksInPath(),
              let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { return }
        let item = AppRef(bundleId: id, name: url.deletingPathExtension().lastPathComponent, url: url.path)
        select(targets + [item])
    }
}
