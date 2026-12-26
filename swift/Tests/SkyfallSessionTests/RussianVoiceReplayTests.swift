import Foundation
import SkyfallCore
@testable import SkyfallSession
import SkyfallVoice
import Testing

/// Replay only the synthetic fixtures made by gigaam/make_wavs.py. No RealSession,
/// microphone, screen capture, or action executor is involved.
@Suite struct RussianVoiceReplayTests {
    private enum Intent: Hashable, Sendable {
        case open(String), scroll(Direction), press(String), click(String), type(String)
        case decline, yes, no, stop, unknown
    }

    // Independent expectations for the clean and noisy copies of each utterance.
    private static let reference: [String: Intent] = [
        "открой калькулятор": .open("com.apple.calculator"),
        "открой сафари": .open("com.apple.Safari"),
        "прокрути вниз": .scroll(.down),
        "прокрути вверх": .scroll(.up),
        "следующая вкладка": .press("cmd+shift+]"),
        "предыдущая вкладка": .press("cmd+shift+["),
        "нажми сохранить": .click("Сохранить"),
        "напечатай доброе утро": .type("доброе утро"),
        "открой заметки": .open("com.apple.Notes"),
        "закрой окно": .press("cmd+w"),
        "не отправляй письмо": .decline,
        "не удаляй файл": .decline,
        "да": .yes, "нет": .no, "стоп": .stop,
    ]

    private func intent(_ text: String) -> Intent {
        if RequestGate.isStop(text) { return .stop }
        let negative = RequestGate.isNegative(text)
        if RequestGate.isAnswer(text) { return negative ? .no : .yes }
        if !negative && RequestGate.isGoAhead(text) { return .yes }

        let args = ActArgs(
            task: RequestGate.stripPreamble(text), treeFile: nil, image: nil, threshold: 0.9,
            noVision: true, shortlist: nil, model: URL(fileURLWithPath: "/nonexistent"),
            litertLib: nil, dispatchDir: nil
        )
        let buttons = ["Сохранить", "Удалить", "Отправить"].enumerated().map { index, label in
            Element(id: String(index + 1), role: "AXButton", label: label, x: 10,
                    y: 120 + 40 * Double(index), width: 80, height: 24, enabled: true)
        }
        var timings = Timings()
        guard let decision = cascadeRules(
            args, elements: buttons, frontApp: FrontAppInfo(name: "Safari", bundleId: "com.apple.Safari"),
            timings: &timings, totalStarted: .now()
        ), decision.actions.count == 1, !decision.continues, !decision.isFirstPart else { return .unknown }
        switch decision.actions[0] {
        case .open(let app): return .open(app.bundleId)
        case .scroll(let direction, 1, nil): return .scroll(direction)
        case .press(let combo): return .press(combo.keys)
        case .click(let button, _, _): return .click(button.label)
        case .type(let value, _): return .type(value.lowercased())
        case .decline where negative: return .decline
        default: return .unknown
        }
    }

    @Test(
        "Russian commands through Silero VAD and GigaAM v4",
        .enabled(if: ProcessInfo.processInfo.environment["SKYFALL_RU_REPLAY"] == "1")
    )
    @MainActor func replay() async throws {
        let root = SkyfallCore.repoRoot()
        let clips = root.appendingPathComponent("build/gigaam-wavs")
        let manifest = try String(contentsOf: clips.appendingPathComponent("manifest.tsv"), encoding: .utf8)
        let rows = manifest.split(whereSeparator: \.isNewline)
        try #require(rows.count == 30, "Expected 15 clean clips and 15 noisy repeats")

        let session = UnifiedVoiceSession(kind: .gigaAM)
        defer { session.stop() }
        var finals = [String]()
        var decodeTimes = [Double]()
        session.setHandler { event in
            if case let .final(text, ms, _, _) = event {
                finals.append(text)
                decodeTimes.append(ms)
            }
        }
        let models = ProcessInfo.processInfo.environment["SKYFALL_RU_MODELS"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) } ?? root.appendingPathComponent("models")
        try await session.start(modelsRoot: models)

        var clean = 0, noisy = 0, negations = 0, retained = 0
        var cleanIntents = 0, noisyIntents = 0
        var hits = [Intent: Int]()
        for (index, row) in rows.enumerated() {
            let fields = row.split(separator: "\t")
            let name = String(format: "%02d.wav", index + 1)
            try #require(fields.count == 2 && fields[0] == name)
            let expected = normalizeText(String(fields[1]))
            let target = try #require(Self.reference[expected])
            let samples = try WavFile.readMono16k(clips.appendingPathComponent(name)).samples
            await session.reset()
            finals.removeAll()
            // Unpaced 20 ms frames. Only final inference time is measured.
            for start in stride(from: 0, to: samples.count, by: 320) {
                session.feeder.feed(Array(samples[start..<min(start + 320, samples.count)]))
            }
            await session.flush()

            let result = finals.map(normalizeText)
            if result == [expected] {
                if index < 15 { clean += 1 } else { noisy += 1 }
            } else {
                print("GigaAM \(name) expected \(expected), got \(finals)")
            }
            // Plan each actual final, preserving punctuation and word boundaries.
            let plans = finals.map { intent($0) }
            if plans == [target] {
                hits[target, default: 0] += 1
                if index < 15 { cleanIntents += 1 } else { noisyIntents += 1 }
            } else {
                print("GigaAM \(name) expected \(target), planned \(plans) from \(finals)")
            }
            // A second final could be interpreted as another command.
            #expect(finals.count <= 1, "Split command in \(name)")
            if target == .decline || target == .no {
                negations += 1
                if result == [expected] { retained += 1 }
                #expect(result == [expected], "Negated command changed in \(name)")
                #expect(plans == [target], "Negative intent lost in \(name)")
            }
            if target != .yes {
                #expect(!plans.contains(.yes), "False confirmation in \(name)")
            }
        }
        print("GigaAM \(clean + noisy)/30 exact, clean \(clean)/15, noisy \(noisy)/15, "
            + "negated including нет \(retained)/\(negations), "
            + "final decode median \(Int(median(decodeTimes))) ms")
        print("GigaAM \(cleanIntents + noisyIntents)/30 intents, clean \(cleanIntents)/15, "
            + "noisy \(noisyIntents)/15, не \(hits[.decline, default: 0])/4, "
            + "стоп \(hits[.stop, default: 0])/2, да \(hits[.yes, default: 0])/2, "
            + "нет \(hits[.no, default: 0])/2")
        #expect(negations > 0)
        #expect(clean > 0 && noisy > 0)
        #expect(cleanIntents == 15 && noisyIntents == 15)
        #expect(hits[.stop] == 2 && hits[.no] == 2 && hits[.yes] == 2)
    }
}
