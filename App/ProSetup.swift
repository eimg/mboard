import AVFoundation
import CryptoKit
import DeviceCheck
import SwiftUI

enum ProEnrollment {
    static func activate(_ code: String?) async throws -> ProReply {
        let point = try ProConnection.publicKey()
        var request = ProConnection.Registration(op: code == nil ? "personalChallenge" : "challenge", publicKey: point, code: code)
        let reply = try await ProConnection.register(request)
        guard let token = reply.challenge, let needsProof = reply.attest, token.utf8.count == 64 else {
            throw ProConnection.Failure.unavailable
        }
        request.op = code == nil ? "personalActivate" : "activate"
        request.challenge = token
        if needsProof {
            #if DEBUG
            // This development profile uses out-of-band approval of a single device.
            throw ProConnection.Failure.unsupported
            #else
            let service = DCAppAttestService.shared
            guard service.isSupported else { throw ProConnection.Failure.unsupported }
            var input = Data()
            for i in stride(from: 0, to: 64, by: 2) {
                guard let byte = UInt8(token.dropFirst(i).prefix(2), radix: 16) else {
                    throw ProConnection.Failure.unavailable
                }
                input.append(byte)
            }
            input.append(point)
            let id = try await service.generateKey()
            request.keyID = id
            request.proof = try await service.attestKey(id, clientDataHash: Data(SHA256.hash(data: input)))
            #endif
        }
        return try await ProConnection.register(request)
    }

    #if DEBUG && !targetEnvironment(simulator)
    static func prepareDevelopmentPhone() {
        let args = ProcessInfo.processInfo.arguments
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        if args.contains("-PrepareProDevice") {
            try? ProConnection.publicKey().write(to: folder.appendingPathComponent("pro.pub"),
                                                 options: [.atomic, .completeFileProtection])
        }
    }
    #endif
}

struct ProSetup: View {
    @State private var enabled = ProConnection.enabled
    @State private var personal = ProConnection.personal
    @State private var catalog: ProReply.Catalog?
    @State private var apiKey = ""
    @State private var chosenVoice = ""
    @State private var chosenWriting = ""
    @State private var quota = ""
    @State private var updated: Date?
    @State private var stale = false
    @AppStorage("pro.enrolled") private var enrolled = false
    @State private var showInvitation = false
    @State private var invitationError = ""
    @State private var busy = false
    @State private var message = ""
    @State private var needsSettings = false
    @State private var task: Task<Void, Never>?
    @State private var voice = UserDefaults.standard.string(forKey: "pro.voice") ?? "Scribe v3"
    @State private var text = UserDefaults.standard.string(forKey: "pro.text") ?? "DeepSeek V4.1 Flash"

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var noticeSpacing: CGFloat = 10

    private func notice(_ symbol: String, _ title: String) -> some View {
        Label {
            Text(title).lineSpacing(noticeSpacing).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol).foregroundStyle(.secondary)
        }.padding(.vertical, 6)
    }

    var body: some View {
        Form {
            activation
            Section {
                Picker("Pro", selection: Binding(get: { personal }, set: switchMode)) {
                    Text("Managed").tag(false)
                    Text("Personal").tag(true)
                }.pickerStyle(.segmented).disabled(busy || enabled)
                if personal {
                    personalSettings
                }
            } footer: {
                if enabled { Text("ပြောင်းရန် Pro ကို အရင်ပိတ်ပါ။") }
            }
            Section {
                if !personal { notice("globe", "Pro ကို ပထမဆုံးဖွင့်လျှင် Invitation Code နှင့် စက်၏ Public Key ကို အင်တာနက်မှတစ်ဆင့် MBoard သို့ ပို့ပါမည်။") }
                notice("arrow.up.circle", "Pro မိုက်ကို နှိပ်လျှင် ချက်ချင်း အသံဖမ်းပါမည်။ စာပြောင်းရန် အသံကို OpenRouter မှတစ်ဆင့် ရွေးထားသော Voice Model သို့ ပို့ပါမည်။")
                notice("text.bubble", "Language Tools တွင် ဘာသာပြန်ရန်၊ စာရေးရန်၊ ပြင်ရန် နှိပ်မှသာ ညွှန်ကြားချက်နှင့် မူကြမ်းကို OpenRouter မှတစ်ဆင့် အောက်ပါ Text Model သို့ ပို့ပါမည်။")
                notice("checkmark.shield", "စာဖတ်ပြရန် အင်တာနက် မသုံးပါ။ MBoard ဆာဗာတွင် အသံနှင့် စာသားကို မသိမ်းပါ။ Zero Data Retention လမ်းကြောင်းကိုသာ သုံးပါသည်။")
            }
            Section {
                ToolGuide.modes.button
                GuideButton(title: ToolbarTranslationGuide.title, identifier: "ProLanguageTools") {
                    ToolbarTranslationGuide()
                }
            }
            if !personal {
                Section {
                    LabeledContent("Voice Model", value: voice)
                    LabeledContent("Text Model", value: text)
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showInvitation) {
            ProInvitation(busy: busy, error: $invitationError) { code in
                beginActivation(code: code)
            }
            .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(354)])
            .presentationDragIndicator(.visible)
            .interactiveDismissDisabled(busy)
        }
        .onDisappear { task?.cancel(); apiKey = "" }
        .onAppear {
            if personal { loadSelection() }
            guard enabled, !busy else { return }
            if !personal { enrolled = true }
            task?.cancel()
            task = Task { await refreshStatus() }
        }
    }

    private func loadSelection() {
        let saved = try? ProConnection.profile()
        chosenVoice = saved?.voice ?? ""
        chosenWriting = saved?.writing ?? ""
    }

    private func switchMode(_ value: Bool) {
        guard !busy, !enabled else { return }
        task?.cancel()
        ProConnection.personal = value
        personal = value
        apiKey = ""
        catalog = nil
        message = ""
        needsSettings = false
        updated = nil
        if personal { loadSelection() }
    }

    @ViewBuilder private var personalSettings: some View {
        notice("key", "Personal ဖွင့်လျှင် စက်အတည်ပြုချက်ကို MBoard သို့ ပို့ပါမည်။ API Key ကို ဤစက်တွင်သာ သိမ်းပါမည်။ စစ်ဆေးရန်၊ လက်ကျန်ကြည့်ရန်နှင့် Pro သုံးရန် Key နှင့် သက်ဆိုင်ရာ အသံ၊ စာကို MBoard ဆာဗာမှတစ်ဆင့် OpenRouter သို့ ပို့ပါမည်။ သင့် Key မှ ကုန်ကျပါမည်။")
        if !enabled {
            Button("OpenRouter · Model စာရင်းယူရန်") {
                busy = true
                message = ""
                task = Task {
                    defer { busy = false }
                    do {
                        let point = try ProConnection.publicKey()
                        let reply = try await ProConnection.register(.init(op: "catalog", publicKey: point, code: nil))
                        try Task.checkCancellation()
                        guard let options = reply.catalog, let first = options.voices.first,
                              let second = options.writings.first else { throw ProConnection.Failure.unavailable }
                        if chosenVoice.isEmpty { chosenVoice = first }
                        if chosenWriting.isEmpty { chosenWriting = second }
                        if !options.voices.contains(chosenVoice) { chosenVoice = "" }
                        if !options.writings.contains(chosenWriting) { chosenWriting = "" }
                        catalog = options
                    } catch { if !Task.isCancelled { message = ProConnection.message(error) } }
                }
            }.disabled(busy)
            if let catalog {
                Picker("Voice Model", selection: $chosenVoice) {
                    if chosenVoice.isEmpty { Text("ရွေးပါ").tag("") }
                    ForEach(catalog.voices, id: \.self) { Text($0) }
                }.disabled(busy)
                Picker("Text Model", selection: $chosenWriting) {
                    if chosenWriting.isEmpty { Text("ရွေးပါ").tag("") }
                    ForEach(catalog.writings, id: \.self) { Text($0) }
                }.disabled(busy)
            }
            SecureField("OpenRouter API Key", text: $apiKey)
                .accessibilityIdentifier("personalKey")
                .textInputAutocapitalization(.never).autocorrectionDisabled().privacySensitive().disabled(busy)
            Text("Model ရွေးပြီး ပုံမှန် API Key ထည့်ကာ Pro ဖွင့်ပါ။ Management Key မသုံးပါနှင့်။ သိမ်းထားသော Key ကို ဆက်သုံးရန် အလွတ်ထားပါ။")
                .font(.footnote).lineSpacing(noticeSpacing)
            Button("API Key ဖျက်ရန်", role: .destructive) {
                do {
                    try ProConnection.save(nil)
                    apiKey = ""
                    catalog = nil
                    loadSelection()
                    message = "Key ဖျက်ပြီးပါပြီ။"
                } catch { message = ProConnection.message(error) }
            }.disabled(busy)
        }
        if catalog == nil || enabled {
            LabeledContent("Voice Model", value: chosenVoice)
            LabeledContent("Text Model", value: chosenWriting)
        }
    }

    private func showQuota(_ reply: ProReply) {
        quota = reply.quota?.summary(personal: personal) ?? "လက်ကျန် မသိရသေးပါ။"
        updated = Date()
        stale = false
        message = ""
    }

    @MainActor private func refreshStatus() async {
        do {
            let reply: ProReply
            if personal {
                reply = try await ProConnection.personalCall(.init(op: "status"), profile: ProConnection.profile())
            } else {
                reply = try await ProConnection.checkEnrollment()
            }
            guard !Task.isCancelled, enabled else { return }
            updateModels(reply)
        } catch {
            guard !Task.isCancelled, enabled else { return }
            stale = true
            enabled = ProConnection.enabled
            switch error {
            case ProConnection.Failure.enrollment:
                ProConnection.enabled = false
                enabled = false
                if !personal { requestInvitation(renewing: true) }
            case ProConnection.Failure.suspended, ProConnection.Failure.verification, ProConnection.Failure.credential:
                ProConnection.enabled = false
                enabled = false
                message = ProConnection.message(error)
            default:
                message = ProConnection.message(error)
            }
        }
    }

    private var activation: some View {
        Section {
            Toggle(isOn: Binding(get: { enabled }, set: setEnabled)) {
                HStack {
                    Text("MBoard Pro")
                    if busy && !showInvitation {
                        ProgressView().controlSize(.small).accessibilityLabel("Checking registration")
                    }
                }
            }
            .accessibilityIdentifier("togglePro")
            .disabled(busy)
            if enabled {
                if let updated {
                    Text(quota).font(.footnote).lineSpacing(noticeSpacing).privacySensitive()
                    Text((stale ? "အချက်အလက်ဟောင်း · " : "") + updated.formatted(date: .numeric, time: .shortened))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button("လက်ကျန် ပြန်စစ်ရန်") {
                    task?.cancel()
                    task = Task { await refreshStatus() }
                }
            }
            if needsSettings { Button("Open Settings") { openMBoardSystemSettings() } }
        } footer: {
            if !message.isEmpty { Text(message).lineSpacing(noticeSpacing).accessibilityIdentifier("proMessage") }
        }
    }

    private func setEnabled(_ value: Bool) {
        guard !busy else { return }
        task?.cancel()
        message = ""
        needsSettings = false
        if !value {
            ProConnection.enabled = false
            enabled = false
        } else if personal && (chosenVoice.isEmpty || chosenWriting.isEmpty) {
            message = "Model စာရင်းယူပြီး Voice နှင့် Text Model ရွေးပါ။"
        } else if personal || enrolled {
            beginActivation(code: nil)
        } else {
            requestInvitation()
        }
    }

    private func requestInvitation(renewing: Bool = false) {
        enrolled = false
        invitationError = renewing ? "Pro ကို ပြန်ဖွင့်ရန် Invitation Code ထပ်ထည့်ပါ။" : ""
        showInvitation = true
    }

    private func beginActivation(code: String?) {
        guard !busy else { return }
        busy = true
        invitationError = ""
        task = Task { await enable(code: code) }
    }

    private func updateModels(_ reply: ProReply) {
        showQuota(reply)
        guard !personal, let asr = reply.asr, let model = reply.model else { return }
        voice = asr == "elevenlabs/scribe-v3" ? "Scribe v3" : asr
        text = model == "deepseek/deepseek-v4.1-flash-1214" ? "DeepSeek V4.1 Flash" : model
        UserDefaults.standard.set(voice, forKey: "pro.voice")
        UserDefaults.standard.set(text, forKey: "pro.text")
    }

    @MainActor private func enable(code: String?) async {
        defer { busy = false }
        do {
            let reply: ProReply
            if personal {
                let saved = try? ProConnection.profile()
                let input = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let provider = catalog?.provider ?? saved?.provider,
                      let key = input.isEmpty ? saved?.key : input,
                      key.range(of: #"^sk-or-v1-[A-Za-z0-9_-]{16,160}$"#, options: .regularExpression) != nil,
                      !chosenVoice.isEmpty, !chosenWriting.isEmpty else { throw ProConnection.Failure.credential }
                let profile = ProProfile(provider: provider, key: key, voice: chosenVoice, writing: chosenWriting)
                _ = try await ProEnrollment.activate(nil)
                reply = try await ProConnection.personalCall(.init(op: "status"), profile: profile)
                try Task.checkCancellation()
                try ProConnection.save(profile)
                apiKey = ""
            } else if let code {
                reply = try await ProEnrollment.activate(code)
            } else {
                reply = try await ProConnection.checkEnrollment()
            }
            guard reply.configured == true else { throw ProConnection.Failure.unavailable }
            if !personal { enrolled = true }
            try Task.checkCancellation()
            // Registration survives a denied microphone prompt or a failed preferences write.
            showInvitation = false
            let allowed = await withCheckedContinuation { continuation in
                AVAudioSession.sharedInstance().requestRecordPermission { continuation.resume(returning: $0) }
            }
            try Task.checkCancellation()
            guard allowed else {
                needsSettings = true
                message = "မိုက်ခရိုဖုန်း အသုံးပြုခွင့် လိုအပ်ပါသည်။"
                return
            }
            let file = KeyboardPreferences.sharedFile
            var preferences = KeyboardPreferences.load(from: file)
            preferences.onDemandDictation = true
            try preferences.save(to: file)
            updateModels(reply)
            ProConnection.enabled = true
            enabled = true
        } catch {
            guard !Task.isCancelled else { return }
            if !personal, code == nil, case ProConnection.Failure.enrollment = error {
                requestInvitation(renewing: true)
            } else if showInvitation {
                invitationError = ProConnection.message(error)
            } else {
                message = ProConnection.message(error)
            }
        }
    }
}

private struct ProInvitation: View {
    let busy: Bool
    @Binding var error: String
    let activate: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var code = ""

    private var trimmed: String { code.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                VStack(spacing: 8) {
                    Text("Enable MBoard Pro")
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("proInvitationTitle")
                    Text("ဤစက်တွင် Pro ဖွင့်ရန် Invitation Code ထည့်ပါ။ Code နှင့် စက်၏ Public Key ကို MBoard သို့ ပို့ပါမည်။")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineSpacing(5)
                }
                .multilineTextAlignment(.center)
                .allowsHitTesting(false)
                TextField("Invitation Code", text: $code)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { focused = false }
                    .focused($focused)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 50)
                    .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                    .accessibilityIdentifier("proCode")
                    .disabled(busy)
                    .onChange(of: code) { _ in error = "" }
                if !error.isEmpty {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                        .lineSpacing(4)
                        .accessibilityIdentifier("proMessage")
                        .allowsHitTesting(false)
                }
                VStack(spacing: 4) {
                    Button {
                        focused = false
                        activate(trimmed)
                    } label: {
                        HStack {
                            if busy { ProgressView().tint(.white) }
                            Text("Enable MBoard Pro").fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity, minHeight: 28)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .accessibilityIdentifier("enablePro")
                    .disabled(busy || trimmed.count < 6)
                    Button("Cancel", role: .cancel) { dismiss() }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("cancelPro")
                        .disabled(busy)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 28)
            .padding(.bottom, 12)
            .background(Color.clear.contentShape(Rectangle()).onTapGesture { focused = false })
        }
        .scrollDismissesKeyboard(.immediately)
        .onAppear { focused = true }
    }
}
