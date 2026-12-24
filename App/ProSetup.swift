import AVFoundation
import CryptoKit
import DeviceCheck
import SwiftUI

enum ProEnrollment {
    static func activate(_ code: String) async throws -> ProReply {
        let point = try ProConnection.publicKey()
        var request = ProConnection.Registration(op: "challenge", publicKey: point, code: code)
        let reply = try await ProConnection.register(request)
        guard let token = reply.challenge, let needsProof = reply.attest, token.utf8.count == 64 else {
            throw ProConnection.Failure.unavailable
        }
        request.op = "activate"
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
        if args.contains("-CheckProEnrollment") {
            Task {
                let file = folder.appendingPathComponent("pro-test-code")
                defer { try? FileManager.default.removeItem(at: file) }
                let result: String
                do {
                    let code = try String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
                    let reply = try await activate(code)
                    result = reply.configured == true ? "ready" : "unavailable"
                } catch { result = ProConnection.message(error) }
                try? Data("\(Date()) \(result)".utf8).write(to: folder.appendingPathComponent("pro-check"), options: .atomic)
            }
        }
    }
    #endif
}

final class ProSetupController: UIHostingController<ProSetup>, UIGestureRecognizerDelegate {
    override func viewDidLoad() {
        super.viewDidLoad()
        let outside = UITapGestureRecognizer(target: self, action: #selector(dismissCodeKeyboard))
        outside.cancelsTouchesInView = false
        outside.delegate = self
        view.addGestureRecognizer(outside)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var hit = touch.view
        while let current = hit {
            if current is UITextField { return false }
            hit = current.superview
        }
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }

    @objc private func dismissCodeKeyboard() { view.endEditing(true) }
}

struct ProSetup: View {
    @State private var enabled = ProConnection.enabled
    @State private var code = ""
    @State private var busy = false
    @State private var message = ""
    @State private var needsSettings = false
    @State private var task: Task<Void, Never>?
    @State private var voice = UserDefaults.standard.string(forKey: "pro.voice") ?? "Scribe v3"
    @State private var text = UserDefaults.standard.string(forKey: "pro.text") ?? "DeepSeek V4.1 Flash"

    private func notice(_ symbol: String, _ title: String) -> some View {
        Label {
            Text(title).lineSpacing(5).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol).foregroundStyle(.secondary)
        }.padding(.vertical, 3)
    }

    var body: some View {
        Form {
            Section {
                notice("globe", "အင်တာနက်အဆက်အသွယ် လိုအပ်ပါသည်။")
                notice("arrow.up.circle", "Pro အတွက် အသံနှင့် ရွေးထားသည့် စာသားကို ပေးပို့ပါသည်။")
                notice("lock.shield", "အသံနှင့် စာသားများကို MBoard Pro Server တွင် သိမ်းဆည်းမှတ်တမ်းတင်ခြင်း မပြုပါ။")
                notice("checkmark.shield", "ZDR (Zero Data Retention) ပေါ်လစီရှိသော Provider နှင့် Model များကိုသာ အသုံးပြုပါသည်။")
            }
            Section {
                LabeledContent("Voice Model", value: voice)
                LabeledContent("Text Model", value: text)
            }
            Section {
                if enabled {
                    Label("MBoard Pro", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    Button("Disable MBoard Pro", role: .destructive) {
                        task?.cancel()
                        ProConnection.enabled = false
                        enabled = false
                        message = ""
                    }
                } else {
                    TextField("Access Code", text: $code)
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                        .submitLabel(.done).accessibilityIdentifier("proCode")
                        .disabled(busy).onChange(of: code) { _ in message = "" }
                    Button {
                        busy = true
                        message = ""
                        needsSettings = false
                        task = Task { await enable() }
                    } label: {
                        HStack {
                            Text("Enable MBoard Pro")
                            if busy { Spacer(); ProgressView() }
                        }
                    }
                    .accessibilityIdentifier("enablePro")
                    .disabled(busy || code.trimmingCharacters(in: .whitespacesAndNewlines).count < 6)
                }
                if needsSettings { Button("Open Settings") { openMBoardSystemSettings() } }
            } footer: {
                if !message.isEmpty { Text(message).lineSpacing(5).accessibilityIdentifier("proMessage") }
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { task?.cancel() }
        .task {
            guard enabled else { return }
            do { updateModels(try await ProConnection.call(.init(op: "status"))) }
            catch {
                guard !Task.isCancelled, enabled else { return }
                enabled = ProConnection.enabled
                message = ProConnection.message(error)
            }
        }
    }

    private func updateModels(_ reply: ProReply) {
        guard let asr = reply.asr, let model = reply.model else { return }
        voice = asr == "elevenlabs/scribe-v3" ? "Scribe v3" : asr
        text = model == "deepseek/deepseek-v4.1-flash-1214" ? "DeepSeek V4.1 Flash" : model
        UserDefaults.standard.set(voice, forKey: "pro.voice")
        UserDefaults.standard.set(text, forKey: "pro.text")
    }

    @MainActor private func enable() async {
        defer { busy = false }
        do {
            let reply = try await ProEnrollment.activate(code.trimmingCharacters(in: .whitespacesAndNewlines))
            guard reply.configured == true else { throw ProConnection.Failure.unavailable }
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
            code = ""
        } catch {
            if !Task.isCancelled { message = ProConnection.message(error) }
        }
    }
}
