import Foundation

/// UIKit can recreate the keyboard controller on dismissal. Keep recognition and its
/// single-use result alive in the extension process, independently of a particular view.
@MainActor
final class DirectDictationSession {
    static let shared = DirectDictationSession(voice: LocalDictation())
    let voice: LocalDictation
    var result = DirectDictationResult()
    var onChange: (() -> Void)?
    var onMeterChange: (() -> Void)?
    var onPreviewChange: (() -> Void)?
    var onFailure: ((String, String?) -> Void)?
    var onResult: ((UUID) -> Void)?
    private var expiry: Task<Void, Never>?

    init(voice: LocalDictation) {
        self.voice = voice
        voice.onChange = { [weak self] in self?.onChange?() }
        voice.onMeterChange = { [weak self] in self?.onMeterChange?() }
        voice.onPreviewChange = { [weak self] in self?.onPreviewChange?() }
        voice.onFailure = { [weak self] message, detail in
            guard let self else { return }
            self.result.cancel()
            self.onFailure?(message, detail)
        }
        voice.onText = { [weak self] phrase, text in
            guard let self else { return }
            self.result.complete(text, phrase: phrase)
            self.expiry?.cancel()
            self.expiry = Task { [weak self] in
                do { try await Task.sleep(nanoseconds: 120_000_000_000) } catch { return }
                self?.result.discardExpired()
                self?.onChange?()
            }
            self.onResult?(phrase)
        }
    }
}
