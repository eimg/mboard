import SwiftUI

enum KeyboardSetup {
    static let visited = "keyboardSetupVisitedSettings"
    static let practiced = "keyboardSetupPracticed"
    static let answered = "keyboardSetupAnsweredAccess"
    static let offerPro = "keyboardSetupOfferPro"

    // No report is a valid outcome on a device with Full Access off. Keep
    // practice and any response local until the keyboard can report again.
    static func lastAppearance() -> KeyboardActivation? {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["MBOARD_TEST_NO_KEYBOARD_REPORT"] == "1" { return nil }
        #endif
        guard let latest = KeyboardActivation.recorded() else { return nil }
        guard UserDefaults.standard.bool(forKey: answered) else { return latest }
        if latest == .standard {
            guard KeyboardActivation.standardDismissed.record() else { return .standardDismissed }
        }
        UserDefaults.standard.removeObject(forKey: answered)
        return latest == .standard ? .standardDismissed : latest
    }

    @MainActor static func openSettings(completion: @escaping (Bool) -> Void) {
        guard let url = URL(string: UIApplication.openSettingsURLString) else {
            completion(false)
            return
        }
        UIApplication.shared.open(url) { opened in
            if opened { UserDefaults.standard.set(true, forKey: visited) }
            completion(opened)
        }
    }
}

struct KeyboardSetupCard: View {
    let systemGlobe: String
    let choosing: Bool
    let action: () -> Void
    @ScaledMetric(relativeTo: .subheadline) private var guideSpacing: CGFloat = 9

    var body: some View {
        VStack(spacing: 14) {
            Button(action: action) {
                Label(choosing ? "Try MBoard" : "Enable MBoard",
                      systemImage: choosing ? "keyboard" : "arrow.up.right")
                    .frame(maxWidth: .infinity, minHeight: 30)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier(choosing ? "tryMBoard" : "openSettings")
            .accessibilityHint(choosing ? "Step 2 of 2" : "Step 1 of 2")

            Text(choosing ? "စာရိုက်စမ်းရန်၊ \(systemGlobe) ကို\nဖိထားပြီး MBoard ကို ရွေးပါ။"
                          : "Keyboards ထဲမှာ MBoard နဲ့\nAllow\u{a0}Full\u{a0}Access ကို ဖွင့်ပါ။")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(guideSpacing)
                .fixedSize(horizontal: false, vertical: true)
        }
        .labelStyle(.titleAndIcon)
        .padding(18)
    }
}

struct SetupProOffer: View {
    let respond: (Bool) -> Void

    var body: some View {
        VStack(spacing: 10) {
            Label("MBoard Pro", systemImage: "sparkles")
                .font(.headline)
                .foregroundStyle(Color.accentColor)
                .accessibilityAddTraits(.isHeader)
            Text("မြန်မာနဲ့ အင်္ဂလိပ် ရောပြောပြီး စာရိုက်တာ၊ ဘာသာပြန်တာနဲ့ AI အကူအညီနဲ့ စာရေးတာတွေကို အခမဲ့ သုံးနိုင်ပါတယ်။ အင်တာနက် လိုပါတယ်။")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .burmeseLineSpacing(relativeTo: .subheadline)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button { respond(true) } label: {
                Text("Try MBoard Pro").frame(maxWidth: .infinity, minHeight: 30)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("trySetupPro")
            Button { respond(false) } label: {
                Text("Not Now").frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("skipSetupPro")
        }
        .padding(.horizontal, 18)
        .padding(.top, 18)
        .padding(.bottom, 6)
    }
}

struct KeyboardSetupGuide: View {
    static let title = "ကီးဘုတ် ထည့်သွင်းနည်း"
    let systemGlobe: String
    let didReset: () -> Void
    @State private var settingsFailed = false

    var body: some View {
        List {
            Section {
                Button {
                    KeyboardSetup.openSettings { opened in settingsFailed = !opened }
                } label: {
                    HStack {
                        Label("Keyboard Settings", systemImage: "gearshape")
                        Spacer()
                        Image(systemName: "arrow.up.right")
                            .font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                }
                .accessibilityIdentifier("openSettings")
                if settingsFailed {
                    Text("Open Settings manually and follow the steps below.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section {
                KeyboardInstructions(systemGlobe: systemGlobe)
                    .padding(.vertical, 8)
            }
            #if DEBUG
            Section {
                ResetSetupButton(didReset: didReset)
            }
            #endif
        }
        .listStyle(.insetGrouped)
        .setupColumn()
        .navigationTitle(Self.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct KeyboardInstructions: View {
    let systemGlobe: String

    // Leave room for stacked Burmese marks as the system text size grows.
    @ScaledMetric(relativeTo: .subheadline) private var guideSpacing: CGFloat = 9
    @ScaledMetric(relativeTo: .caption) private var stepSize: CGFloat = 22

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: guideSpacing) {
                heading("Keyboard ထည့်ရန်")
                addKeyboardSteps
            }
            Divider()
            FullAccessNote()
            Divider()
            VStack(alignment: .leading, spacing: guideSpacing) {
                heading("Keyboard ရွေးရန်")
                Text("\(systemGlobe) ကို ဖိထားပြီး\nMBoard ကို ရွေးပါ။")
            }
            Divider()
            VStack(alignment: .leading, spacing: guideSpacing) {
                heading("ဘာသာစကားပြောင်းရန်")
                Text("Space ရဲ့ ဘယ်ဘက်က 🌐 ကို နှိပ်ပါ။")
            }
        }
        .font(.subheadline)
        .lineSpacing(guideSpacing)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func heading(_ title: String) -> some View {
        Text(title).fontWeight(.semibold).accessibilityAddTraits(.isHeader)
    }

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
}

private struct FullAccessNote: View {
    @ScaledMetric(relativeTo: .subheadline) private var guideSpacing: CGFloat = 9

    var body: some View {
        VStack(alignment: .leading, spacing: guideSpacing) {
            Text("Allow Full Access").fontWeight(.semibold).accessibilityAddTraits(.isHeader)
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
}

struct FullAccessReminder: View {
    let didRespond: () -> Void
    @State private var settingsFailed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            FullAccessNote()
            Button {
                KeyboardSetup.openSettings { opened in
                    if opened { didRespond() } else { settingsFailed = true }
                }
            } label: {
                Label("Open Settings", systemImage: "arrow.up.right")
                    .frame(maxWidth: .infinity, minHeight: 30)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("setupFullAccess")
            if settingsFailed {
                Text("Open Settings manually and follow the steps above.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Button(action: didRespond) {
                Text("Not Now")
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("skipFullAccess")
        }
        .padding(.horizontal, 18)
        .padding(.top, 18)
        .padding(.bottom, 6)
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
                Text("Restart setup, the Full Access reminder and the Pro offer? Saved content, preferences and iOS keyboard settings stay unchanged.")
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
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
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
            if cleared {
                UserDefaults.standard.removeObject(forKey: KeyboardSetup.visited)
                UserDefaults.standard.removeObject(forKey: KeyboardSetup.practiced)
                UserDefaults.standard.removeObject(forKey: KeyboardSetup.offerPro)
                UserDefaults.standard.removeObject(forKey: KeyboardSetup.answered)
                didReset()
            } else {
                failed = true
            }
        }
    }
}
#endif
