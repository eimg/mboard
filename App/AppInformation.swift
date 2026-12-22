import SwiftUI
import UIKit

enum AppBrand: String {
    case keyboard = "MBoard"
    case notes = "MSpeech Lite"
}

struct BrandHeader: UIViewRepresentable {
    let brand: AppBrand

    func makeUIView(context: Context) -> UIStackView { Self.header(for: brand) }
    func updateUIView(_ view: UIStackView, context: Context) {}

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIStackView, context: Context) -> CGSize? {
        // A toolbar can propose zero width. Measure the whole heading like UIKit's custom bar item.
        let ideal = uiView.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        return CGSize(width: ideal.width, height: 36)
    }

    private static let markSize: CGFloat = 28
    private static let markRadius: CGFloat = 7
    private static let spacing: CGFloat = 9
    private static let titleSize: CGFloat = 20

    // UIKit needs native image and label views to include a custom bar item in its scroll-edge effect.
    static func barItem(for brand: AppBrand) -> UIBarButtonItem {
        let item = UIBarButtonItem(customView: header(for: brand))
        if #available(iOS 26.0, *) { item.hidesSharedBackground = true }
        return item
    }

    private static func header(for brand: AppBrand) -> UIStackView {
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
        return header
    }
}

struct SheetCloseItem: ToolbarContent {
    let identifier: String
    var label: LocalizedStringKey = "Close"
    var placement: ToolbarItemPlacement = .cancellationAction
    let action: () -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: placement) {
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

/// Reuse the same page when opened directly or pushed inside the speech menu.
struct SpeechMenuPage<Content: View>: View {
    let identifier: String
    let closeMenu: (() -> Void)?
    @ViewBuilder let content: () -> Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let closeMenu {
            content().toolbar {
                SheetCloseItem(identifier: identifier, placement: .navigationBarTrailing, action: closeMenu)
            }
        } else {
            NavigationStack {
                content().toolbar { SheetCloseItem(identifier: identifier) { dismiss() } }
            }
        }
    }
}

struct AppInformation: View {
    static let title = "Help & Info"

    var closeMenu: (() -> Void)? = nil
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private let email = "eimg@fairwayweb.com"
    private let issues = URL(string: "https://github.com/eimg/mboard/issues")!
    @State private var copiedEmail = false

    var body: some View {
        SpeechMenuPage(identifier: "closeInformation", closeMenu: closeMenu) {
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
                        ReadAloudGuide()
                    } label: {
                        GuideLabel(title: ReadAloudGuide.title, icon: "speaker.wave.2")
                    }
                    .accessibilityIdentifier("readAloudGuide")
                    NavigationLink {
                        ToolbarTranslationGuide()
                    } label: {
                        GuideLabel(title: ToolbarTranslationGuide.title, icon: "character.bubble")
                    }
                    .accessibilityIdentifier("toolbarTranslationGuide")
                    if #available(iOS 18, *) {
                        let phone = UIDevice.current.userInterfaceIdiom == .phone
                        backTapLink(phone ? "Back Tap အသုံးပြု၍ အသံဖြင့်စာရေးနည်း" : "Dictate with MBoard", systemImage: "mic", action: .dictate)
                            .accessibilityIdentifier("backTapGuide")
                        backTapLink(phone ? "Back Tap နှင့် ဘာသာပြန်စနစ်အသုံးပြုနည်း" : "Translate with MBoard", systemImage: "translate", action: .translate)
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
        }
    }

    private func backTapLink(_ title: String, systemImage: String, action: BackTapGuide.Action) -> some View {
        NavigationLink {
            BackTapGuide(action: action)
        } label: {
            GuideLabel(title: title, icon: systemImage)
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
    var closeMenu: (() -> Void)? = nil
    @ScaledMetric(relativeTo: .body) private var lineSpacing: CGFloat = 10

    var body: some View {
        SpeechMenuPage(identifier: "closeAboutMSpeech", closeMenu: closeMenu) {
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
    private var phone: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    var body: some View {
        List {
            switch action {
            case .dictate:
                BurmeseGuideStep(heading: "အသံဖြင့် စာရေးရန် ပြင်ဆင်ပါ",
                                 detail: Text("MBoard App တွင် “ကီးဘုတ်တွင် အသံဖြင့် စာရေးရန်” ကို ဖွင့်ပြီး မိုက်ခရိုဖုန်း အသုံးပြုခွင့်ပေးပါ။ MBoard အတွက် Live Activities နှင့် ကီးဘုတ်အတွက် Allow Full Access ကို ဖွင့်ပါ။"))
            case .translate:
                BurmeseGuideStep(heading: "ဘာသာပြန်ရန် ပြင်ဆင်ပါ",
                                 detail: Text("MBoard → Translation တွင် Ready offline ဟု မပြသေးလျှင် English မော်ဒယ်ကို ဒေါင်းလုဒ်လုပ်ပါ။ Shortcut အတွက် Allow Full Access ဖွင့်ပါ။ မိုက်ခရိုဖုန်း မလိုပါ။"))
                BurmeseGuideStep(heading: "ဘာသာစကား ရွေးပါ",
                                 detail: Text("ကီးဘုတ်ရှိ Translate Draft နှင့် ဘာသာစကား အတူတူ သုံးပါသည်။ ဘာသာပြန်ချက်အပေါ်ရှိ ဘာသာစကားကို နှိပ်၍ ပြောင်းနိုင်သည်။"))
            }
            BurmeseGuideStep(heading: "MSpeech Shortcut သုံးနေသူများအတွက်",
                             detail: Text("Shortcuts App တွင် သိမ်းထားသော Shortcut ၏ … ကို နှိပ်ပါ။ MSpeech Action ကို ဖယ်ပြီး ထိုနေရာတွင် MBoard → \(action.rawValue) ကို ထည့်၍ သိမ်းပါ။ Shortcut အသစ် ထပ်လုပ်ရန် မလိုပါ။"))
            BurmeseGuideStep(heading: "Shortcut အသစ်ထည့်ရန်", detail: shortcutPath)
            if phone {
                BurmeseGuideStep(heading: "Back Tap ကို စစ်ဆေးပါ",
                                 detail: Text("Settings → Accessibility → Touch → Back Tap → \(action.gesture) တွင် \(action.rawValue) အတွက် သိမ်းထားသော Shortcut ကို ရွေးပါ။"))
            }
            switch action {
            case .dictate:
                BurmeseGuideStep(heading: "အသုံးပြုနိုင်ပါပြီ",
                                 detail: Text(phone
                                    ? "MBoard ကီးဘုတ် ဖွင့်ထားချိန်တွင် iPhone ၏ ကျောဘက်ကို နှစ်ချက်တို့ပါ။ “နားထောင်နေသည်…” ပေါ်လာလျှင် စပြောပါ။ ခဏနား၍ စာပေါ်လာလျှင် ဆက်ပြောပါ။ မိုက်ပိတ်ရန် နှစ်ချက် ထပ်တို့ပါ။"
                                    : "MBoard ကီးဘုတ် ဖွင့်ထားချိန်တွင် Shortcut ကို သုံးပါ။ ခဏနား၍ စာပေါ်လာလျှင် ဆက်ပြောပါ။ မိုက်ပိတ်ရန် Shortcut ကို ထပ်သုံးပါ။"))
            case .translate:
                BurmeseGuideStep(heading: "စာကို ဘာသာပြန်ရန်",
                                 detail: Text("အသံဖြင့် စာရေးနေပါက အရင်ပိတ်ပါ။ MBoard ကီးဘုတ် ဖွင့်ထားချိန်တွင် စာမရွေးဘဲ မြန်မာစာအဆုံးတွင် တစ်ချက်တို့ပါ။ စာလုံးရေ ၂၀၀၀ အထိ ဘာသာပြန်နိုင်သည်။"))
                BurmeseGuideStep(heading: "ဘာသာပြန်ချက်ကို စစ်ဆေးပါ",
                                 detail: Text((phone ? "iPhone ၏ ကျောဘက်ကို သုံးချက်တို့ပါ။ " : "Shortcut ကို သုံးပါ။ ") + "ဘာသာပြန်ချက်ကို စစ်ဆေးပြီး “အစားထိုးပါ” သို့မဟုတ် “အောက်မှာထည့်ပါ” ကို နှိပ်ပါ။ “အောက်မှာထည့်ပါ” က မူရင်းစာအောက်တွင် တစ်ကြောင်းခြား၍ ထည့်ပေးသည်။ အစားထိုးပြီးနောက် Undo ပေါ်လာလျှင် မူရင်းစာကို ပြန်ယူနိုင်သည်။ ဘာသာပြန်ချက်ကို ကူးယူရန် ညာဘက်အပေါ်ထောင့်ရှိ စာရွက်နှစ်ရွက်ပုံကို နှိပ်ပါ။"))
            }
        }
        .navigationTitle(action.rawValue)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var shortcutPath: Text {
        let plus = Text("+").font(.title2.bold()).foregroundColor(.blue)
        return Text("Shortcuts App → \(plus) → MBoard → \(action.rawValue) ကို ရွေး၍ သိမ်းပါ။")
    }
}

struct GuideLabel: View {
    let title: String
    let icon: String
    @ScaledMetric(relativeTo: .body) private var spacing: CGFloat = 5

    var body: some View {
        Label(title, systemImage: icon)
            .lineSpacing(spacing)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, spacing)
    }
}

struct GuideButton<Guide: View>: View {
    let title: String
    let identifier: String
    @ViewBuilder let guide: () -> Guide
    @State private var presented = false

    var body: some View {
        Button { presented = true } label: {
            GuideLabel(title: title, icon: "questionmark.circle")
        }
        .accessibilityIdentifier("open" + identifier)
        .sheet(isPresented: $presented) {
            NavigationStack {
                guide()
                    .toolbar { SheetCloseItem(identifier: "close" + identifier) { presented = false } }
            }
        }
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

struct CreditsView: View {
    var body: some View {
        List {
            Section("MSpeech Lite") {
                Link("MSpeech · Voice Notes and dictation", destination: URL(string: "https://github.com/eimg/mspeech")!)
                license("MSpeech · MIT License", "MSpeech-LICENSE")
            }
            Section("Burmese Speech Recognition") {
                Text("The keyboard and MSpeech Lite share one offline Freococo model. MBoard converted it to use 4-bit matrix weights and FP16 convolution weights using ONNX Runtime. The keyboard uses a minimal build.")
                    .accessibilityIdentifier("modelConversion")
                Link("freococo · Myanmar ASR", destination: URL(string: "https://huggingface.co/freococo/myanmar_asr")!)
                Link("thura2 · ONNX Model and Vocabulary", destination: URL(string: "https://huggingface.co/thura2/freococo-myanmar-asr-onnx")!)
                license("Apache License 2.0", "Model-LICENSE")
            }
            Section("Read Aloud") {
                Text("Nara contributors created Htet Myat, Shoon, Thazin and Ko Banyar. MBoard uses mixed INT4/INT8 quantization and windowed inference for mobile playback.")
                Link("Nara Mini v1 · YeeNyunn/nara-mini-v1", destination: ReadingVoicesView.source)
                Link("Nara Audio", destination: URL(string: "https://naraaudio.app")!)
                Link("MBoard voice packs · GitHub", destination: ReadingVoicesView.release)
                license("Nara Mini · Apache 2.0", "NaraMini")
            }
            Section("Offline Translation") {
                Text("MBoard quantizes the weights to 10 bits for download. The tokenizer is unchanged.")
                Link("MBoard translation model · GitHub", destination: URL(string: "https://github.com/eimg/mboard/releases/tag/translation-v1")!)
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
                if Bundle.keyboardResources.url(forResource: "Handwriting-Notices", withExtension: "txt") != nil {
                    license("Google ML Kit · Digital Ink", "Handwriting-Notices")
                }
                license("Burmese Word List", "BurmeseWords-LICENSE")
                license("Pwo Karen Keyboards", "PwoKeyboards")
                license("Mon Keyboard and Regional Word Lists", "RegionalWords-LICENSE")
                license("Unicode Emoji and CLDR", "Unicode-LICENSE")
                Link("Tatoeba · English Sentences (CC0)", destination: URL(string: "https://downloads.tatoeba.org/exports/per_language/eng/")!)
            }
        }
        .setupColumn()
        .navigationTitle("Credits and Licenses").navigationBarTitleDisplayMode(.inline)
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
            .setupColumn(document: true)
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
