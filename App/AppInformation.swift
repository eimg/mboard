import SwiftUI
import UIKit

enum AppBrand: String {
    case keyboard = "MBoard"
    case notes = "MSpeech Lite"
}

enum BrandHeader {
    private static let markSize: CGFloat = 28
    private static let markRadius: CGFloat = 7
    private static let spacing: CGFloat = 9
    private static let titleSize: CGFloat = 20

    // UIKit needs native image and label views to include a custom bar item in its scroll-edge effect.
    static func barItem(for brand: AppBrand) -> UIBarButtonItem {
        let mark = UIImageView(image: UIImage(named: brand == .keyboard ? "MBoardMark" : "SpeechMark"))
        mark.layer.cornerRadius = markRadius
        mark.layer.cornerCurve = .continuous
        mark.clipsToBounds = true
        NSLayoutConstraint.activate([
            mark.widthAnchor.constraint(equalToConstant: markSize),
            mark.heightAnchor.constraint(equalToConstant: markSize)
        ])
        let title = UILabel()
        title.text = brand.rawValue
        title.font = .boldSystemFont(ofSize: titleSize)
        let header = UIStackView(arrangedSubviews: [mark, title])
        header.alignment = .center
        header.spacing = spacing
        header.isAccessibilityElement = true
        header.accessibilityTraits = .header
        header.accessibilityLabel = title.text
        header.accessibilityIdentifier = "mboardHeader"
        let item = UIBarButtonItem(customView: header)
        if #available(iOS 26.0, *) { item.hidesSharedBackground = true }
        return item
    }
}

struct SheetCloseItem: ToolbarContent {
    let identifier: String
    var label: LocalizedStringKey = "Close"
    let action: () -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            if #available(iOS 26, *) {
                Button(role: .close, action: action)
                    .accessibilityLabel(Text(label))
                    .accessibilityIdentifier(identifier)
            } else {
                Button(action: action) { Label(label, systemImage: "xmark") }
                    .accessibilityIdentifier(identifier)
            }
        }
    }
}

struct AppInformation: View {
    static let title = "Help & Info"

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private let email = "eimg@fairwayweb.com"
    private let issues = URL(string: "https://github.com/eimg/mboard/issues")!
    @State private var copiedEmail = false
    @ScaledMetric(relativeTo: .body) private var instructionLineSpacing: CGFloat = 10

    var body: some View {
        NavigationStack {
            List {
                VStack(spacing: 8) {
                    Image("MBoardMark").resizable().scaledToFit()
                        .frame(width: 72, height: 72)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .accessibilityHidden(true)
                    Text("MBoard").font(.title2.bold())
                    Text("Version \(version)").font(.subheadline).foregroundStyle(.secondary)
                        .accessibilityIdentifier("appVersion")
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
                Section {
                    NavigationLink {
                        ToolbarTranslationGuide()
                    } label: {
                        Label(ToolbarTranslationGuide.title, systemImage: "character.bubble")
                            .lineSpacing(instructionLineSpacing / 2)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.vertical, instructionLineSpacing / 2)
                    }
                    .accessibilityIdentifier("toolbarTranslationGuide")
                    if #available(iOS 18, *), UIDevice.current.userInterfaceIdiom == .phone {
                        backTapLink("Back Tap အသုံးပြု၍ အသံဖြင့်စာရေးနည်း", systemImage: "mic", action: .dictate)
                            .accessibilityIdentifier("backTapGuide")
                        backTapLink("Back Tap နှင့် ဘာသာပြန်စနစ်အသုံးပြုနည်း", systemImage: "translate", action: .translate)
                            .accessibilityIdentifier("backTapTranslationGuide")
                    }
                    NavigationLink {
                        TypingTipsReader()
                            .navigationTitle("Typing Tips")
                            .navigationBarTitleDisplayMode(.inline)
                    } label: {
                        Label("Typing Tips", systemImage: "keyboard")
                    }
                    .accessibilityIdentifier("openTypingTips")
                }
                Section {
                    HStack(spacing: 8) {
                        Link(destination: URL(string: "mailto:" + email)!) {
                            Group {
                                if dynamicTypeSize.isAccessibilitySize {
                                    // Avoid introducing a hyphen into the displayed address.
                                    Text(verbatim: email.replacingOccurrences(of: "@", with: "@\n"))
                                        .lineLimit(2)
                                        .minimumScaleFactor(0.5)
                                } else {
                                    Label(email, systemImage: "envelope")
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.65)
                                }
                            }
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .accessibilityLabel(email)
                        .accessibilityIdentifier("supportEmail")
                        Button {
                            UIPasteboard.general.string = email
                            copiedEmail = true
                            UIAccessibility.post(notification: .announcement, argument: "Email Address Copied")
                        } label: {
                            Image(systemName: copiedEmail ? "checkmark" : "doc.on.doc")
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel(copiedEmail ? "Email Address Copied" : "Copy Email Address")
                        .accessibilityIdentifier("copySupportEmail")
                        .task(id: copiedEmail) {
                            guard copiedEmail else { return }
                            try? await Task.sleep(nanoseconds: 1_600_000_000)
                            if !Task.isCancelled { copiedEmail = false }
                        }
                    }
                    .buttonStyle(.borderless)
                    Link(destination: issues) {
                        Label("GitHub Issues", systemImage: "arrow.up.right.square")
                    }.accessibilityIdentifier("supportIssues")
                } header: {
                    Text("Support")
                } footer: {
                    Text("Anyone can read a GitHub issue.").lineSpacing(6)
                }
                Section {
                    NavigationLink {
                        PrivacyReader().navigationTitle("Privacy Policy").navigationBarTitleDisplayMode(.inline)
                    } label: {
                        Label("Privacy Policy", systemImage: "hand.raised")
                    }.accessibilityIdentifier("privacyPolicy")
                    NavigationLink {
                        CreditsView()
                    } label: {
                        Label("Credits and Licenses", systemImage: "doc.text")
                    }.accessibilityIdentifier("credits")
                }
            }.accessibilityIdentifier("informationList")
                .navigationTitle(Self.title).navigationBarTitleDisplayMode(.inline)
                .toolbar { SheetCloseItem(identifier: "closeInformation") { dismiss() } }
        }
    }

    private func backTapLink(_ title: String, systemImage: String, action: BackTapGuide.Action) -> some View {
        NavigationLink {
            BackTapGuide(action: action)
        } label: {
            Label(title, systemImage: systemImage)
                .lineSpacing(instructionLineSpacing / 2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, instructionLineSpacing / 2)
        }
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "–") (\(info?["CFBundleVersion"] as? String ?? "–"))"
    }
}

private struct GetMSpeechLink: View {
    var body: some View {
        Link(destination: URL(string: "https://apps.apple.com/app/id6842864203")!) {
            Label("MSpeech ရယူရန်", systemImage: "arrow.up.right.square")
        }
        .accessibilityIdentifier("getMSpeech")
    }
}

struct AboutMSpeech: View {
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .body) private var lineSpacing: CGFloat = 10

    var body: some View {
        NavigationStack {
            List {
                Text("MSpeech မြန်မာအသံစာပြောင်းစနစ်မှ အခြေခံလုပ်ဆောင်ချက်များကို MBoard တွင် ပူးတွဲထည့်သွင်းပေးထားခြင်း ဖြစ်ပါသည်။ ပိုမိုပြည့်စုံသည့် မြန်မာအသံစာပြောင်း လုပ်ဆောင်ချက်များအတွက် ပင်မ MSpeech App ကို အသုံးပြုပါ။")
                    .lineSpacing(lineSpacing)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, lineSpacing)
                    .accessibilityIdentifier("aboutMSpeechText")
                GetMSpeechLink()
            }
            .navigationTitle("About MSpeech")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { SheetCloseItem(identifier: "closeAboutMSpeech") { dismiss() } }
        }
    }
}

private struct BackTapGuide: View {
    enum Action: String {
        case dictate = "Dictate with MBoard"
        case translate = "Translate with MBoard"

        var gesture: String { self == .dictate ? "Double Tap" : "Triple Tap" }
    }

    let action: Action

    var body: some View {
        List {
            GetMSpeechLink()
            switch action {
            case .dictate:
                BurmeseGuideStep(heading: "MSpeech နှင့် ပူးတွဲအသုံးပြုရန်",
                                 detail: Text("ပင်မ MSpeech App တွင် တစ်ကြိမ် အသံဖြင့် စာရေးကြည့်ပါ။ မိုက်ခရိုဖုန်းနှင့် Live Activities ကို ခွင့်ပြုပါ။ MBoard ကီးဘုတ်အတွက် Allow Full Access ကို ဖွင့်ပါ။"))
            case .translate:
                BurmeseGuideStep(heading: "ဘာသာပြန်ရန် ပြင်ဆင်ပါ",
                                 detail: Text("MSpeech → Menu → View Models တွင် English မော်ဒယ် ရှိမရှိ စစ်ပါ။ မရှိသေးလျှင် ဒေါင်းလုဒ်လုပ်ပါ။ ဤ Shortcut အတွက် MBoard ကီးဘုတ်၏ Allow Full Access ကို ဖွင့်ပါ။ မိုက်ခရိုဖုန်း မလိုပါ။"))
                BurmeseGuideStep(heading: "ဘာသာစကား ရွေးပါ",
                                 detail: Text("MSpeech → Menu → Default Translation Language တွင် ဘာသာစကား ရွေးပါ။ English မှလွဲ၍ အခြားဘာသာစကားများအတွက် iOS 26 နှင့် သက်ဆိုင်ရာ Apple ဘာသာစကားများ လိုအပ်သည်။"))
            }
            BurmeseGuideStep(heading: "Shortcut ထည့်ပါ", detail: shortcutPath)
            BurmeseGuideStep(heading: "Back Tap Setting ထည့်ပါ",
                             detail: Text("Settings → Accessibility → Touch → Back Tap → \(action.gesture) တွင် \(action.rawValue) ကို ရွေးပါ။"))
            switch action {
            case .dictate:
                BurmeseGuideStep(heading: "အသုံးပြုနိုင်ပါပြီ",
                                 detail: Text("MBoard ကီးဘုတ် ဖွင့်ထားချိန်တွင် iPhone ၏ ကျောဘက်ကို နှစ်ချက်တို့ပါ။ “နားထောင်နေသည်…” ပေါ်လာလျှင် စပြောပါ။ ပိတ်ရန် နှစ်ချက် ထပ်တို့ပါ။"))
            case .translate:
                BurmeseGuideStep(heading: "စာကို ဘာသာပြန်ရန်",
                                 detail: Text("အသံဖြင့် စာရေးနေပါက အရင်ပိတ်ပါ။ MBoard ကီးဘုတ် ဖွင့်ထားချိန်တွင် စာမရွေးဘဲ မြန်မာစာအဆုံးတွင် တစ်ချက်တို့ပါ။ App နှစ်ခုလုံးကို အပ်ဒိတ်လုပ်ထားလျှင် စာလုံးရေ ၂၀၀၀ အထိ ဘာသာပြန်နိုင်သည်။"))
                BurmeseGuideStep(heading: "ဘာသာပြန်ချက်ကို စစ်ဆေးပါ",
                                 detail: Text("iPhone ၏ ကျောဘက်ကို သုံးချက်တို့ပါ။ ဘာသာပြန်ချက်ကို စစ်ဆေးပြီး “အစားထိုးပါ” သို့မဟုတ် “အောက်မှာထည့်ပါ” ကို နှိပ်ပါ။ “အောက်မှာထည့်ပါ” က မူရင်းစာအောက်တွင် တစ်ကြောင်းခြား၍ ထည့်ပေးသည်။ အစားထိုးပြီးနောက် Undo ပေါ်လာလျှင် မူရင်းစာကို ပြန်ယူနိုင်သည်။ ဘာသာပြန်ချက်ကို ကူးယူရန် ညာဘက်အပေါ်ထောင့်ရှိ စာရွက်နှစ်ရွက်ပုံကို နှိပ်ပါ။"))
            }
        }
        .navigationTitle(action.rawValue)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var shortcutPath: Text {
        let plus = Text("+").font(.title2.bold()).foregroundColor(.blue)
        return Text("Shortcuts App → \(plus) → MSpeech → \(action.rawValue) ကို ရွေး၍ သိမ်းပါ။")
    }
}

struct BurmeseGuideStep: View {
    let heading: String
    let detail: Text
    @ScaledMetric(relativeTo: .body) private var lineSpacing: CGFloat = 10

    var body: some View {
        VStack(alignment: .leading, spacing: lineSpacing) {
            Text(heading).font(.headline).accessibilityAddTraits(.isHeader)
            detail.font(.body).foregroundStyle(.secondary)
        }
        .lineSpacing(lineSpacing)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, lineSpacing)
    }
}

private struct CreditsView: View {
    var body: some View {
        List {
            Section("MSpeech Lite") {
                Link("MSpeech · Voice Notes and dictation", destination: URL(string: "https://github.com/eimg/mspeech")!)
                license("MSpeech · MIT License", "MSpeech-LICENSE")
            }
            Section("Burmese Speech Recognition") {
                Text("The keyboard and MSpeech Lite share one offline Freococo model. MBoard converted it to use 4-bit matrix weights and FP16 convolution weights with a minimal ONNX Runtime.")
                    .accessibilityIdentifier("modelConversion")
                Link("freococo · Myanmar ASR", destination: URL(string: "https://huggingface.co/freococo/myanmar_asr")!)
                Link("thura2 · ONNX Model and Vocabulary", destination: URL(string: "https://huggingface.co/thura2/freococo-myanmar-asr-onnx")!)
                license("Apache License 2.0", "Model-LICENSE")
            }
            Section("Offline Translation") {
                Link("Freococo · MyanmarTranslator 210M Pro", destination: URL(string: "https://huggingface.co/freococo/MyanmarTranslator-210M-Pro")!)
                license("Model · Apache License 2.0", "Model-LICENSE")
                license("Google · SentencePiece", "SentencePiece-LICENSE")
            }
            Section("On-Device Runtime") {
                Link("Microsoft · ONNX Runtime 1.24.2", destination: URL(string: "https://github.com/microsoft/onnxruntime/releases/tag/v1.24.2")!)
                license("Microsoft · MIT License", "Runtime-LICENSE")
                license("Third-Party Runtime Notices", "Runtime-Notices")
            }
            Section("Keyboard Data") {
                license("Burmese Word List", "BurmeseWords-LICENSE")
                license("Unicode Emoji and CLDR", "Unicode-LICENSE")
                Link("Tatoeba · English Sentences (CC0)", destination: URL(string: "https://downloads.tatoeba.org/exports/per_language/eng/")!)
            }
        }.navigationTitle("Credits and Licenses").navigationBarTitleDisplayMode(.inline)
    }

    private func license(_ title: String, _ name: String) -> some View {
        NavigationLink(title) { BundledDocument(name: name, title: title) }
    }
}

/// UIKit lays out the runtime's long third-party notice lazily as the reader scrolls.
private struct BundledDocument: View {
    let name: String
    let title: String
    @ScaledMetric(relativeTo: .body) private var fontSize: CGFloat = 17

    var body: some View {
        DocumentText(name: name, fontSize: fontSize)
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }
}

private struct DocumentText: UIViewRepresentable {
    let name: String
    let fontSize: CGFloat
    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.textContainerInset = UIEdgeInsets(top: 16, left: 16, bottom: 20, right: 16)
        view.accessibilityIdentifier = "document-" + name
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        let key = "\(name)-\(fontSize)"
        guard context.coordinator.key != key else { return }
        context.coordinator.key = key
        let url = Bundle.keyboardResources.url(forResource: name, withExtension: "txt")
        let text = url.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "This document could not be opened."
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3
        let body: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: fontSize), .foregroundColor: UIColor.label, .paragraphStyle: paragraph]
        view.attributedText = NSAttributedString(string: text, attributes: body)
    }

    final class Coordinator { var key: String? }
    func makeCoordinator() -> Coordinator { Coordinator() }
}

private struct TypingTipsReader: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> TypingTipsController { TypingTipsController() }
    func updateUIViewController(_ controller: TypingTipsController, context: Context) {}
}

private struct PrivacyReader: UIViewRepresentable {
    func makeUIView(context: Context) -> PrivacyPolicyTextView { PrivacyPolicyTextView() }
    func updateUIView(_ view: PrivacyPolicyTextView, context: Context) {}
}
