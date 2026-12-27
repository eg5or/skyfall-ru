import Foundation
import SkyfallCore
import SkyfallSession
import SkyfallVoice
import Testing

/// No microphone, UI, app launch, or simulated input. The first run uses only
/// the Calculator allowlist and the same recognizer as a single button hold.
struct CalculatorVoiceTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SKYFALL_CALCULATOR_REPLAY"] == "1"))
    func localRussianCommands() throws {
        let root = SkyfallCore.repoRoot()
        let models = ProcessInfo.processInfo.environment["SKYFALL_RU_MODELS"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) } ?? root.appendingPathComponent("models")
        let engine = try VoiceEngine(modelsRoot: models, model: .gigaAM)
        let calc = AppRef(bundleId: "com.apple.calculator", name: "Calculator", url: "/System/Applications/Calculator.app")
        let expected = ["open", "5", "+", "2", "=", "cancel", "blocked", "cancel"]
        for (i, wanted) in expected.enumerated() {
            let path = root.appendingPathComponent(String(format: "build/calculator-wavs/%02d.wav", i + 1))
            let text = try engine.recognizer.transcribe(WavFile.readMono16k(path).samples)
            let result: String
            switch ScopedCommand.parse(text, allowed: [calc]) {
            case let .press(label): result = ScopedCommand.canonical(label, calculator: true)
            case let .open(app): result = app == calc ? "open" : "other"
            case .cancel: result = "cancel"
            case .unavailable: result = "blocked"
            }
            print("Calculator \(i + 1): \(text) → \(result)")
            #expect(result == wanted)
        }
    }
}
