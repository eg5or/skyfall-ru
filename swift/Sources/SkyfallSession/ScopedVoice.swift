import AVFoundation
import Foundation
import SkyfallCore
import SkyfallVoice
import Synchronization

/// One local utterance per hold. The caller handles the permission prompt and
/// releases the hold on key-up, timeout, or loss of the input UI.
@MainActor
public final class ScopedVoice {
    private let decoder = ScopedVoiceDecoder()
    private var recording: (mic: MicSource, audio: ScopedVoiceBuffer)?
    private var pending: Task<String, Error>?

    public init() {}

    isolated deinit { cancel() }

    public func start() throws {
        guard recording == nil else { return }
        cancel()
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            throw ScopedVoiceError.permission
        }
        let mic = MicSource()
        let audio = ScopedVoiceBuffer()
        mic.onChunk = { @Sendable samples, _ in audio.append(samples) }
        do {
            try mic.start()
            recording = (mic, audio)
        } catch {
            mic.stop()
            throw ScopedVoiceError.microphone
        }
    }

    public func finish() async throws -> String {
        guard let current = recording else { throw CancellationError() }
        recording = nil
        current.mic.stop()
        try Task.checkCancellation()
        let samples = try current.audio.take()
        let job = Task { [decoder] in try await decoder.decode(samples) }
        pending = job
        // A new hold can supersede this one while native inference is running.
        // Never clear a newer task or return a cancelled transcript.
        defer { if pending == job { pending = nil } }
        let result = await withTaskCancellationHandler {
            await job.result
        } onCancel: {
            job.cancel()
        }
        guard !job.isCancelled else { throw CancellationError() }
        return try result.get()
    }

    public func cancel() {
        pending?.cancel()
        pending = nil
        recording?.mic.stop()
        recording = nil
    }
}

/// MicSource delivers 16 kHz mono samples on the audio thread. An overlong
/// utterance is discarded in full, since the missing end could be a correction.
final class ScopedVoiceBuffer: Sendable {
    static let limit = 12 * 16_000
    private let audio = Mutex<[Float]?>([])

    init() {
        audio.withLock { $0?.reserveCapacity(Self.limit) }
    }

    func append(_ chunk: [Float]) {
        audio.withLock { samples in
            guard let count = samples?.count else { return }
            guard chunk.count <= Self.limit - count else {
                samples = nil
                return
            }
            samples?.append(contentsOf: chunk)
        }
    }

    func take() throws -> [Float] {
        let result = audio.withLock { samples in
            defer { samples = nil }
            return samples
        }
        guard let result else { throw ScopedVoiceError.tooLong }
        guard !result.isEmpty else { throw ScopedVoiceError.noSpeech }
        return result
    }
}

/// Keep one recognizer off the main actor. No streaming, screen hints, or
/// partial recognition. SherpaRecognizer adds the silence at both edges.
private actor ScopedVoiceDecoder {
    private var engine: VoiceEngine?

    func decode(_ samples: [Float]) throws -> String {
        try Task.checkCancellation()
        let text: String
        do {
            let loaded = try engine ?? VoiceEngine(modelsRoot: SkyfallCore.modelRoot(), model: .gigaAM)
            engine = loaded
            try Task.checkCancellation()
            text = try loaded.recognizer.transcribe(samples).trimmingCharacters(in: .whitespacesAndNewlines)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw ScopedVoiceError.recognition
        }
        guard !text.isEmpty else { throw ScopedVoiceError.noSpeech }
        return text
    }
}

private enum ScopedVoiceError: LocalizedError {
    case permission, microphone, tooLong, noSpeech, recognition

    var errorDescription: String? {
        switch self {
        case .permission: "Разрешите Skyfall RU доступ к микрофону в настройках конфиденциальности macOS."
        case .microphone: "Не удалось включить микрофон. Проверьте устройство ввода звука."
        case .tooLong: "Команда длиннее 12 секунд. Скажите её короче."
        case .noSpeech: "Не удалось разобрать речь. Повторите команду."
        case .recognition: "Не удалось распознать речь. Проверьте установку GigaAM, Silero VAD и sherpa-onnx."
        }
    }
}
