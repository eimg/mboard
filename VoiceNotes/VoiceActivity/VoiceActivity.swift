import ActivityKit
import SwiftUI
import WidgetKit

@main
struct VoiceActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: VoiceAttributes.self) { context in
            Label(context.state.title, systemImage: context.state.symbol)
                .padding().accessibilityElement(children: .combine)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.center) {
                    Label(context.state.title, systemImage: context.state.symbol)
                }
            } compactLeading: {
                Image(systemName: context.state.switchToMBoard == true ? "keyboard" : "mic.fill")
                    .imageScale(.small)
                    .accessibilityLabel(context.state.title)
            } compactTrailing: {
                if context.state.switchToMBoard == true {
                    Text("MBoard")
                } else if context.state.listening {
                    Image(systemName: "waveform")
                        .imageScale(.small)
                        .accessibilityHidden(true)
                }
            } minimal: {
                Image(systemName: context.state.listening ? "mic.fill" : context.state.symbol)
                    .accessibilityLabel(context.state.title)
            }
        }
    }
}
