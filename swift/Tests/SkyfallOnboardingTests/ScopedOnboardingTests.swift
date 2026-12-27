import Foundation
import XCTest
@testable import SkyfallOnboarding

@MainActor
final class ScopedOnboardingTests: XCTestCase {
    func testScopedPermissionReadsOnlySelectedAppsAndAllowsTyping() async {
        let permissions = Permissions()
        permissions.scoped = true
        permissions.isAccessibilityTrusted = { XCTFail("Unexpected global AX check"); return false }
        permissions.promptForAccessibility = { XCTFail("Unexpected global AX request") }
        permissions.hasScreenRecording = { XCTFail("Unexpected screen capture check"); return false }
        permissions.hasMicrophone = { false }
        permissions.isAccessibilityDialogVisible = { false }
        permissions.dialogPollInterval = .milliseconds(1)
        var panes: [String] = []
        permissions.openPane = { panes.append($0) }
        var requested = 0
        permissions.isSelectedAppTrusted = { false }
        permissions.promptForSelectedApps = { requested += 1 }
        XCTAssertEqual(permissions.snapshot().missingRequired, 1)
        await permissions.requestAccessibility()
        permissions.openScreenRecordingSettings()
        XCTAssertEqual(requested, 1)
        XCTAssertEqual(panes.count, 1)
        XCTAssertTrue(panes.first?.hasSuffix("?Privacy_Accessibility") == true)

        permissions.isSelectedAppTrusted = { true }
        let snapshot = permissions.snapshot()
        XCTAssertTrue(snapshot.isSatisfied)
        XCTAssertFalse(snapshot.screenRecording)
        XCTAssertFalse(snapshot.microphone)
        XCTAssertFalse(PermissionSnapshot(accessibility: true, screenRecording: false, microphone: true).isSatisfied)
    }

    func testCalculatorPreviewRequiresSelectionAndGrant() throws {
        let suite = "skyfall.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = OnboardingState(defaults: defaults)
        let controller = try OnboardingController(state: state, lock: ModelsLock(artifacts: []))
        controller.permissions.scoped = true
        controller.permissions.permitsCalculator = { false }
        var requests: [String] = []
        controller.practiceSubmit = { requests.append($0) }
        controller.beginPractice()
        controller.noteResponseDone()
        XCTAssertFalse(controller.canPractice)
        XCTAssertTrue(requests.isEmpty)
        XCTAssertFalse(controller.calculatorPreviewShown)
        let view = OnboardingRootView(
            state: state, controller: controller, startingStep: .tryIt,
            initialPermissions: PermissionSnapshot(accessibility: true, screenRecording: false, microphone: false, scoped: true)
        )
        XCTAssertTrue(view.string("tryIt.detail").contains("Далее"))
        XCTAssertTrue(view.string("welcome.control.detail").contains("Приложения"))
        XCTAssertTrue(view.string("permissions.title").contains("Выбор приложений"))
        controller.permissions.permitsCalculator = { true }
        controller.beginPractice()
        XCTAssertEqual(requests, ["Открой калькулятор"])
        XCTAssertFalse(controller.calculatorPreviewShown)
        controller.noteResponseDone()
        XCTAssertTrue(controller.calculatorPreviewShown)
        XCTAssertEqual(view.string("tryIt.success"), "Предложено открыть Калькулятор. Ничего не запущено.")
    }
}
