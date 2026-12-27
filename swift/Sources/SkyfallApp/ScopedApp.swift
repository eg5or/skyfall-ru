import AppKit
import Carbon.HIToolbox
import Combine
import SkyfallCore
import SkyfallL10n
import SkyfallOnboarding
import SkyfallSession
import SkyfallVoice
import SwiftUI
import UniformTypeIdentifiers

/// The panel can accept typed requests without taking foreground ownership
/// away from the scoped target. It never uses a system-wide event tap.
private final class VoicePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class ScopedApp: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let owner = SingleCopy()
    private let session = ScopedSession()
    private var setup: OnboardingController?
    private var subscriptions = Set<AnyCancellable>()
    private var panel: NSPanel?
    private var hotKey: GlobalHotKey?
    private var item: NSStatusItem?

    static func run() -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = ScopedApp()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
        exit(0)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            guard await owner.claim(within: .seconds(3)) else { NSApp.terminate(nil); return }
            do {
                let controller = try OnboardingController(l10n: .resolved())
                setup = controller
                controller.practiceSubmit = { [weak controller] text in
                    guard case let .open(app) = ScopedCommand.parse(text, allowed: ScopedAccess.targets),
                          app.bundleId == ScopedCommand.calculator, ScopedAccess.permits(app)
                    else { return }
                    // Deliberately no launch or live window read during practice.
                    controller?.noteResponseDone()
                }
                controller.openSettings = { [weak self] in self?.show() }
                controller.state.$completed.dropFirst().receive(on: DispatchQueue.main)
                    .sink { [weak self] _ in
                        guard let self, self.setup?.state.isComplete == true else { return }
                        self.show()
                    }.store(in: &subscriptions)
                let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
                status.button?.image = NSImage(systemSymbolName: "waveform.circle", accessibilityDescription: "Skyfall RU")
                status.button?.toolTip = "Skyfall RU"
                status.button?.target = self
                status.button?.action = #selector(show)
                item = status
                show()
            } catch {
                NSAlert(error: error).runModal()
                NSApp.terminate(nil)
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return true
    }

    @objc private func show() {
        guard let setup else { return }
        if !setup.state.isComplete {
            if setup.isWindowVisible { NSApp.activate() }
            else { setup.show(startingAt: setup.launchStep()) }
            return
        }
        if panel == nil {
            let frame = NSRect(x: 0, y: 0, width: 440, height: 330)
            let window = VoicePanel(contentRect: frame,
                styleMask: [.titled, .closable, .nonactivatingPanel, .fullSizeContentView],
                backing: .buffered, defer: false)
            window.title = "Skyfall RU"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isFloatingPanel = true
            window.isReleasedWhenClosed = false
            window.level = .floating
            window.hidesOnDeactivate = false
            window.sharingType = .none
            window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            window.contentView = NSHostingView(rootView: ScopedView(session: session))
            window.delegate = self
            if let screen = NSScreen.main?.visibleFrame {
                window.setFrameTopLeftPoint(NSPoint(x: screen.maxX - frame.width - 24, y: screen.maxY - 24))
            }
            panel = window
            session.reveal = { [weak self] in self?.panel?.orderFrontRegardless() }
            hotKey = GlobalHotKey(keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey),
                pressed: { [weak self] in self?.session.start(byKey: true) },
                released: { [weak self] in self?.session.finish(byKey: true) })
            session.shortcutAvailable = hotKey != nil
            if hotKey == nil { session.status = "⌥ Пробел занято. Используйте кнопку микрофона." }
        }
        panel?.orderFrontRegardless()
    }

    func windowWillClose(_ notification: Notification) { session.cancel() }
    func applicationWillTerminate(_ notification: Notification) { session.cancel() }
}

private struct ScopedView: View {
    @ObservedObject var session: ScopedSession

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Skyfall RU").font(.headline)
                    Text("GigaAM v4  ·  На этом Mac").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Приложения", systemImage: "lock.shield") {
                    session.cancel()
                    session.managing = true
                }
                .popover(isPresented: $session.managing) { selection }
            }
            HStack(spacing: 10) {
                TextField("Открой калькулятор", text: Binding(get: { session.text }, set: {
                    if session.proposal != nil { session.cancel() }
                    session.text = $0
                }))
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.large)
                    .onSubmit { session.typed() }
                    .disabled(session.listening || session.busy)
                Button { session.typed() } label: { Image(systemName: "arrow.up") }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .accessibilityLabel("Предложить действие")
                    .disabled(session.text.isEmpty || session.busy || session.listening)
            }
            HStack {
                Button {
                    if session.listening { session.finish(byKey: false) } else { session.start(byKey: false) }
                } label: {
                    Label(session.listening ? "Готово" : "Микрофон", systemImage: session.listening ? "stop.fill" : "mic.fill")
                        .foregroundStyle(session.listening ? Color.red : Color.primary)
                }.disabled(session.busy)
                if session.shortcutAvailable { Text("⌥ Пробел").font(.callout).foregroundStyle(.secondary) }
                Spacer()
                if session.busy { ProgressView().controlSize(.small) }
                Button("Стоп") { session.cancel() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(!session.listening && !session.busy && session.proposal == nil)
            }
            Divider()
            if let proposal = session.proposal {
                Text(proposal.title).font(.system(size: 15, weight: .semibold)).lineLimit(2)
                if session.previewOnly {
                    Text("Только показ. Действие не выполняется.").font(.callout).foregroundStyle(.secondary)
                } else {
                    Button("Подтвердить действие") { session.confirm() }
                        .buttonStyle(.borderedProminent)
                }
            } else {
                Text(session.status).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .lineLimit(3)
            }
            Spacer(minLength: 0)
            HStack {
                Toggle("Только показать", isOn: $session.previewOnly)
                    .toggleStyle(.switch).controlSize(.small)
                    .help("Если выключено, каждое действие всё равно требует нажатия кнопки подтверждения.")
                Spacer()
                Button("Выйти") { NSApp.terminate(nil) }.buttonStyle(.link)
            }
        }
        .padding(.horizontal, 22).padding(.top, 34).padding(.bottom, 18)
        .frame(width: 440, height: 330)
        .background(.regularMaterial)
    }

    private var selection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Выбранные приложения").font(.headline)
            Text("Работают только программы из этого списка с отдельным разрешением macOS. Запись экрана не используется.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(session.targets, id: \.bundleId) { target in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(ScopedSession.name(target))
                                Text(ScopedAccess.permits(target) ? "Есть доступ" : "Нужно разрешение")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Убрать") { session.select(session.targets.filter { $0.bundleId != target.bundleId }) }
                        }
                    }
                }
            }.frame(maxHeight: 150)
            HStack {
                Button("Добавить…") { session.add() }
                Button("Доступ в macOS") {
                    ScopedAccess.requestSelected()
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
            Text("Удаление из списка ограничивает Skyfall. Системное разрешение отзывается отдельно в настройках macOS.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(18).frame(width: 334)
    }
}
