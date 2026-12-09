import SwiftUI
import UIKit

enum AppBrand: String {
    case keyboard = "MBoard"
    case notes = "MSpeech"
}

struct BrandHeader: View {
    let brand: AppBrand
    @Environment(\.colorScheme) private var colorScheme

    @ViewBuilder private var mark: some View {
        switch brand {
        case .keyboard:
            Image("MBoardMark").renderingMode(.original).resizable()
        case .notes:
            // Match the two MBoardMark palettes while keeping the speech glyph vector-based.
            let dark = colorScheme == .dark
            Image("SpeechMark")
                .renderingMode(.template)
                .resizable()
                .foregroundStyle(dark ? Color(red: 2/255, green: 140/255, blue: 254/255) : .white)
                .background(dark ? Color(red: 26/255, green: 26/255, blue: 27/255)
                                 : Color(red: 0, green: 118/255, blue: 254/255))
        }
    }

    var body: some View {
        HStack(spacing: 9) {
            mark
                .frame(width: 28, height: 28)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .accessibilityHidden(true)
            Text(verbatim: brand.rawValue)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(.primary)
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("mboardHeader")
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
                    if #available(iOS 18, *), UIDevice.current.userInterfaceIdiom == .phone {
                        NavigationLink {
                            BackTapGuide()
                        } label: {
                            Label(BackTapGuide.title, systemImage: "mic")
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.vertical, instructionLineSpacing / 2)
                        }
                        .accessibilityIdentifier("backTapGuide")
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
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }.accessibilityIdentifier("closeInformation")
                    }
                }
        }
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "–") (\(info?["CFBundleVersion"] as? String ?? "–"))"
    }
}

private struct BackTapGuide: View {
    static let title = "Back Tap အသုံးပြုနည်း"
    @ScaledMetric(relativeTo: .body) private var lineSpacing: CGFloat = 10

    var body: some View {
        List {
            step("Shortcut ထည့်ပါ",
                 "Shortcuts → + → MBoard → Dictate with MBoard ကို ရွေး၍ သိမ်းပါ။ ရှိပြီးသား shortcut ကို ဆက်သုံးနိုင်ပါသည်။")
            step("Back Tap Setting ထည့်ပါ",
                 "Settings → Accessibility → Touch → Back Tap → Double Tap တွင် Dictate with MBoard ကို ရွေးပါ။")
            step("အသုံးပြုနိုင်ပါပြီ",
                 "MBoard ကီးဘုတ် ဖွင့်ထားချိန်တွင် iPhone ၏ ကျောဘက်ကို နှစ်ချက်တို့ပါ။ “နားထောင်နေသည်…” ပေါ်လာလျှင် စပြောပါ။ နောက်တစ်ကြိမ် ကျောဘက်ကို နှစ်ချက်တို့၍ ပြန်ပိတ်နိုင်ပါသည်။")
        }
        .navigationTitle(Self.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func step(_ heading: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: lineSpacing) {
            Text(heading).font(.headline).accessibilityAddTraits(.isHeader)
            Text(detail).font(.body).foregroundStyle(.secondary)
        }
        .lineSpacing(lineSpacing)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, lineSpacing)
    }
}

private struct CreditsView: View {
    var body: some View {
        List {
            Section("MBoard Keyboard") {
                Text("MBoard model conversion").font(.headline)
                Text("The keyboard uses 4-bit matrix weights, FP16 convolution weights and a minimal ONNX Runtime for offline recognition.")
                    .accessibilityIdentifier("modelConversion")
                Link("MSpeech · Voice Notes and dictation", destination: URL(string: "https://github.com/eimg/mspeech")!)
                license("MSpeech · MIT License", "MSpeech-LICENSE")
            }
            Section("Burmese Speech Recognition") {
                Link("freococo · Myanmar ASR", destination: URL(string: "https://huggingface.co/freococo/myanmar_asr")!)
                Link("thura2 · ONNX Model and Vocabulary", destination: URL(string: "https://huggingface.co/thura2/freococo-myanmar-asr-onnx")!)
                license("Apache License 2.0", "Model-LICENSE")
            }
            Section("Burmese–English Refinement") {
                Link("Aung Zay Thant · Raj 0.6B", destination: URL(string: "https://huggingface.co/aungzaythant/Raj-0.6B")!)
                license("Raj · Model Notice", "Raj-NOTICE")
                license("llama.cpp and ggml · Licenses", "RajRuntime-LICENSE")
            }
            Section("On-Device Runtime") {
                Link("Microsoft · ONNX Runtime 1.24.2", destination: URL(string: "https://www.nuget.org/packages/Microsoft.ML.OnnxRuntime/1.24.2")!)
                license("Microsoft · MIT License", "Runtime-LICENSE")
                license("Third-Party Runtime Notices", "Runtime-Notices")
            }
            Section("Nara SAR") {
                Link("Nara · Nara SAR", destination: URL(string: "https://huggingface.co/YeeNyunn/nara-sar")!)
                license("Nara and Meta · Notices and licenses", "Nara-NOTICE")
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
        let url = Bundle.main.url(forResource: name, withExtension: "txt")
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
