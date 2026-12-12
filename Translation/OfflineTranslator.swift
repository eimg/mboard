import Foundation
import os
import Darwin

/// Keep one native translator alive only for the current pass, including
/// when a cancelled request is still unwinding on a different keyboard controller.
actor OfflineTranslator {
    static let shared = OfflineTranslator()
    enum Failure: Error { case missingModel, memory }
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.eimg.mboard", category: "Translation")
    private static let reserve = 8 * 1024 * 1024
    private let headroom: @Sendable () -> Int?

    init(headroom: @escaping @Sendable () -> Int? = {
        #if targetEnvironment(simulator)
        return nil
        #else
        return Int(os_proc_available_memory())
        #endif
    }) {
        self.headroom = headroom
    }

    // The tokenizer and projection tile need about 13 MiB to load. The rest
    // depends on the actual token count and is checked as the model advances.
    private nonisolated func canFit(_ bytes: Int, stage: StaticString) -> Bool {
        guard let available = headroom(), available < Self.reserve + bytes else { return true }
        malloc_zone_pressure_relief(nil, 0)
        guard let remaining = headroom(), remaining < Self.reserve + bytes else { return true }
        Self.logger.notice("Insufficient translation memory during \(stage, privacy: .public), available=\(remaining, privacy: .public) required=\(Self.reserve + bytes, privacy: .public)")
        return false
    }

    enum Target { case english, burmese }

    func translate(_ source: String, directory: URL, target: Target = .english, progress: Progress? = nil) throws -> String {
        try Task.checkCancellation()
        guard !TranslationDraft.oversized(source) else { throw TranslationDraft.Failure.tooLong }
        guard TranslationModel.complete(directory) else { throw Failure.missingModel }
        guard canFit(14 * 1024 * 1024, stage: "load") else { throw Failure.memory }
        // Drain native objects first, then return freed pages before SwiftUI
        // starts Apple Translation or the next pass checks its headroom.
        defer { malloc_zone_pressure_relief(nil, 0) }
        return try autoreleasepool {
            let translator = try EnglishTranslator(directory: directory.path)
            translator.translatesToBurmese = target == .burmese
            let parts = try TranslationDraft.parts(source, fits: translator.fitsInput)
            progress?.completedUnitCount = 0
            progress?.totalUnitCount = Int64(parts.count)
            var result = ""
            for part in parts {
                try Task.checkCancellation()
                let output = try autoreleasepool {
                    var lowMemory = false
                    do {
                        return try translator.translate(part.text) { scratch in
                            if Task.isCancelled { return true }
                            lowMemory = !self.canFit(Int(scratch), stage: "inference")
                            return lowMemory
                        }
                    } catch {
                        if lowMemory { throw Failure.memory }
                        throw error
                    }
                }
                try Task.checkCancellation()
                result += try part.rendered(output)
                progress?.completedUnitCount += 1
            }
            return result
        }
    }
}
