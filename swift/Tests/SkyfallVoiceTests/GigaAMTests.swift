import Foundation
import XCTest
@testable import SkyfallVoice

final class GigaAMTests: XCTestCase {
    func testCTCNeedsBothFiles() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let paths = SherpaModelPaths(directory: directory)
        let model = directory.appendingPathComponent("model.int8.onnx")
        let tokens = directory.appendingPathComponent("tokens.txt")
        XCTAssertThrowsError(try paths.gigaAMFiles())
        try Data([1]).write(to: model)
        XCTAssertThrowsError(try paths.gigaAMFiles())
        try Data().write(to: tokens)
        XCTAssertThrowsError(try paths.gigaAMFiles())
        try Data("а 0\n".utf8).write(to: tokens)
        let files = try paths.gigaAMFiles()
        XCTAssertEqual(files.model, model)
        XCTAssertEqual(files.tokens, tokens)
    }

    /// Opt in with an absolute path to a synthetic WAV. No microphone or UI control.
    func testRussianCommandFromWav() throws {
        let env = ProcessInfo.processInfo.environment
        guard let wav = env["SKYFALL_GIGAAM_WAV"] else {
            throw XCTSkip("Set SKYFALL_GIGAAM_WAV and optionally SKYFALL_GIGAAM_TEXT")
        }
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let models = root.appendingPathComponent("models")
        let directory = env["SKYFALL_GIGAAM_DIR"].map { URL(fileURLWithPath: $0) }
            ?? models.appendingPathComponent("gigaam")
        let libraryURL = sherpaLibraryPath(modelsRoot: models)
            ?? root.appendingPathComponent("build/runtime/lib/libsherpa-onnx-c-api.dylib")
        let recognizer = try SherpaRecognizer(
            library: SherpaLibrary(path: libraryURL.path), model: .gigaAM,
            paths: SherpaModelPaths(directory: directory), threads: 2
        )
        let samples = try WavFile.readMono16k(URL(fileURLWithPath: wav)).samples
        let expected = normalizeText(env["SKYFALL_GIGAAM_TEXT"] ?? "открой калькулятор")
        XCTAssertFalse(expected.isEmpty)
        XCTAssertEqual(try recognizer.transcribe([]), "")
        for _ in 0..<2 {
            let actual = normalizeText(try recognizer.transcribe(samples))
            XCTAssertTrue(actual == expected, "GigaAM transcript did not match the reference")
        }
    }
}
