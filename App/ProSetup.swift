import AVFoundation
import CryptoKit
import DeviceCheck
import SwiftUI

enum ProEnrollment {
    @MainActor static func prepareDictation() async throws -> Bool {
        let allowed = await withCheckedContinuation { continuation in
            AVAudioSession.sharedInstance().requestRecordPermission { continuation.resume(returning: $0) }
        }
        try Task.checkCancellation()
        guard allowed else { return false }
        let file = KeyboardPreferences.sharedFile
        var preferences = KeyboardPreferences.load(from: file)
        preferences.onDemandDictation = true
        try preferences.save(to: file)
        return true
    }

    static func testConnection(_ candidate: BYOKTest, saved: Bool = false) async throws -> ProReply {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-TestBYOKSetup") {
            guard candidate.key == "sample" else { throw ProConnection.Failure.rejectedKey }
            return ProReply(catalog: .init(provider: candidate.provider, voices: ["elevenlabs/scribe-v3"], writings: (1...30).map { "Text-\($0)" }))
        }
        #endif
        if saved {
            do { return try await ProConnection.testKey(candidate) }
            catch ProConnection.Failure.verification { /* Renew an expired installation grant below. */ }
        }
        _ = try await activate(.personal)
        return try await ProConnection.testKey(candidate)
    }

    enum Source: Equatable { case personal, automatic, invite(String) }

    static func activate(_ source: Source) async throws -> ProReply {
        let steps: (challenge: String, activate: String, code: String?)
        switch source {
        case .automatic:
            #if DEBUG && targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("-TestInviteOnly") {
                throw ProConnection.Failure.inviteRequired
            }
            #endif
            steps = ("publicChallenge", "publicActivate", nil)
        case .invite(let code): steps = ("challenge", "activate", code)
        case .personal: steps = ("personalChallenge", "personalActivate", nil)
        }
        let point = try ProConnection.publicKey()
        var request = ProConnection.Registration(op: steps.challenge, publicKey: point, code: steps.code)
        let reply = try await ProConnection.register(request)
        if source == .automatic, reply.registered == true {
            return try await ProConnection.checkEnrollment()
        }
        let (token, needsProof) = try request.activationChallenge(reply)
        request.op = steps.activate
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

private struct ProNoticeLayout: ViewModifier {
    var style: Font.TextStyle = .footnote
    @ScaledMetric(relativeTo: .footnote) private var inset: CGFloat = 3

    func body(content: Content) -> some View {
        content.burmeseLineSpacing(relativeTo: style)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, inset)
    }
}

// Keep the full, case-sensitive ID for requests and for disambiguating variants in search.
private func modelName(_ id: String) -> String {
    let slug = id.split(separator: "/").last.map(String.init) ?? id
    let names = ["gpt": "GPT", "deepseek": "DeepSeek", "openai": "OpenAI", "asr": "ASR",
                 "stt": "STT", "llama": "Llama", "glm": "GLM", "qwen": "Qwen"]
    return slug.split(whereSeparator: { "-_: ".contains($0) }).map { part in
        let word = String(part)
        if let name = names[word.lowercased()] { return name }
        if word == word.lowercased() && !(word.hasPrefix("o") && word.dropFirst().first?.isNumber == true) {
            return word.prefix(1).uppercased() + word.dropFirst()
        }
        return word
    }.joined(separator: " ")
}

private struct BYOKModelList: View, Identifiable {
    let id: String
    let options: [String]
    let selected: String
    let select: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        NavigationStack {
            let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
            let matches = options.filter {
                query.isEmpty || $0.localizedCaseInsensitiveContains(query) ||
                    modelName($0).localizedCaseInsensitiveContains(query)
            }
            List {
                if matches.isEmpty { Text("No matching models").foregroundStyle(.secondary) }
                ForEach(matches, id: \.self) { model in
                    Button {
                        select(model)
                        dismiss()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: modelName(model)).foregroundStyle(.primary)
                                Text(verbatim: model).font(.footnote).foregroundStyle(.secondary)
                            }.fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            if selected == model { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                        }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("model." + model)
                    .accessibilityAddTraits(selected == model ? .isSelected : [])
                }
            }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search models")
            .navigationTitle(id).navigationBarTitleDisplayMode(.inline)
            .toolbar { SheetCloseItem(identifier: "closeModelList") { dismiss() } }
        }
    }
}

struct ProQuotaView: View {
    let quota: ProQuota.Display?
    let updated: Date?
    let stale: Bool
    let refresh: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                if let quota, updated != nil {
                    Text(quota.balance).font(.subheadline)
                        .foregroundStyle(quota.exhausted ? Color.red : quota.unknown ? Color.secondary : Color.primary)
                        .modifier(ProNoticeLayout(style: .subheadline))
                } else {
                    Text("လက်ကျန်").foregroundStyle(.secondary).modifier(ProNoticeLayout(style: .body))
                }
                Spacer(minLength: 4)
                Button(action: refresh) {
                    Image(systemName: "arrow.clockwise").frame(width: 44, height: 44)
                }.buttonStyle(.borderless).accessibilityLabel("လက်ကျန် ပြန်စစ်ရန်")
            }
            if let quota, let updated {
                if let fraction = quota.fraction {
                    ProgressView(value: fraction).accessibilityHidden(true).padding(.bottom, 4)
                }
                if !quota.warning.isEmpty {
                    Text(quota.warning).font(.footnote).foregroundStyle(.red).modifier(ProNoticeLayout())
                }
                if !quota.reset.isEmpty {
                    Text(quota.reset).font(.caption).foregroundStyle(.secondary).modifier(ProNoticeLayout(style: .caption))
                }
                let time = DateFormatter.localizedString(from: updated, dateStyle: .short, timeStyle: .short)
                Text((stale ? "အချက်အလက်ဟောင်း · " : "") + "နောက်ဆုံးစစ်ချိန် \(time)။")
                    .font(.caption).foregroundStyle(stale ? Color.red : Color.secondary)
                    .modifier(ProNoticeLayout(style: .caption))
            }
        }.privacySensitive()
    }
}

struct ProSetup: View {
    init(fromSetup: Bool = false) {
        _showInvitation = State(initialValue: fromSetup && !ProConnection.enabled && !ProConnection.personal
                                && !UserDefaults.standard.bool(forKey: "pro.enrolled"))
    }

    @State private var enabled = ProConnection.enabled
    @State private var personal = ProConnection.personal
    @State private var showWritingPreferences = false
    @State private var showBYOK = false
    @State private var provider = ""
    @State private var chosenVoice = ""
    @State private var chosenWriting = ""
    @State private var quota: ProQuota.Display?
    @State private var updated: Date?
    @State private var stale = false
    @AppStorage("pro.enrolled") private var enrolled = false
    @State private var showInvitation: Bool
    @State private var needsCode = false
    @State private var offerRecovery = false
    @State private var pendingBYOK = false
    @State private var invitationError = ""
    @State private var busy = false
    @State private var message = ""
    @State private var needsSettings = false
    @State private var task: Task<Void, Never>?
    @State private var voice = UserDefaults.standard.string(forKey: "pro.voice") ?? "Scribe v3"
    @State private var text = UserDefaults.standard.string(forKey: "pro.text") ?? "DeepSeek V4.1 Flash"

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Form {
            activation
            Section {
                LabeledContent("Voice Model", value: personal ? modelName(chosenVoice) : voice)
                LabeledContent("Text Model", value: personal ? modelName(chosenWriting) : text)
            }
            Section {
                Button { showWritingPreferences = true } label: {
                    GuideLabel(title: "Writing Preferences", icon: "slider.horizontal.3")
                }
                .accessibilityIdentifier("openWritingPreferences")
                GuideButton(title: "Pro Guide", identifier: "ProGuide") { ProGuide() }
            }
        }
        .sheet(isPresented: $showWritingPreferences) { WritingPreferencesView() }
        .sheet(isPresented: $showBYOK, onDismiss: { if personal { loadSelection() } }) {
            byokSettings
        }
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showInvitation, onDismiss: {
            if pendingBYOK {
                pendingBYOK = false
                showBYOK = true
            }
        }) {
            ProInvitation(busy: busy, needsCode: $needsCode, offerRecovery: offerRecovery,
                          error: $invitationError, useBYOK: {
                pendingBYOK = true
                showInvitation = false
            }) { source in
                beginActivation(source)
            }
            .id(needsCode)
            .presentationDetents(typeSize >= .xxLarge ? [.large] : [.height(needsCode ? 470 : 342), .large])
            .presentationDragIndicator(.visible)
            .interactiveDismissDisabled(busy)
        }
        .onDisappear { task?.cancel() }
        .onAppear {
            if personal { loadSelection() }
            guard enabled, !busy else { return }
            if !personal { enrolled = true }
            task?.cancel()
            task = Task { await refreshStatus() }
        }
    }

    #if DEBUG && targetEnvironment(simulator)
    @State private var sampleProfile: ProProfile? = ProcessInfo.processInfo.arguments.contains("-TestBYOKSaved")
        ? ProProfile(provider: "OpenRouter", key: "sample", voice: "elevenlabs/scribe-v3",
                     writing: "Text-29", providerPolicy: true) : nil
    #endif

    private var byokSettings: BYOKSetup {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-TestBYOKSetup") {
            return BYOKSetup(active: false, apply: useKey, stop: stopUsingKey,
                             read: { (sampleProfile, sampleProfile != nil) }, save: { sampleProfile = $0 })
        }
        #endif
        return BYOKSetup(active: personal, apply: useKey, stop: stopUsingKey,
                         read: { (try? ProConnection.profile(), ProConnection.hasSavedKey) }, save: ProConnection.save)
    }

    private func loadSelection() {
        guard let saved = try? ProConnection.profile() else {
            // Fail closed if the credential is temporarily inaccessible.
            ProConnection.enabled = false
            enabled = false
            if !ProConnection.hasSavedKey {
                ProConnection.personal = false
                personal = false
            }
            return
        }
        provider = saved.provider
        chosenVoice = saved.voice
        chosenWriting = saved.writing
    }

    @MainActor private func useKey(_ profile: ProProfile, reply: ProReply) {
        task?.cancel()
        ProConnection.personal = true
        personal = true
        provider = profile.provider
        chosenVoice = profile.voice
        chosenWriting = profile.writing
        needsSettings = false
        showQuota(reply)
        ProConnection.enabled = true
        enabled = true
        showBYOK = false
    }

    private func stopUsingKey(deleting: Bool) {
        showBYOK = false
        guard personal else { return }
        let resume = !deleting && ProConnection.resumeInvitation && enrolled
        task?.cancel()
        ProConnection.personal = false
        personal = false
        enabled = false
        updated = nil
        message = ""
        needsSettings = false
        if resume { beginActivation(nil) }
    }

    private func showQuota(_ reply: ProReply) {
        quota = reply.quota?.display(personal: personal) ?? .init(balance: "လက်ကျန် မသိရသေးပါ။", unknown: true)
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
                    if personal {
                        Text("BYOK").font(.caption.bold()).foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                    }
                    if busy && !showInvitation {
                        ProgressView().controlSize(.small).accessibilityLabel("Checking registration")
                    }
                }
            }
            .accessibilityIdentifier("togglePro")
            .disabled(busy)
            if enabled {
                ProQuotaView(quota: quota, updated: updated, stale: stale) {
                    task?.cancel()
                    task = Task { await refreshStatus() }
                }
            }
            Button {
                task?.cancel()
                showBYOK = true
            } label: {
                HStack {
                    Label("BYOK", systemImage: "key").foregroundStyle(.primary)
                    Spacer()
                    Text(personal ? provider : "Bring Your Own Key").font(.subheadline).foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                }
            }.accessibilityIdentifier("openBYOK").disabled(busy)
            if needsSettings { Button("Open Settings") { openMBoardSystemSettings() } }
        } footer: {
            if !message.isEmpty { Text(message).modifier(ProNoticeLayout()).accessibilityIdentifier("proMessage") }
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
            showBYOK = true
        } else if personal || enrolled {
            beginActivation(nil)
        } else {
            requestInvitation()
        }
    }

    private func requestInvitation(renewing: Bool = false) {
        enrolled = false
        needsCode = false
        offerRecovery = false
        invitationError = renewing ? "Pro ကို ပြန်ဖွင့်ပါ။" : ""
        showInvitation = true
    }

    private func beginActivation(_ source: ProEnrollment.Source?) {
        guard !busy else { return }
        busy = true
        invitationError = ""
        task = Task { await enable(source) }
    }

    private func updateModels(_ reply: ProReply) {
        showQuota(reply)
        guard !personal, let asr = reply.asr, let model = reply.model else { return }
        voice = asr == "elevenlabs/scribe-v3" ? "Scribe v3" : asr
        text = model == "deepseek/deepseek-v4.1-flash-1214" ? "DeepSeek V4.1 Flash" : model
        UserDefaults.standard.set(voice, forKey: "pro.voice")
        UserDefaults.standard.set(text, forKey: "pro.text")
    }

    @MainActor private func enable(_ source: ProEnrollment.Source?) async {
        defer { busy = false }
        do {
            let reply: ProReply
            if personal {
                let profile = try ProConnection.profile()
                _ = try await ProEnrollment.activate(.personal)
                reply = try await ProConnection.personalCall(.init(op: "status"), profile: profile)
            } else if let source {
                reply = try await ProEnrollment.activate(source)
            } else {
                reply = try await ProConnection.checkEnrollment()
            }
            guard reply.configured == true else { throw ProConnection.Failure.unavailable }
            if !personal { enrolled = true }
            try Task.checkCancellation()
            // Registration survives a denied microphone prompt or a failed preferences write.
            showInvitation = false
            guard try await ProEnrollment.prepareDictation() else {
                needsSettings = true
                message = "မိုက်ခရိုဖုန်း အသုံးပြုခွင့် လိုအပ်ပါသည်။"
                return
            }
            updateModels(reply)
            ProConnection.enabled = true
            enabled = true
        } catch {
            guard !Task.isCancelled else { return }
            if !personal, source == nil, case ProConnection.Failure.enrollment = error {
                requestInvitation(renewing: true)
            } else if showInvitation {
                if source == .automatic, let failure = error as? ProConnection.Failure {
                    if failure == .inviteRequired {
                        needsCode = true
                        return
                    }
                    offerRecovery = failure == .unsupported
                }
                invitationError = ProConnection.message(error)
            } else {
                message = ProConnection.message(error)
            }
        }
    }
}

private struct ProInvitation: View {
    let busy: Bool
    @Binding var needsCode: Bool
    let offerRecovery: Bool
    @Binding var error: String
    let useBYOK: () -> Void
    let activate: (ProEnrollment.Source) -> Void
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
                    Text((needsCode
                          ? "လောလောဆယ် Pro ဖွင့်ရန် Invite Code လိုပါသည်။ Invite Code၊ "
                          : "Pro ကို အခမဲ့ သုံးနိုင်ပါသည်။ ") +
                         "စက်၏ Public Key နှင့် အတည်ပြုချက်ကို MBoard သို့ ပို့ပါမည်။ Pro သုံးချိန်တွင် အသံနှင့် သင်ရွေးချယ်ပို့သော Draft ကို MBoard မှတစ်ဆင့် ပြင်ပ AI ဝန်ဆောင်မှုများသို့ ပို့ပါမည်။")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .modifier(ProNoticeLayout(style: .subheadline))
                }
                .multilineTextAlignment(.center)
                .allowsHitTesting(false)
                if needsCode {
                    TextField("Invite Code", text: $code)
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
                }
                if !error.isEmpty {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                        .modifier(ProNoticeLayout(style: .footnote))
                        .accessibilityIdentifier("proMessage")
                        .allowsHitTesting(false)
                }
                VStack(spacing: 4) {
                    Button {
                        focused = false
                        activate(needsCode ? .invite(trimmed) : .automatic)
                    } label: {
                        HStack {
                            if busy { ProgressView().tint(.white) }
                            Text("Enable Pro").fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity, minHeight: 28)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .accessibilityIdentifier("enablePro")
                    .disabled(busy || (needsCode && !(6...48).contains(trimmed.count)))
                    if needsCode {
                        Button("Use Your Own API Key", action: useBYOK)
                            .accessibilityIdentifier("proFallbackBYOK")
                            .frame(minHeight: 44)
                            .disabled(busy)
                    } else if offerRecovery {
                        Button("Use Invite Code") {
                            error = ""
                            needsCode = true
                        }
                        .frame(minHeight: 44)
                        .disabled(busy)
                    }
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
        .onAppear { focused = needsCode }
    }
}

private extension WritingTool {
    var title: String {
        switch self {
        case .reply: "Suggest Replies"
        case .refine: "Refine"
        case .translate: "Translate"
        }
    }

    var example: String {
        switch self {
        case .reply: "အမြဲ ယဉ်ယဉ်ကျေးကျေး ပြန်ရေးပါ။"
        case .refine: "မူရင်းစာနဲ့ သိပ်မကွာအောင် ပြင်ပါ။"
        case .translate: "စကားပြောဟန်နဲ့ပဲ ဘာသာပြန်ပါ။"
        }
    }
}

private struct WritingPreferencesView: View {
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: WritingTool?
    @State private var saved: [WritingTool: String]
    @State private var drafts: [WritingTool: String]
    @State private var confirmReset = false
    @State private var failed = false
    @ScaledMetric(relativeTo: .body) private var spacing: CGFloat = 20
    private let store: WritingPreferences

    init() {
        let store = WritingPreferences()
        self.store = store
        let values = Dictionary(uniqueKeysWithValues: WritingTool.allCases.map { ($0, store.read($0) ?? "") })
        _saved = State(initialValue: values)
        _drafts = State(initialValue: values)
    }

    private var canSave: Bool {
        drafts.values.allSatisfy(WritingTool.valid) && WritingTool.allCases.contains { tool in
            let text = drafts[tool, default: ""]
            let value = text.allSatisfy(\.isWhitespace) ? "" : text
            return !value.utf8.elementsEqual(saved[tool, default: ""].utf8)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: spacing) {
                    Text("ရေးဟန်သတ်မှတ်ထားရန်")
                        .burmeseLineSpacing()
                        .padding(.horizontal, 4)
                    ForEach(WritingTool.allCases, id: \.self) { tool in
                        editor(tool)
                    }
                    if saved.values.contains(where: { !$0.isEmpty }) {
                        Button("Reset All Preferences", role: .destructive) { confirmReset = true }
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .confirmationDialog("Reset all writing preferences?", isPresented: $confirmReset, titleVisibility: .visible) {
                                Button("Reset All", role: .destructive) {
                                    do {
                                        try store.reset()
                                        focused = nil
                                        saved = [:]
                                        drafts = [:]
                                    } catch { failed = true }
                                }
                            }
                    }
                }
                .padding(20)
                .frame(maxWidth: 760)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Writing Preferences").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                SheetCloseItem(identifier: "closeWritingPreferences") { dismiss() }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        do { try store.save(drafts); dismiss() }
                        catch { failed = true }
                    }.disabled(!canSave).accessibilityIdentifier("saveWritingPreference")
                }
            }
            .alert("Couldn’t update writing preferences.", isPresented: $failed) { Button("OK") {} }
        }
    }

    private func editor(_ tool: WritingTool) -> some View {
        let text = drafts[tool, default: ""]
        let count = WritingTool.count(text)
        let invalid = (count ?? Int.max) > WritingTool.limit
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(tool.title).font(.headline)
                Spacer(minLength: 4)
                if focused == tool, let count {
                    Text("\(count) / \(WritingTool.limit)")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(invalid ? Color.red : Color.secondary)
                }
            }.padding(.horizontal, 4)
            ZStack(alignment: .topLeading) {
                TextField("", text: Binding(get: { drafts[tool] ?? "" }, set: { drafts[tool] = $0 }), axis: .vertical)
                    .lineLimit(3...8).burmeseLineSpacing()
                    .focused($focused, equals: tool)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                    .privacySensitive().accessibilityLabel(tool.title + " instructions")
                    .accessibilityIdentifier("writing." + tool.rawValue)
                if text.isEmpty {
                    Text("ဥပမာ - \(tool.example)").burmeseLineSpacing().foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(16)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .stroke(invalid ? Color.red : focused == tool ? Color.accentColor : .clear, lineWidth: 1.5)
                    .allowsHitTesting(false)
            }
            if count == nil {
                Text(text.utf8.contains(0) ? "Remove invalid characters." : "Text too long.")
                    .font(.footnote).foregroundStyle(.red)
            }
        }
    }
}

private struct ProGuide: View {
    var body: some View {
        List {
            Section {
                ToolGuide.modes.button
                GuideButton(title: ToolbarTranslationGuide.title, identifier: "ProLanguageTools") {
                    ToolbarTranslationGuide()
                }
            }
            BurmeseGuideStep(heading: "MBoard Pro", detail: Text("အင်တာနက်ဖြင့် အသံမှ စာပြောင်းခြင်း၊ ဘာသာပြန်ခြင်းနှင့် စာပြင်ခြင်းတို့ကို သုံးနိုင်ပါသည်။ Pro ကို ဖွင့်ပြီး Enable Pro ကို နှိပ်ပါ။ ကီးဘုတ်အတွက် Allow Full Access နှင့် မိုက်ခရိုဖုန်းခွင့် လိုပါသည်။"))
            BurmeseGuideStep(heading: "BYOK · Bring Your Own Key", detail: Text("ကိုယ်ပိုင် API Key သုံးရန် BYOK ကို တို့ပါ။ Provider ရွေး၍ Key ထည့်ပြီး Test Connection ကို နှိပ်ပါ။ ချိတ်ဆက်ပြီးလျှင် Voice Model နှင့် Text Model ရွေးပြီး Use BYOK ကို ဖွင့်ပါ။ နောက်တစ်ကြိမ်တွင် Model ပြောင်းလျှင် အလိုအလျောက် သိမ်းပါမည်။ ကုန်ကျငွေကို သင့် Provider က ကောက်ခံပါမည်။"))
            BurmeseGuideStep(heading: "Writing Preferences", detail: Text("Suggest Replies၊ Refine နှင့် Translate အတွက် ညွှန်ကြားချက် သီးခြားစီ ရေးထားနိုင်ပါသည်။ သက်ဆိုင်ရာ ညွှန်ကြားချက်ကိုသာ Draft နှင့်အတူ ပို့ပါသည်။ မူလအတိုင်း ပြန်သုံးရန် စာဖျက်ပြီး Save နှိပ်ပါ။"))
            BurmeseGuideStep(heading: "လက်ကျန်", detail: Text("Pro အောက်တွင် ယနေ့ လက်ကျန်ရာခိုင်နှုန်းကို ကြည့်ပါ။ BYOK သုံးလျှင် OpenRouter အတွက်သာ Key လက်ကျန်ကို သိနိုင်ပါသည်။ အကောင့်လက်ကျန်နှင့် ကွာနိုင်ပါသည်။"))
            BurmeseGuideStep(heading: "ကိုယ်ရေးအချက်အလက်", detail: Text("အသံကို Voice Model သို့ ပို့ပါသည်။ ဘာသာပြန်ရန်၊ စာပြင်ရန်၊ Suggest Replies သုံးရန် သို့မဟုတ် အသံဖြင့် ညွှန်ကြားရန် ရွေးမှသာ Draft ကို Text Model သို့ ပို့ပါသည်။ အခမဲ့ Pro သုံးလျှင် Zero Data Retention လမ်းကြောင်းကိုသာ သုံးပါသည်။ BYOK ဖြင့် သုံးလျှင် ရွေးထားသော Provider ၏ မူဝါဒအရ အချက်အလက်များကို သိမ်းထားနိုင်ပါသည်။ MBoard ဆာဗာတွင် Key၊ အသံနှင့် စာကို မသိမ်းပါ။"))
        }.navigationTitle("Pro Guide").navigationBarTitleDisplayMode(.inline)
    }
}

private struct BYOKSetup: View {
    let active: Bool
    let apply: (ProProfile, ProReply) -> Void
    let stop: (Bool) -> Void
    let read: () -> (ProProfile?, Bool)
    let save: (ProProfile?) throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var saved: ProProfile?
    @State private var hasSavedKey = false
    @State private var provider = BYOKTest.providers[0]
    @State private var input = ""
    @State private var loaded = false
    @State private var refresh: Task<Void, Never>?
    @State private var refreshing = false
    @State private var confirmPolicy = false
    @State private var tested: ProReply?
    @State private var voice = ""
    @State private var writing = ""
    @State private var message = ""
    @State private var needsSettings = false
    @State private var confirming = false
    @State private var picker: BYOKModelList?
    @State private var task: Task<Void, Never>?
    @FocusState private var focused: Bool

    private var policy: String {
        switch provider {
        case "Google Gemini": return "Google က အသံနှင့် စာကို သိမ်းထားနိုင်ပြီး အခမဲ့သုံးလျှင် AI လေ့ကျင့်ရန်ပါ သုံးနိုင်ပါသည်။"
        case "Hugging Face": return "Inference Providers ခွင့်ပါသော Token ကို သုံးပါ။ Hugging Face မှတစ်ဆင့် အသုံးပြုသော Provider များက အသံနှင့် စာကို သိမ်းထားနိုင်ပါသည်။"
        default: return "\(provider) ၏ မူဝါဒအရ အသံနှင့် စာကို သိမ်းထားနိုင်ပါသည်။"
        }
    }

    private var existing: ProProfile? { saved?.provider == provider ? saved : nil }
    private var key: String {
        input.isEmpty ? existing?.key ?? "" : input.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var showingSaved: Bool { existing != nil && input.isEmpty }
    private var selected: Bool { active && showingSaved }
    private var validModels: Bool {
        guard let options = tested?.catalog else { return false }
        return options.voices.contains(voice) && options.writings.contains(writing)
    }

    var body: some View {
        NavigationStack {
            Form {
                credentials
                if showingSaved || tested != nil {
                    Section {
                        modelRow("Voice Model", tested?.catalog?.voices ?? [], $voice)
                        modelRow("Text Model", tested?.catalog?.writings ?? [], $writing)
                    } footer: {
                        if refreshing {
                            ProgressView().controlSize(.small).accessibilityLabel("Refreshing models")
                        } else if tested != nil && !validModels {
                            Text("ရွေးထားသော Model မရနိုင်တော့ပါ။ အသစ်ပြန်ရွေးပါ။").modifier(ProNoticeLayout())
                        }
                    }
                    Section {
                        Toggle("Use BYOK", isOn: Binding(get: { selected }, set: { on in
                            if on { task = Task { await commit() } }
                            else {
                                cancelRefresh()
                                stop(false)
                            }
                        }))
                        .disabled(!selected && !validModels)
                        .accessibilityIdentifier("useBYOK")
                    } footer: {
                        if !selected {
                            Text("Use BYOK ဖွင့်လျှင် အသံနှင့် ရွေးချယ်ပို့သော စာကို \(provider) သို့ ပို့ရန် သဘောတူပါသည်။ သင့် Key မှ ကုန်ကျနိုင်ပြီး Zero Data Retention ကို အာမမခံပါ။")
                                .modifier(ProNoticeLayout())
                        }
                    }
                }
                if !message.isEmpty {
                    Section {
                        Text(message).font(.footnote).modifier(ProNoticeLayout()).foregroundStyle(.red)
                            .accessibilityIdentifier("byokMessage")
                        if showingSaved && tested == nil && !refreshing {
                            Button("Retry") { refreshSaved() }
                        }
                        if needsSettings { Button("Open Settings") { openMBoardSystemSettings() } }
                    }
                }
                if showingSaved || (saved == nil && hasSavedKey) {
                    Section {
                        Button("Delete Key", role: .destructive) { confirming = true }
                            .accessibilityIdentifier("deleteBYOK")
                            .confirmationDialog("Delete Key?", isPresented: $confirming, titleVisibility: .visible) {
                                Button("Delete Key", role: .destructive) { remove() }
                            } message: {
                                Text("ဤစက်မှသာ Key ကို ဖျက်ပါမည်။ Provider တွင် Key မပျက်ပါ။")
                            }
                    }
                }
            }
            .disabled(task != nil)
            .sheet(item: $picker, onDismiss: {
                if showingSaved, validModels, let saved, saved.providerPolicy != true,
                   saved.voice != voice || saved.writing != writing { confirmPolicy = true }
            }) { $0 }
            .alert("Change BYOK Models?", isPresented: $confirmPolicy) {
                Button("Cancel", role: .cancel) { restoreModels() }
                Button("Save Changes") { saveModels() }
            } message: {
                Text("မော်ဒယ်ပြောင်းလျှင် \(provider) ၏ မူဝါဒအတိုင်း အသံနှင့် စာကို သိမ်းထားနိုင်ပါသည်။ Zero Data Retention ကို အာမမခံပါ။")
            }
            .navigationTitle("BYOK").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                SheetCloseItem(identifier: "closeBYOK") {
                    task?.cancel()
                    cancelRefresh()
                    dismiss()
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                (saved, hasSavedKey) = read()
                if let saved, BYOKTest.providers.contains(saved.provider) {
                    provider = saved.provider
                    refreshSaved()
                }
            }
            .onDisappear {
                task?.cancel()
                cancelRefresh()
                input = ""
                saved = nil
            }
        }
    }

    private var credentials: some View {
        Section {
            Picker("Provider", selection: Binding(get: { provider }, set: { name in
                guard provider != name else { return }
                provider = name
                input = ""
                invalidate()
            })) {
                ForEach(BYOKTest.providers, id: \.self) { Text($0) }
            }.accessibilityIdentifier("byokProvider")
            SecureField(existing.map { "API Key   ••••\($0.key.suffix(4))" } ?? "API Key",
                        text: Binding(get: { input }, set: { input = $0; invalidate() }))
                .accessibilityIdentifier("personalKey")
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .privacySensitive().focused($focused).submitLabel(.done)
                .onSubmit { focused = false }
            if !showingSaved {
                if tested != nil {
                    Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Button {
                        focused = false
                        task = Task { await test() }
                    } label: {
                        HStack {
                            Text("Test Connection")
                            if task != nil { ProgressView() }
                        }
                    }.disabled(key.isEmpty).accessibilityIdentifier("testConnection")
                }
            }
        } footer: {
            Text("API Key ကို ဤဖုန်းတွင်သာ သိမ်းပါသည်။ MBoard ဆာဗာမှတစ်ဆင့် \(provider) သို့ လုံခြုံစွာ ပို့ပြီး ဆာဗာတွင် မသိမ်းပါ။ \(policy)")
                .font(.footnote).modifier(ProNoticeLayout())
        }
    }

    private func modelRow(_ title: String, _ options: [String], _ selection: Binding<String>) -> some View {
        Button {
            focused = false
            picker = BYOKModelList(id: title, options: options, selected: selection.wrappedValue) { id in
                guard selection.wrappedValue != id else { return }
                selection.wrappedValue = id
                if showingSaved && validModels && saved?.providerPolicy == true { saveModels() }
            }
        } label: {
            HStack {
                Text(title).foregroundStyle(.primary)
                Spacer()
                Text(verbatim: modelName(selection.wrappedValue))
                    .foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                if !options.isEmpty { Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary) }
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(options.isEmpty)
        .accessibilityIdentifier("choose" + title)
    }

    private func restoreModels() {
        voice = existing?.voice ?? ""
        writing = existing?.writing ?? ""
    }

    private func saveModels() {
        guard showingSaved, let existing, validModels else { return }
        let profile = ProProfile(provider: provider, key: existing.key, voice: voice, writing: writing, providerPolicy: true)
        do {
            try save(profile)
            saved = profile
            message = ""
        } catch {
            restoreModels()
            message = ProConnection.message(error)
        }
    }

    // A saved-key check can renew its installation grant and send the key again.
    // Stop it at the action, before key removal or the sheet dismissal animation.
    private func cancelRefresh() {
        refresh?.cancel()
        refresh = nil
        refreshing = false
    }

    private func invalidate() {
        cancelRefresh()
        tested = nil
        message = ""
        needsSettings = false
        if showingSaved { refreshSaved() }
    }

    private func refreshSaved() {
        restoreModels()
        refreshing = true
        message = ""
        refresh = Task { await test() }
    }

    @MainActor private func test() async {
        let returning = showingSaved
        defer {
            if !Task.isCancelled {
                if returning { refreshing = false } else { task = nil }
            }
        }
        let candidate = BYOKTest(provider: provider, key: key)
        do {
            let reply = try await ProEnrollment.testConnection(candidate, saved: returning)
            try Task.checkCancellation()
            guard let options = reply.catalog, provider == candidate.provider, key == candidate.key else { return }
            if !returning {
                voice = existing?.voice ?? options.voices.first ?? ""
                writing = existing?.writing ?? options.writings.first ?? ""
            }
            tested = reply
            message = ""
        } catch {
            if !Task.isCancelled { message = ProConnection.message(error) }
        }
    }

    @MainActor private func commit() async {
        defer { task = nil }
        guard let reply = tested, reply.quota != nil, reply.catalog?.provider == provider, validModels else { return }
        do {
            guard try await ProEnrollment.prepareDictation() else {
                needsSettings = true
                message = "မိုက်ခရိုဖုန်း အသုံးပြုခွင့် လိုအပ်ပါသည်။"
                return
            }
            try Task.checkCancellation()
            let profile = ProProfile(provider: provider, key: key, voice: voice, writing: writing, providerPolicy: true)
            try save(profile)
            apply(profile, reply)
        } catch {
            if !Task.isCancelled { message = ProConnection.message(error) }
        }
    }


    private func remove() {
        cancelRefresh()
        do {
            try save(nil)
            stop(true)
        } catch { message = ProConnection.message(error) }
    }
}
