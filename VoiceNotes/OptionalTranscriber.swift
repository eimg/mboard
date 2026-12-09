import Foundation

/// Serializes slow passes independently of live recognition. Model ownership is
/// limited to one pass so its decoder and audio encoder are released when idle.
actor OptionalTranscriber {
    static let shared = OptionalTranscriber()

    func validate(_ files: ModelFiles) throws {
        try Task.checkCancellation()
        try files.validate()
    }

    static func transcribe(_ utterance: Utterance, _ files: ModelFiles) async throws -> String {
        try await shared.text(in: utterance, files: files)
    }

    func text(in utterance: Utterance, files: ModelFiles) throws -> String {
        try Task.checkCancellation()
        let samples = try utterance.modelInput()
        if files.model == .nara {
            let recognizer = try NaraRecognizer(directory: files.directory.path)
            let text = try recognizer.transcribe(samples, cancelled: { Task.isCancelled })
            guard !text.isEmpty else { throw SpeechProblem("Nara SAR ဖြင့် အသံကို စာပြောင်း၍ မရပါ။") }
            return text
        }
        let model = try files.openRaj()
        let raw = try model.transcribe(samples, cancelled: { Task.isCancelled })
        try Task.checkCancellation()
        let body = raw.range(of: "<asr_text>").map { String(raw[$0.upperBound...]) } ?? raw
        let result = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.isEmpty else { throw SpeechProblem("\(files.model.name) ဖြင့် အသံကို စာပြောင်း၍ မရပါ။") }
        return result
    }
}
