import ActivityKit
import AppIntents
import AVFoundation

@available(iOS 18, *)
struct DictateWithMBoard: AudioRecordingIntent, LiveActivityIntent {
    static var title: LocalizedStringResource = "Dictate with MBoard"
    static var description = IntentDescription("Start or stop continuous Burmese dictation for the active MBoard keyboard.")
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @MainActor func perform() async throws -> some IntentResult {
        let invoked = Date()
        let keyboard = KeyboardDictation.shared
        guard RecordingSession.shared.phase == .ready, !keyboard.starting else {
            throw SpeechProblem("Finish the current recording first.")
        }
        if try await !keyboard.startFromShortcut(invoked: invoked) {
            let hint = ActivityContent(state: VoiceAttributes.ContentState(listening: false, switchToMBoard: true),
                                       staleDate: Date().addingTimeInterval(2))
            guard let activity = try? Activity.request(attributes: VoiceAttributes(), content: hint, style: .transient) else {
                throw SpeechProblem("Switch to MBoard first")
            }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        return .result()
    }
}

@available(iOS 18, *)
struct SpeechShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: DictateWithMBoard(), phrases: ["Dictate using \(.applicationName)"],
                    shortTitle: "Dictate with MBoard", systemImageName: "mic.fill")
    }
}
