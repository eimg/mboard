import SwiftUI

struct KeyboardSetupCard: View {
    let tryKeyboard: () -> Void

    @AppStorage("keyboardSetupVisitedSettings") private var visitedSettings = false
    @AppStorage("keyboardSetupAnsweredAccess") private var answeredAccess = false
    @State private var activation: KeyboardActivation?
    @State private var keyboardVisible = false
    @State private var managing = false
    @State private var help = false
    @State private var check = 0

    // Leave room for stacked Burmese marks as the system text size grows.
    @ScaledMetric(relativeTo: .subheadline) private var guideSpacing: CGFloat = 9
    @ScaledMetric(relativeTo: .caption) private var stepSize: CGFloat = 22

    private var completed: Bool { activation != nil }
    private var choosing: Bool { visitedSettings || completed }
    private var showingStatus: Bool { completed && !managing }
    private var showAccessPrompt: Bool { activation == .standard && !answeredAccess && !keyboardVisible }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if showingStatus {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle")
                        .font(.body)
                        .foregroundStyle(.green)
                        .accessibilityHidden(true)
                    Text("MBoard setup complete")
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button { managing = true } label: {
                        Text("Manage")
                            .foregroundStyle(Color.accentColor)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("manageKeyboardSetup")
                }
                .font(.subheadline)
                if showAccessPrompt { accessPrompt }
            } else {
                if managing { manageHeader }
                setupStep
                if choosing && !managing { troubleshooting }
                if help || managing {
                    if choosing { settingsLink }
                    #if DEBUG
                    if managing { resetButton }
                    #endif
                    instructions
                    #if DEBUG
                    if choosing && !managing { resetButton }
                    #endif
                }
            }
        }
        .labelStyle(.titleAndIcon)
        .padding(.horizontal, 18)
        .padding(.top, showingStatus ? 6 : 18)
        .padding(.bottom, showingStatus || choosing ? 6 : 18)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            check += 1
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
            keyboardVisible = true
            check += 1
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { _ in
            keyboardVisible = false
            check += 1
        }
        .onReceive(NotificationCenter.default.publisher(for: UITextInputMode.currentInputModeDidChangeNotification)) { _ in
            check += 1
        }
        .task(id: check) {
            guard !completed || !answeredAccess else { return }
            // A keyboard switch can reach the app before the extension's first
            // viewDidAppear finishes. Retry briefly without polling while idle.
            for delay in [0, 350, 1200] {
                if delay > 0 {
                    do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                }
                let latest = await Task.detached { KeyboardActivation.recorded() }.value
                guard !Task.isCancelled else { return }
                if let latest {
                    if !completed { help = false }
                    activation = latest
                    if latest == .fullAccess || !keyboardVisible { return }
                }
            }
        }
    }

    private var setupStep: some View {
        VStack(spacing: 14) {
            Button {
                if choosing {
                    managing = false
                    help = false
                    tryKeyboard()
                } else {
                    openSettings()
                }
            } label: {
                Label(choosing ? "Try MBoard" : "Enable MBoard",
                      systemImage: choosing ? "keyboard" : "arrow.up.right")
                    .frame(maxWidth: .infinity, minHeight: 30)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier(choosing ? "tryMBoard" : "openSettings")
            .accessibilityHint(managing ? "" : (choosing ? "Step 2 of 2" : "Step 1 of 2"))

            Text(choosing ? "စာရိုက်စမ်းရန်၊ 🌐 ကို ဖိထားပြီး\nMBoard ကို ရွေးပါ။"
                          : "Keyboards ထဲမှာ MBoard နဲ့\nAllow\u{a0}Full\u{a0}Access ကို ဖွင့်ပါ။")
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .lineSpacing(guideSpacing)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var troubleshooting: some View {
        VStack(spacing: 4) {
            Divider()
            Button { help.toggle() } label: {
                HStack {
                    Text("MBoard ကို မတွေ့ရင်")
                    Spacer()
                    Image(systemName: help ? "chevron.up" : "chevron.down")
                        .font(.caption).accessibilityHidden(true)
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(help ? "Expanded" : "Collapsed")
            .accessibilityIdentifier("keyboardSetupHelp")
        }
    }

    private var settingsLink: some View {
        Button(action: openSettings) {
            Label("Keyboard Settings", systemImage: "arrow.up.right")
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.borderless)
        .accessibilityIdentifier("openSettings")
    }

    private var manageHeader: some View {
        HStack {
            Text("Keyboard ရွေးရန်")
                .font(.headline).lineSpacing(guideSpacing)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Button { managing = false } label: {
                Image(systemName: "xmark.circle.fill").font(.title2)
                    .symbolRenderingMode(.hierarchical).foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Close setup")
            .accessibilityIdentifier("closeKeyboardSetup")
        }
    }

    #if DEBUG
    private var resetButton: some View {
        ResetSetupButton {
            visitedSettings = false
            answeredAccess = false
            activation = nil
            managing = false
            help = false
            check += 1
        }
    }
    #endif

    private var addKeyboardSteps: some View {
        VStack(alignment: .leading, spacing: guideSpacing) {
            step(1, "Settings → General → Keyboard")
            step(2, "Keyboards → Add\u{a0}New\u{a0}Keyboard")
            step(3, "MBoard ကို ရွေးပါ။")
            Text("MBoard စာမျက်နှာ ပွင့်လာရင်\nKeyboards မှာ MBoard ကို ဖွင့်ပါ။")
                .foregroundStyle(.secondary)
                .padding(.top, 4)
                .accessibilityIdentifier("keyboardSetupInstructions")
        }
        .font(.subheadline)
        .lineSpacing(guideSpacing)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(verbatim: String(number))
                .font(.caption.bold())
                .foregroundStyle(Color.accentColor)
                .frame(width: stepSize, height: stepSize)
                .background(Color.accentColor.opacity(0.1), in: Circle())
            Text(text)
        }
        .accessibilityElement(children: .combine)
    }

    private func helpSection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: guideSpacing) {
            Divider().padding(.bottom, 4)
            Text(title).fontWeight(.semibold).accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private var accessGuide: some View {
        helpSection("Allow Full Access") {
            Text("အသံဖြင့် စာရေးဖို့၊ Quick Paste သုံးဖို့နဲ့ ကူးထားတဲ့စာကို ဘာသာပြန်ဖို့ ဖွင့်ပေးပါ။")
            Text("Keyboards → MBoard → Allow\u{a0}Full\u{a0}Access")
                .fontWeight(.medium)
                .padding(.vertical, guideSpacing)
            Text("ပုံမှန်စာရိုက်ဖို့ ဖွင့်စရာ မလိုပါ။")
                .foregroundStyle(.secondary)
        }
        .font(.subheadline)
        .lineSpacing(guideSpacing)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var accessPrompt: some View {
        VStack(alignment: .leading, spacing: 12) {
            accessGuide
            Button {
                showSettings(forAccess: true)
            } label: {
                Label("Open Settings", systemImage: "arrow.up.right")
                    .frame(maxWidth: .infinity, minHeight: 30)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("setupFullAccess")
            Button {
                answeredAccess = true
            } label: {
                Text("Not Now")
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("skipFullAccess")
        }
    }

    private var instructions: some View {
        VStack(alignment: .leading, spacing: 18) {
            helpSection("Keyboard ထည့်ရန်") { addKeyboardSteps }
            accessGuide
            helpSection("ဘာသာစကားပြောင်းရန်") {
                Text("Space ရဲ့ ဘယ်ဘက်က 🌐 ကို နှိပ်ပါ။")
            }
        }
        .font(.subheadline)
        .lineSpacing(guideSpacing)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func openSettings() { showSettings(forAccess: false) }

    private func showSettings(forAccess: Bool) {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url) { opened in
            if opened {
                visitedSettings = true
                if forAccess { answeredAccess = true }
                help = false
            } else {
                managing = completed
                help = !completed
            }
        }
    }
}

#if DEBUG
private struct ResetSetupButton: View {
    let didReset: () -> Void
    @State private var confirming = false
    @State private var resetting = false
    @State private var failed = false

    var body: some View {
        VStack(spacing: 8) {
            if confirming {
                Text("Restart setup and the Full Access reminder? Saved content, preferences and iOS keyboard settings stay unchanged.")
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                if failed {
                    Text("Couldn’t reset setup. Please try again.").foregroundStyle(.red)
                }
                HStack {
                    Button("Cancel") {
                        confirming = false
                        failed = false
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    Button("Reset", action: reset)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .accessibilityIdentifier("confirmKeyboardReset")
                }
                .disabled(resetting)
            } else {
                Button {
                    confirming = true
                } label: {
                    Label("Reset Keyboard Setup", systemImage: "arrow.counterclockwise")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .accessibilityIdentifier("resetKeyboardSetup")
            }
        }
        .buttonStyle(.borderless)
    }

    private func reset() {
        resetting = true
        Task {
            let cleared = await Task.detached { KeyboardActivation.reset() }.value
            resetting = false
            if cleared { didReset() } else { failed = true }
        }
    }
}
#endif
