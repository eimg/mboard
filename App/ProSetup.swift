import AVFoundation
import CryptoKit
import DeviceCheck
import SwiftUI

protocol ProAttesting {
    var isSupported: Bool { get }
    func generateKey() async throws -> String
    func attestKey(_ keyId: String, clientDataHash: Data) async throws -> Data
}

extension DCAppAttestService: ProAttesting {}

final class ProEnrollment {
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
            if candidate.provider == CompatibleAPI.name {
                return ProReply(catalog: .init(provider: candidate.provider, voices: ["whisper-1"], writings: ["chat"]))
            }
            let writing = ["deepseek/deepseek-v4.1-flash-1214", "openai/gpt-6.3-astra"] + (1...30).map { "Text-\($0)" }
            let voices = ["elevenlabs/scribe-v3", "openai/whisper-1"]
            return ProReply(catalog: .init(provider: candidate.provider, voices: voices,
                                           writings: writing, reasoning: [writing[0]: "optional", writing[1]: "minimum"],
                                           zdr: .init(voices: Set(voices), writings: [writing[0]])))
        }
        #endif
        if candidate.provider == CompatibleAPI.name { return try await ProConnection.testKey(candidate) }
        if saved {
            do { return try await ProConnection.testKey(candidate) }
            catch ProConnection.Failure.verification { /* Renew an expired installation grant below. */ }
        }
        do { _ = try await ProEnrollment().activate(.personal) }
        catch ProConnection.Failure.suspended { throw ProConnection.Failure.suspended }
        catch is CancellationError { throw CancellationError() }
        catch { throw ProConnection.Failure.byokRegistration }
        return try await ProConnection.testKey(candidate)
    }

    enum Source: Equatable { case personal, automatic, invite(String) }

    enum ProofFailure: Error { case temporary }

    // One attempt belongs to one sheet and one unedited code field. Never cache the code or proof.
    private struct Pending {
        let op, token, id: String
        let point, hash: Data
        let deadline: ContinuousClock.Instant
    }
    private var pending: Pending?

    private static var service: ProAttesting? {
        #if DEBUG
        return nil // Development phones use out-of-band approval.
        #else
        return DCAppAttestService.shared
        #endif
    }

    func activate(_ source: Source, service: ProAttesting? = ProEnrollment.service,
                  register: (ProConnection.Registration) async throws -> ProReply = ProConnection.register,
                  now: () -> ContinuousClock.Instant = { .now }) async throws -> ProReply {
        let steps: (challenge: String, activate: String, code: String?)
        switch source {
        case .automatic:
            #if DEBUG && targetEnvironment(simulator)
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-TestInviteOnly") { throw ProConnection.Failure.inviteRequired }
            if args.contains("-TestProofFailure") { throw ProConnection.Failure.unsupported }
            if args.contains("-TestAppleUnavailable") { throw ProofFailure.temporary }
            #endif
            steps = ("publicChallenge", "publicActivate", nil)
        case .invite(let code): steps = ("challenge", "activate", code)
        case .personal: steps = ("personalChallenge", "personalActivate", nil)
        }
        let retry = pending
        pending = nil
        let point = try ProConnection.publicKey()
        var request = ProConnection.Registration(op: steps.challenge, publicKey: point, code: steps.code)
        let proof: Pending
        if let retry, retry.op == steps.activate, retry.point == point, now() < retry.deadline {
            proof = retry
        } else {
            // The worker allows 180 seconds. Leave time for the final upload.
            let deadline = now().advanced(by: .seconds(160))
            let reply = try await register(request)
            if source == .automatic, reply.registered == true {
                return try await ProConnection.checkEnrollment()
            }
            let (token, needsProof) = try request.activationChallenge(reply)
            guard needsProof else {
                request.op = steps.activate
                request.challenge = token
                return try await register(request)
            }
            guard let service, service.isSupported else { throw ProConnection.Failure.unsupported }
            var input = Data()
            for i in stride(from: 0, to: 64, by: 2) {
                guard let byte = UInt8(token.dropFirst(i).prefix(2), radix: 16) else {
                    throw ProConnection.Failure.unavailable
                }
                input.append(byte)
            }
            input.append(point)
            try Task.checkCancellation()
            let id: String
            do { id = try await service.generateKey() }
            catch DCError.serverUnavailable { throw ProofFailure.temporary }
            catch { throw ProConnection.Failure.unsupported }
            proof = Pending(op: steps.activate, token: token, id: id, point: point,
                            hash: Data(SHA256.hash(data: input)), deadline: deadline)
        }
        guard let service else { throw ProConnection.Failure.unsupported }
        try Task.checkCancellation()
        request.op = proof.op
        request.challenge = proof.token
        request.keyID = proof.id
        do {
            request.proof = try await service.attestKey(proof.id, clientDataHash: proof.hash)
        } catch DCError.serverUnavailable {
            // Apple requires the same key and clientDataHash on the next explicit retry.
            try Task.checkCancellation()
            pending = proof
            throw ProofFailure.temporary
        } catch {
            throw ProConnection.Failure.unsupported
        }
        try Task.checkCancellation()
        guard now() < proof.deadline else { throw ProofFailure.temporary }
        return try await register(request)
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

enum ProInvitationMode {
    case automatic, retryApple, required, verificationFailed

    var needsCode: Bool { self == .required || self == .verificationFailed }

    var requestURL: URL {
        var mail = URLComponents()
        mail.scheme = "mailto"
        mail.path = AppInformation.supportEmail
        let reason = self == .verificationFailed ? "iOS verification failed" : "iOS"
        mail.queryItems = [URLQueryItem(name: "subject", value: "MBoard Pro Invite Code request (\(reason))")]
        return mail.url!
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
    @State private var invitationMode = ProInvitationMode.automatic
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
            ProInvitation(busy: busy, mode: $invitationMode,
                          error: $invitationError, useBYOK: {
                pendingBYOK = true
                showInvitation = false
            }) { source, attempt in
                beginActivation(source, using: attempt)
            }
            .id(invitationMode.needsCode)
            .presentationDetents(typeSize >= .xxLarge || invitationMode.needsCode
                                 ? [.large] : [.height(invitationMode == .retryApple ? 440 : 342), .large])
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
                     writing: "deepseek/deepseek-v4.1-flash-1214",
                     providerPolicy: ProcessInfo.processInfo.arguments.contains("-TestBYOKZDR") ? nil : true) : nil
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
            message = ProConnection.message(ProConnection.Failure.savedKey)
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
            case ProConnection.Failure.suspended, ProConnection.Failure.verification,
                 ProConnection.Failure.credential, ProConnection.Failure.savedKey:
                ProConnection.enabled = false
                enabled = false
                message = ProConnection.message(error, provider: provider)
            default:
                message = ProConnection.message(error, provider: provider)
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
        invitationMode = .automatic
        invitationError = renewing ? ProConnection.message(ProConnection.Failure.enrollment) : ""
        showInvitation = true
    }

    private func beginActivation(_ source: ProEnrollment.Source?, using attempt: ProEnrollment = ProEnrollment()) {
        guard !busy else { return }
        busy = true
        invitationError = ""
        task = Task { await enable(source, using: attempt) }
    }

    private func updateModels(_ reply: ProReply) {
        showQuota(reply)
        guard !personal, let asr = reply.asr, let model = reply.model else { return }
        voice = asr == "elevenlabs/scribe-v3" ? "Scribe v3" : asr
        text = model == "deepseek/deepseek-v4.1-flash-1214" ? "DeepSeek V4.1 Flash" : model
        UserDefaults.standard.set(voice, forKey: "pro.voice")
        UserDefaults.standard.set(text, forKey: "pro.text")
    }

    @MainActor private func enable(_ source: ProEnrollment.Source?, using attempt: ProEnrollment) async {
        defer { busy = false }
        do {
            let reply: ProReply
            if personal {
                let profile = try ProConnection.profile()
                if profile.provider != CompatibleAPI.name { _ = try await attempt.activate(.personal) }
                reply = try await ProConnection.personalCall(.init(op: "status"), profile: profile)
            } else if let source {
                reply = try await attempt.activate(source)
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
                switch error {
                case ProConnection.Failure.inviteRequired where source == .automatic:
                    invitationMode = .required
                case ProConnection.Failure.unsupported:
                    invitationMode = .verificationFailed
                    if source != .automatic { invitationError = ProConnection.message(error) }
                case ProEnrollment.ProofFailure.temporary:
                    if source == .automatic { invitationMode = .retryApple }
                    invitationError = "Apple မှတစ်ဆင့် ဤစက်ကို အတည်ပြု၍ မရသေးပါ။ ခဏစောင့်ပြီး ပြန်စမ်းပါ။"
                default:
                    if source == .automatic { invitationMode = .automatic }
                    invitationError = ProConnection.message(error)
                }
            } else {
                message = ProConnection.message(error, provider: provider)
            }
        }
    }
}

private struct ProInvitation: View {
    let busy: Bool
    @Binding var mode: ProInvitationMode
    @Binding var error: String
    let useBYOK: () -> Void
    let activate: (ProEnrollment.Source, ProEnrollment) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @FocusState private var focused: Bool
    @State private var code = ""
    @State private var attempt = ProEnrollment()
    @State private var showAddress = false

    private var needsCode: Bool { mode.needsCode }
    private var trimmed: String { code.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var introduction: String {
        switch mode {
        case .automatic, .retryApple: return "Pro သုံးနိုင်တဲ့ စက်တွေမှာ အခမဲ့ သုံးနိုင်ပါတယ်။"
        case .required: return ProConnection.message(ProConnection.Failure.inviteRequired)
        case .verificationFailed:
            return "Apple မှတစ်ဆင့် ဤစက်ကို အတည်မပြုနိုင်ပါ။ Invite Code ထည့်ပါ သို့မဟုတ် Request Invite Code ဖြင့် အကူအညီ တောင်းပါ။"
        }
    }

    private func requestInvite() {
        focused = false
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-TestNoMail") { showAddress = true; return }
        #endif
        openURL(mode.requestURL) { accepted in
            if !accepted { showAddress = true }
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                VStack(spacing: 8) {
                    Text("Enable MBoard Pro")
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("proInvitationTitle")
                    Text(introduction)
                        .font(.subheadline)
                        .modifier(ProNoticeLayout(style: .subheadline))
                }
                .multilineTextAlignment(.center)
                .contentShape(Rectangle())
                .onTapGesture { focused = false }
                if needsCode {
                    VStack(spacing: 4) {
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
                            .onChange(of: code) { _ in
                                attempt = ProEnrollment()
                                error = ""
                            }
                        Button("Request Invite Code", action: requestInvite)
                            .accessibilityIdentifier("requestInviteCode")
                            .frame(minHeight: 44)
                            .disabled(busy)
                    }
                }
                Text((needsCode ? "Invite Code၊ စက်၏ Public Key နှင့် လိုအပ်ပါက အတည်ပြုချက်ကို " :
                        "စက်၏ Public Key နှင့် အတည်ပြုချက်ကို ") +
                     "MBoard သို့ ပို့ပါမည်။ Pro သုံးချိန်တွင် အသံနှင့် သင်ရွေးချယ်ပို့သော Draft ကို MBoard မှတစ်ဆင့် ပြင်ပ AI ဝန်ဆောင်မှုများသို့ ပို့ပါမည်။")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .modifier(ProNoticeLayout())
                    .allowsHitTesting(false)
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
                        activate(needsCode ? .invite(trimmed) : .automatic, attempt)
                    } label: {
                        HStack {
                            if busy { ProgressView().tint(.white) }
                            Text(mode == .retryApple ? "Try Again" : "Enable Pro").fontWeight(.semibold)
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
                    } else if mode == .retryApple {
                        Button("Use Invite Code") {
                            error = ""
                            mode = .verificationFailed
                        }
                        .accessibilityIdentifier("useInviteCode")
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
        .alert("Request Invite Code", isPresented: $showAddress) {
            Button("Copy Email") { UIPasteboard.general.string = AppInformation.supportEmail }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(verbatim: AppInformation.supportEmail)
        }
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
            BurmeseGuideStep(heading: "BYOK · Bring Your Own Key", detail: Text("ကိုယ်ပိုင် API Key သုံးရန် BYOK ကို တို့ပါ။ Provider ရွေး၍ Key ထည့်ပြီး Test Connection ကို နှိပ်ပါ။ ချိတ်ဆက်ပြီးလျှင် Voice Model နှင့် Text Model ရွေးပြီး Use BYOK ကို ဖွင့်ပါ။ စာရင်းမှ Model ပြောင်းရွေးလျှင် အလိုအလျောက် သိမ်းပါမည်။ ကုန်ကျငွေကို သင့် Provider က ကောက်ခံပါမည်။"))
            BurmeseGuideStep(heading: "OpenAI Compatible", detail: Text("ယုံကြည်ရသော HTTPS Base URL နှင့် Key ထည့်ပါ။ ဤဆာဗာသို့ တိုက်ရိုက်ပို့ပါသည်။ Model စာရင်း မရလျှင် Enter Model IDs Manually ကို ဖွင့်ပါ။ အသံမှ စာပြောင်းရန် ဖုန်းကိုသာ သုံးလိုလျှင် Voice Model ID ကို ကွက်လပ်ထားပါ။ ကိုယ်တိုင်ထည့်ထားသော Model များကို စမ်းသပ်ပြီးမှ သိမ်းပါ။ စမ်းသပ်ခ ကုန်ကျနိုင်ပါသည်။"))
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
    @State private var base = ""
    @State private var manual = false
    @StateObject private var sampleTest = CompatibleTest()
    @State private var loaded = false
    @State private var refresh: Task<Void, Never>?
    @State private var refreshing = false
    @State private var confirmPolicy = false
    @State private var tested: ProReply?
    @State private var voice = ""
    @State private var writing = ""
    @State private var reasoning = false
    @State private var message = ""
    @State private var needsSettings = false
    @State private var confirming = false
    @State private var picker: BYOKModelList?
    @State private var task: Task<Void, Never>?
    @FocusState private var focused: Bool

    private var policy: String {
        switch provider {
        case "OpenRouter" where keepingZDR: return "အသံနှင့် စာအတွက် Zero Data Retention လမ်းကြောင်းကိုသာ သုံးပါသည်။"
        case "Google Gemini": return "Google က အသံနှင့် စာကို သိမ်းထားနိုင်ပြီး အခမဲ့သုံးလျှင် AI လေ့ကျင့်ရန်ပါ သုံးနိုင်ပါသည်။"
        case "Hugging Face": return "Inference Providers ခွင့်ပါသော Token ကို သုံးပါ။ Hugging Face မှတစ်ဆင့် အသုံးပြုသော Provider များက အသံနှင့် စာကို သိမ်းထားနိုင်ပါသည်။"
        default: return "\(provider) ၏ မူဝါဒအရ အသံနှင့် စာကို သိမ်းထားနိုင်ပါသည်။"
        }
    }

    private var custom: Bool { provider == CompatibleAPI.name }
    private var endpoint: String? { custom ? CompatibleAPI.endpoint(base) : nil }
    private var existing: ProProfile? {
        guard let saved, saved.provider == provider, !custom || (endpoint != nil && saved.baseURL == endpoint) else { return nil }
        return saved
    }
    private var key: String {
        input.isEmpty ? existing?.key ?? "" : input.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var showingSaved: Bool { existing != nil && input.isEmpty }
    private var keepingZDR: Bool { showingSaved && provider == "OpenRouter" && existing?.providerPolicy != true }
    private var needsPolicyConsent: Bool {
        guard showingSaved, let existing, existing.providerPolicy != true,
              existing.voice != profile.voice || existing.writing != writing else { return false }
        guard provider == "OpenRouter", let zdr = tested?.catalog?.zdr else { return true }
        return !zdr.voices.contains(voice) || !zdr.writings.contains(writing)
    }
    private var selected: Bool { active && showingSaved }
    private var reasoningMode: String? { tested?.catalog?.reasoning?[writing] }
    private var adjustable: Bool { reasoningMode == "optional" || reasoningMode == "minimum" }
    private var canSave: Bool {
        validModels && (!manual || (!sampleTest.busy && CompatibleAPI(profile).verifiedModels))
    }
    private var changedManualSelection: Bool {
        showingSaved && custom && ((existing?.manualModels == true) != manual ||
            (manual && (existing?.voice != profile.voice || existing?.writing != profile.writing)))
    }
    private var validModels: Bool {
        if manual {
            let api = CompatibleAPI(profile)
            return api.validCredentials && api.validID(writing) && (voice.isEmpty || api.validID(voice))
        }
        guard let options = tested?.catalog else { return false }
        return options.voices.contains(voice) && options.writings.contains(writing)
    }

    var body: some View {
        NavigationStack {
            Form {
                credentials
                if !message.isEmpty {
                    Section {
                        Text(message).font(.footnote).modifier(ProNoticeLayout()).foregroundStyle(.red)
                            .accessibilityIdentifier("byokMessage")
                        if showingSaved && !manual && tested == nil && !refreshing {
                            Button("Retry") { refreshSaved() }
                        }
                        if needsSettings { Button("Open Settings") { openMBoardSystemSettings() } }
                    }
                }
                if showingSaved || tested != nil || manual {
                    if manual {
                        manualFields
                    } else {
                        modelChoices
                    }
                    if custom {
                        CompatibleChecks(profile: profile, ready: validModels, test: sampleTest)
                    }
                    Section {
                        if changedManualSelection {
                            Button("Save Models") { saveModels() }.disabled(!canSave)
                        }
                        Toggle("Use BYOK", isOn: Binding(get: { selected }, set: { on in
                            if on { task = Task { await commit() } }
                            else {
                                cancelRefresh()
                                stop(false)
                            }
                        }))
                        .disabled(!selected && !canSave)
                        .accessibilityIdentifier("useBYOK")
                    } footer: {
                        if !selected && keepingZDR {
                            Text("Use BYOK ပြန်ဖွင့်လျှင် သင့် Key မှ ကုန်ကျနိုင်ပါသည်။")
                                .modifier(ProNoticeLayout())
                        } else if !selected {
                            Text("Use BYOK ဖွင့်လျှင် အသံနှင့် ရွေးချယ်ပို့သော စာကို \(provider) သို့ ပို့ရန် သဘောတူပါသည်။ သင့် Key မှ ကုန်ကျနိုင်ပြီး Zero Data Retention ကို အာမမခံပါ။")
                                .modifier(ProNoticeLayout())
                        }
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
            .scrollDismissesKeyboard(.immediately)
            .disabled(task != nil)
            .sheet(item: $picker, onDismiss: {
                if validModels && needsPolicyConsent { confirmPolicy = true }
            }) { $0 }
            .sheet(isPresented: $confirmPolicy, onDismiss: restoreModels) {
                ScrollView {
                    VStack(spacing: 16) {
                        Text("Change BYOK Settings?").font(.headline)
                        BYOKPolicyMessage(provider: provider)
                        Button("Save Changes") {
                            saveModels(acceptPolicy: true)
                            confirmPolicy = false
                        }.buttonStyle(.borderedProminent)
                        Button("Cancel", role: .cancel) { confirmPolicy = false }
                    }.padding(24)
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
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
                    base = saved.baseURL ?? ""
                    if showingSaved { invalidate() }
                    else { message = ProConnection.message(ProConnection.Failure.savedKey) }
                } else if hasSavedKey {
                    message = ProConnection.message(ProConnection.Failure.savedKey)
                }
            }
            .onDisappear {
                sampleTest.cancel()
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
                base = saved?.provider == name ? saved?.baseURL ?? "" : ""
                input = ""
                invalidate()
            })) {
                Section("Dedicated providers · via MBoard") {
                    ForEach(BYOKTest.providers.filter { $0 != CompatibleAPI.name }, id: \.self) { Text($0).tag($0) }
                }
                Section("Custom endpoint · direct connection") {
                    Text(CompatibleAPI.name).tag(CompatibleAPI.name)
                }
            }.accessibilityIdentifier("byokProvider")
            if custom {
                TextField("Base URL", text: Binding(get: { base }, set: { value in
                    guard base != value else { return }
                    base = value
                    input = ""
                    invalidate()
                }), axis: .vertical)
                .accessibilityIdentifier("compatibleURL")
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .keyboardType(.URL).privacySensitive().burmeseLineSpacing()
            }
            SecureField(existing.map { "API Key   ••••\($0.key.suffix(4))" } ?? "API Key",
                        text: Binding(get: { input }, set: { input = $0; invalidate() }))
                .accessibilityIdentifier("personalKey")
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .privacySensitive().focused($focused).submitLabel(.done)
                .onSubmit { focused = false }
            if custom {
                Toggle("Enter Model IDs Manually", isOn: Binding(get: { manual }, set: switchMode))
                    .disabled(!CompatibleAPI(profile).validCredentials)
                    .accessibilityIdentifier("manualModels")
            }
            if !showingSaved && !manual {
                if tested != nil {
                    Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    Text("Key နှင့် Model စာရင်းကိုသာ စစ်ထားပါသည်။ အသံနှင့် စာ ပို့သုံးရာတွင် အသုံးပြုခွင့်နှင့် လက်ကျန်ငွေ လိုနိုင်ပါသည်။")
                        .font(.footnote).modifier(ProNoticeLayout())
                } else {
                    Button {
                        focused = false
                        task = Task { await test() }
                    } label: {
                        HStack {
                            Text("Test Connection")
                            if task != nil { ProgressView() }
                        }
                    }.disabled(key.isEmpty || (custom && endpoint == nil)).accessibilityIdentifier("testConnection")
                }
            }
        } footer: {
            if custom {
                Text("ယုံကြည်စိတ်ချရသော Provider ကိုသာ အသုံးပြုပါ။ API Key ကို ဤဖုန်းတွင်သာ သိမ်းပြီး Provider သို့ တိုက်ရိုက်ပို့ပါသည်။ Provider ၏ မူဝါဒအရ အသံနှင့် စာကို သိမ်းထားနိုင်ပါသည်။")
                    .font(.footnote).modifier(ProNoticeLayout())
            } else {
                Text("API Key ကို ဤဖုန်းတွင်သာ သိမ်းပါသည်။ MBoard ဆာဗာမှတစ်ဆင့် \(provider) သို့ လုံခြုံစွာ ပို့ပြီး ဆာဗာတွင် မသိမ်းပါ။ \(policy)")
                    .font(.footnote).modifier(ProNoticeLayout())
            }
        }
    }

    private var modelChoices: some View {
        Section {
            modelRow("Voice Model", tested?.catalog?.voices ?? [], $voice)
            modelRow("Text Model", tested?.catalog?.writings ?? [], $writing)
            if adjustable {
                Toggle("Reasoning", isOn: Binding(get: { reasoning }, set: { on in
                    reasoning = on
                    guard showingSaved, validModels else { return }
                    saveModels()
                }))
                .disabled(!validModels)
                .accessibilityIdentifier("byokReasoning")
            }
        } footer: {
            if refreshing {
                ProgressView().controlSize(.small).accessibilityLabel("Refreshing models")
            } else if let options = tested?.catalog, !validModels {
                let missing = ProConnection.missingSelection(voice: !options.voices.contains(voice),
                                                             text: !options.writings.contains(writing))
                Text(ProConnection.message(missing, provider: provider)).modifier(ProNoticeLayout())
            } else if reasoningMode == "required" {
                Text("ဤ Text Model တွင် Reasoning ကို ပိတ်၍ မရပါ။").modifier(ProNoticeLayout())
            } else if adjustable {
                let note = "Reasoning ဖွင့်လျှင် ရလဒ်ပိုကောင်းနိုင်ပါသည်။ အချိန်ပိုကြာပြီး ကုန်ကျစရိတ် ပိုများနိုင်ပါသည်။"
                let minimum = reasoningMode == "minimum" ? " ပိတ်ထားလျှင် အနည်းဆုံးအဆင့်ဖြင့် သုံးပါမည်။" : ""
                Text(note + minimum).modifier(ProNoticeLayout())
            }
        }
    }

    private var manualFields: some View {
        Section {
            modelField("Text Model ID", $writing)
            modelField("Voice Model ID (optional)", $voice)
        } footer: {
            Text("Use exact IDs if your server has no model list. Leave Voice Model ID blank for offline dictation. Verify each remote model before saving.")
                .modifier(ProNoticeLayout())
            if (!writing.isEmpty && !CompatibleAPI(profile).validID(writing)) ||
                (!voice.isEmpty && !CompatibleAPI(profile).validID(voice)) {
                Text("Use up to 256 characters. Start with a letter or number and use only letters, numbers or . _ / : + -")
                    .foregroundStyle(.red).modifier(ProNoticeLayout())
            }
        }
    }

    private func modelField(_ title: String, _ value: Binding<String>) -> some View {
        TextField(title, text: Binding(get: { value.wrappedValue }, set: {
            sampleTest.cancel()
            value.wrappedValue = $0
        }), axis: .vertical)
        .textInputAutocapitalization(.never).autocorrectionDisabled()
        .keyboardType(.asciiCapable).privacySensitive().burmeseLineSpacing()
        .accessibilityIdentifier(title)
    }

    private func modelRow(_ title: String, _ options: [String], _ selection: Binding<String>) -> some View {
        Button {
            sampleTest.cancel()
            focused = false
            picker = BYOKModelList(id: title, options: options, selected: selection.wrappedValue) { id in
                guard selection.wrappedValue != id else { return }
                selection.wrappedValue = id
                if showingSaved && validModels && !needsPolicyConsent { saveModels() }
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
        if manual && voice == CompatibleAPI.offline { voice = "" }
        writing = existing?.writing ?? ""
        reasoning = existing?.reasoning == true
    }

    private var profile: ProProfile {
        ProProfile(provider: provider, key: key, voice: manual && voice.isEmpty ? CompatibleAPI.offline : voice,
                   writing: writing, providerPolicy: showingSaved ? existing?.providerPolicy : true,
                   reasoning: adjustable ? reasoning : nil,
                   baseURL: endpoint, manualModels: manual ? true : nil)
    }

    private func saveModels(acceptPolicy: Bool = false) {
        guard showingSaved, canSave, !needsPolicyConsent || acceptPolicy else { return }
        var profile = self.profile
        if acceptPolicy && needsPolicyConsent { profile.providerPolicy = true }
        do {
            try save(profile)
            saved = profile
            reasoning = profile.reasoning == true
            message = ""
        } catch {
            restoreModels()
            message = "Model ရွေးချယ်မှုကို ဤစက်တွင် သိမ်း၍ မရပါ။ ယခင်ရွေးချယ်မှုကို ပြန်ထားပါသည်။"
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
        switchMode(custom && showingSaved && existing?.manualModels == true)
    }

    private func switchMode(_ value: Bool) {
        sampleTest.cancel()
        cancelRefresh()
        manual = value
        tested = nil
        message = ""
        needsSettings = false
        if manual {
            voice = ""
            writing = ""
            if showingSaved { restoreModels() }
        } else if showingSaved { refreshSaved() }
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
        let candidate = BYOKTest(provider: provider, key: key, baseURL: endpoint)
        do {
            let reply = try await ProEnrollment.testConnection(candidate, saved: returning)
            try Task.checkCancellation()
            guard let options = reply.catalog, provider == candidate.provider, key == candidate.key, endpoint == candidate.baseURL else { return }
            if !returning {
                voice = (custom ? nil : existing?.voice) ?? options.voices.first ?? ""
                writing = (custom ? nil : existing?.writing) ?? options.writings.first ?? ""
                reasoning = false
            }
            tested = reply
            message = ""
        } catch {
            if !Task.isCancelled {
                let failure: Error = error as? ProConnection.Failure == .modelUnavailable
                    ? ProConnection.Failure.catalog : error
                message = ProConnection.message(failure, provider: provider)
            }
        }
    }

    @MainActor private func commit() async {
        defer { task = nil }
        guard canSave, !needsPolicyConsent else { return }
        let candidate = profile
        do {
            let reply: ProReply
            if manual {
                reply = try await CompatibleAPI(candidate).status(current: {})
            } else {
                guard let checked = tested, checked.quota != nil, checked.catalog?.provider == provider else { return }
                reply = checked
            }
            guard try await ProEnrollment.prepareDictation() else {
                needsSettings = true
                message = "မိုက်ခရိုဖုန်း အသုံးပြုခွင့် လိုအပ်ပါသည်။"
                return
            }
            try Task.checkCancellation()
            guard canSave else { return }
            try save(candidate)
            apply(candidate, reply)
        } catch {
            if !Task.isCancelled {
                message = "ဤစက်တွင် BYOK ဆက်တင်များကို သိမ်း၍ မရပါ။ စက်ကို လော့ခ်ဖွင့်ပြီး ပြန်စမ်းပါ။"
            }
        }
    }

    private func remove() {
        cancelRefresh()
        do {
            try save(nil)
            stop(true)
        } catch { message = "သိမ်းထားသော API Key ကို ဤစက်မှ ဖျက်၍ မရပါ။ စက်ကို လော့ခ်ဖွင့်ပြီး ပြန်စမ်းပါ။" }
    }
}

private struct BYOKPolicyMessage: View {
    let provider: String

    var body: some View {
        Text("ပြောင်းလဲမှုကို သိမ်းလျှင် \(provider) ၏ မူဝါဒအတိုင်း အသံနှင့် စာကို သိမ်းထားနိုင်ပါသည်။ Zero Data Retention ကို အာမမခံပါ။")
            .font(.body).modifier(ProNoticeLayout(style: .body))
            .accessibilityIdentifier("byokPolicyMessage")
    }
}

private struct CompatibleChecks: View {
    let profile: ProProfile
    let ready: Bool
    @ObservedObject var test: CompatibleTest
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Section {
            if profile.voice == CompatibleAPI.offline {
                Text("Dictation stays on device. Voice Instruction sends the transcript and draft for writing.")
                    .font(.footnote).modifier(ProNoticeLayout())
            } else {
                row(true)
            }
            row(false)
            if !test.result.isEmpty {
                Text(verbatim: test.result).font(.body).modifier(ProNoticeLayout(style: .body)).privacySensitive()
            }
            if !test.error.isEmpty {
                Text(verbatim: test.error).foregroundStyle(.red).modifier(ProNoticeLayout())
                if test.denied { Button("Open Settings") { openMBoardSystemSettings() } }
            }
            if test.busy { Button("Cancel Test", role: .cancel) { test.cancel() } }
        } header: {
            Text(profile.manualModels == true ? "Verify models · May use API credits" : "Optional tests · May use API credits")
        } footer: {
            Text("Test Voice sends one recorded phrase. Test Text sends a sample sentence. A successful test or keyboard request verifies that model for that task.")
                .modifier(ProNoticeLayout())
        }
        .onDisappear { test.cancel() }
        .onChange(of: phase) { value in if value == .background { test.cancel() } }
    }

    private func row(_ audio: Bool) -> some View {
        let check = CompatibleAPI(profile).check(audio)
        let status = check == .verified ? "Verified" : check == .incompatible ? "Incompatible" : "Untested"
        let stopping = audio && test.recording
        return Button {
            if stopping { test.finish = true }
            else { test.start(audio, profile: profile) }
        } label: {
            HStack {
                Text(stopping ? "Stop and Send" : audio ? "Test Voice" : "Test Text")
                Spacer()
                if test.busy && test.audio == audio {
                    if stopping { Label("Listening", systemImage: "mic.fill") }
                    else { ProgressView() }
                } else {
                    Label(status, systemImage: check == .verified ? "checkmark.circle.fill" :
                            check == .incompatible ? "exclamationmark.triangle.fill" : "circle")
                        .font(.footnote)
                        .foregroundStyle(check == .verified ? Color.green : check == .incompatible ? .orange : .secondary)
                }
            }
        }
        .disabled(!ready || (test.busy && !stopping))
        .accessibilityIdentifier(audio ? "testCompatibleVoice" : "testCompatibleText")
    }
}

@MainActor
private final class CompatibleTest: ObservableObject {
    @Published private(set) var busy = false
    @Published private(set) var recording = false
    @Published private(set) var result = ""
    @Published private(set) var error = ""
    private(set) var denied = false
    private(set) var audio = false
    var finish = false
    private var job: Task<Void, Never>?
    private var recorder: AVAudioEngine?

    func cancel() {
        job?.cancel()
        stop()
        busy = false
        result = ""
        error = ""
    }

    func start(_ audio: Bool, profile: ProProfile) {
        guard !busy else { return }
        self.audio = audio
        busy = true
        finish = false
        denied = false
        result = ""
        error = ""
        job = Task {
            defer { if !Task.isCancelled { busy = false } }
            do {
                let request: ProRequest
                if audio {
                    guard let pcm = try await record() else { return }
                    request = ProRequest(op: "dictate", audio: pcm)
                } else {
                    request = ProRequest(op: "style", draft: CompatibleAPI.sample, style: "Proofread")
                }
                try Task.checkCancellation()
                let api: CompatibleAPI
                #if DEBUG && targetEnvironment(simulator)
                if ProcessInfo.processInfo.arguments.contains("-TestBYOKSetup") {
                    api = CompatibleAPI(profile) { _ in
                        guard !audio, profile.baseURL == "https://example.invalid/v1", profile.key == "sample" else {
                            throw ProConnection.Failure.unavailable
                        }
                        return (200, Data(#"{"choices":[{"finish_reason":"stop","message":{"content":"မင်္ဂလာပါ။\nကောင်းမွန်ခြင်းများနှင့် ပြည့်စုံပါစေ။"}}]}"#.utf8))
                    }
                } else { api = CompatibleAPI(profile) }
                #else
                api = CompatibleAPI(profile)
                #endif
                let reply = try await api.perform(request, test: true)
                try Task.checkCancellation()
                guard let text = reply.text else { throw SpeechProblem.noTranscript }
                result = text
            } catch {
                guard !Task.isCancelled else { return }
                if error is CompatibleAPI.VoiceUnavailable { self.error = "This model rejected transcription. Choose another voice model." }
                else if let problem = error as? SpeechProblem { self.error = problem.message }
                else if let problem = error as? ProConnection.Failure { self.error = ProConnection.message(problem, provider: profile.provider) }
                else { self.error = "Test failed. Check the server and try again." }
            }
        }
    }

    private func stop() {
        guard let recorder else { return }
        self.recorder = nil
        recorder.stop()
        recorder.inputNode.removeTap(onBus: 0)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        recording = false
    }

    private func record() async throws -> Data? {
        let session = AVAudioSession.sharedInstance()
        let allowed = await withCheckedContinuation { continuation in
            session.requestRecordPermission { continuation.resume(returning: $0) }
        }
        try Task.checkCancellation()
        guard allowed else {
            denied = true
            error = "Allow microphone access to test voice."
            return nil
        }
        guard UIApplication.shared.applicationState == .active, RecordingSession.shared.phase == .ready,
              !KeyboardDictation.shared.active, !KeyboardDictation.shared.starting,
              DictationBridge.shared?.microphoneInUse() != true else { throw SpeechProblem("Microphone unavailable.") }
        try session.setCategory(.record, mode: .measurement)
        try session.setActive(true)
        let engine = AVAudioEngine()
        let node = engine.inputNode
        let format = node.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            try? session.setActive(false)
            throw SpeechProblem("Microphone unavailable.")
        }
        let capture = SpeechCapture(rate: format.sampleRate)
        node.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in _ = capture.append(buffer) }
        recorder = engine
        defer { if recorder === engine { stop() } }
        try engine.start()
        recording = true
        let deadline = ContinuousClock.now + .seconds(21)
        while !finish && !capture.reachedEndpoint && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(80))
            guard engine.isRunning else { throw SpeechProblem("Recording interrupted.") }
        }
        try Task.checkCancellation()
        guard let clip = capture.finish() else { throw SpeechProblem.insufficientSpeech }
        let samples = try clip.modelInput().withUnsafeBytes { $0.bindMemory(to: Float.self).map { Int16(clamping: Int($0 * 32768)) } }
        return samples.withUnsafeBytes { Data($0) }
    }
}
