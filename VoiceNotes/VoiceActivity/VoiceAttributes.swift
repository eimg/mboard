import ActivityKit

@available(iOS 16.2, *)
struct VoiceAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var listening: Bool
        var switchToMBoard: Bool? = nil
        var startingMicrophone: Bool? = nil

        var title: String {
            if switchToMBoard == true { return "Switch to MBoard first" }
            if startingMicrophone == true { return "Starting microphone…" }
            return listening ? "Speak now" : "MBoard microphone session active"
        }

        var symbol: String {
            if switchToMBoard == true { return "keyboard" }
            if startingMicrophone == true { return "ellipsis" }
            return listening ? "waveform" : "mic.fill"
        }
    }
}
