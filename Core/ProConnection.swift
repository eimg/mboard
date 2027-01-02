import CoreFoundation
import Foundation

struct ProQuota: Decodable {
    let percent: Int?
    let shared: Bool?
    let resetAt, effectiveResetAt: TimeInterval?
    let limit, limit_remaining, effective_budget: Double?
    let limit_reset: String?

    struct Display: Equatable {
        var balance: String
        var reset = ""
        var warning = ""
        var fraction: Double?
        var exhausted = false
        var unknown = false
    }

    func display(personal: Bool) -> Display {
        func resetTime(_ seconds: TimeInterval) -> String {
            let time = DateFormatter.localizedString(from: Date(timeIntervalSince1970: seconds),
                                                     dateStyle: .short, timeStyle: .short)
            return "\(time) ပြန်စမည်။"
        }
        var result = Display(balance: "လက်ကျန် မသိရသေးပါ။", unknown: true)
        if !personal {
            if let percent, (0...100).contains(percent) {
                result.balance = "ယနေ့ လက်ကျန် \(percent)%"
                result.unknown = false
                result.exhausted = percent == 0
                result.fraction = Double(percent) / 100
            }
            if let resetAt, resetAt > 0 { result.reset = resetTime(resetAt) }
            if shared == true { result.warning = "ဝန်ဆောင်မှု ကန့်သတ်ချက် ပြည့်ပါပြီ။" }
            return result
        }
        func usd(_ amount: Double) -> String {
            amount > 0 && amount < 0.01 ? "< $0.01" : String(format: "$%.2f", locale: Locale(identifier: "en_US_POSIX"), amount)
        }
        // A provider budget can constrain a key that still has credit of its own.
        let key = limit_remaining.flatMap { $0 >= 0 ? $0 : nil }
        let budget = effective_budget.flatMap { $0 >= 0 ? $0 : nil }
        guard let available = [key, budget].compactMap({ $0 }).min() else { return result }
        result.balance = "လက်ကျန် " + usd(available)
        result.unknown = false
        result.exhausted = available == 0
        if let limit, limit > 0, key != nil { result.fraction = min(1, available / limit) }

        // Only show a reset for the balance that determines available credit.
        if available == budget, let effectiveResetAt, effectiveResetAt > 0 {
            result.reset = resetTime(effectiveResetAt)
        } else if available == key, let limit_reset {
            let intervals = ["daily": "နေ့စဉ်", "weekly": "အပတ်စဉ်", "monthly": "လစဉ်"]
            if let interval = intervals[limit_reset] { result.reset = "\(interval) ပြန်စမည်။" }
        }
        return result
    }
}

struct BYOKTest: Encodable {
    static let providers = ["OpenRouter", "Hugging Face", "OpenAI", "Google Gemini", "OpenAI Compatible"]
    let op = "testKey"
    let providerPolicy = true
    let provider, key: String
    var baseURL: String? = nil
}

struct ProProfile: Codable {
    let provider, key, voice, writing: String
    // Absent on previously saved zero-retention OpenRouter profiles.
    var providerPolicy: Bool? = nil
    // Absent for older Keychain records and servers without adjustable models.
    var reasoning: Bool? = nil
    var baseURL: String? = nil
    var manualModels: Bool? = nil
}

struct PersonalEnvelope<Request: Encodable>: Encodable {
    let op = "personal"
    let personal: ProProfile
    let request: Request
}

struct ProSwitches {
    let suite: UserDefaults?

    // A request from an earlier activation must not affect a replacement key,
    // even when both sessions use BYOK and the switch is already back on.
    var session: Int {
        // A missing counter predates session tracking. A damaged counter must
        // never be coerced to the identifier of a pending request.
        guard let raw = suite?.object(forKey: "pro.session") else { return 0 }
        guard let value = raw as? NSNumber, CFGetTypeID(value) == CFNumberGetTypeID(),
              !["f", "d"].contains(String(cString: value.objCType)) else { return .min }
        return Int(exactly: value) ?? .min
    }

    func invalidateSession() {
        let current = session
        // A profile edit can repair the counter without authorizing uploads.
        if current == .min { enabled = false }
        suite?.set(current == .max ? Int.min + 1 : current + 1, forKey: "pro.session")
    }

    // UserDefaults.bool also accepts numbers and strings. Only an explicit
    // Boolean can authorize uploads or restore invitation billing.
    private func optedIn(_ key: String) -> Bool {
        guard let value = suite?.object(forKey: key) as? NSNumber,
              CFGetTypeID(value) == CFBooleanGetTypeID() else { return false }
        return value.boolValue
    }

    // An invitation can stay enrolled while switched off. Only remember an
    // active switch on entry, never overwrite it when replacing a BYOK key.
    var resumeInvitation: Bool {
        personal && enabled && optedIn("pro.resumeInvitation")
    }

    var personal: Bool {
        get { suite?.object(forKey: "pro.personal") != nil }
        nonmutating set {
            if newValue && !personal {
                suite?.set(enabled, forKey: "pro.resumeInvitation")
            } else if !newValue {
                suite?.removeObject(forKey: "pro.resumeInvitation")
            }
            // Keep the legacy switch off in Personal mode, including across a downgrade.
            suite?.set(false, forKey: "pro.enabled.v1")
            suite?.set(newValue ? "off" : nil, forKey: "pro.personal")
        }
    }

    var enabled: Bool {
        get {
            guard session != .min else { return false }
            if let state = suite?.object(forKey: "pro.personal") { return state as? String == "on" }
            return optedIn("pro.enabled.v1")
        }
        nonmutating set {
            if newValue { invalidateSession() }
            if personal { suite?.set(newValue ? "on" : "off", forKey: "pro.personal") }
            else { suite?.set(newValue, forKey: "pro.enabled.v1") }
        }
    }
}

enum WritingTool: String, CaseIterable {
    case reply, refine, translate
    static let limit = 300

    // Bound the request separately so a Myanmar stack counts once in the editor.
    static let maxScalars = 3_000
    static func count(_ text: String) -> Int? {
        guard text.utf8.count <= maxScalars * 4, text.unicodeScalars.count <= maxScalars,
              !text.utf8.contains(0) else { return nil }
        return TranslationDraft.writtenCount(text, limit: maxScalars, byteLimit: maxScalars * 4)
    }

    static func valid(_ text: String) -> Bool { (count(text) ?? Int.max) <= limit }
}

// Only the app writes these files. Read just the requested tool at submission time.
struct WritingPreferences {
    enum Failure: Error { case invalid }
    var root = KeyboardPreferences.sharedContainer

    private func directory() throws -> URL {
        guard let root else { throw CocoaError(.fileNoSuchFile) }
        return root.appendingPathComponent("WritingPreferences", isDirectory: true)
    }

    func read(_ tool: WritingTool) -> String? {
        guard let file = try? directory().appendingPathComponent(tool.rawValue),
              let data = try? Data(contentsOf: file, options: .mappedIfSafe),
              data.count <= WritingTool.maxScalars * 4, let value = String(data: data, encoding: .utf8),
              WritingTool.valid(value), value.contains(where: { !$0.isWhitespace }) else { return nil }
        return value
    }

    // Stage the complete form before replacing the directory. The keyboard still
    // reads the same per-tool files, including those saved by earlier versions.
    func save(_ drafts: [WritingTool: String]) throws {
        guard drafts.values.allSatisfy(WritingTool.valid) else { throw Failure.invalid }
        let entries = drafts.filter { !$0.value.allSatisfy(\.isWhitespace) }
        guard !entries.isEmpty else { return try reset() }
        let files = FileManager.default
        let folder = try directory()
        var staging = folder.deletingLastPathComponent().appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: staging) }
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try staging.setResourceValues(values)
        for (tool, text) in entries {
            let file = staging.appendingPathComponent(tool.rawValue)
            #if os(iOS)
            try Data(text.utf8).write(to: file, options: .completeFileProtection)
            #else
            try Data(text.utf8).write(to: file)
            #endif
        }
        if files.fileExists(atPath: folder.path) {
            _ = try files.replaceItemAt(folder, withItemAt: staging, options: .usingNewMetadataOnly)
        } else {
            try files.moveItem(at: staging, to: folder)
        }
    }

    func reset() throws { try remove(directory()) }

    private func remove(_ url: URL) throws {
        do { try FileManager.default.removeItem(at: url) }
        catch CocoaError.fileNoSuchFile { }
    }
}

// A process-local UTC reference. ContinuousClock advances through sleep and
// ignores edits to the phone's date, time zone or automatic time settings.
@available(macOS 13, *)
final class ProSigningClock: @unchecked Sendable {
    private let lock = NSLock()
    private var sample: (seconds: Int64, received: ContinuousClock.Instant)?

    func time(at now: ContinuousClock.Instant = .now) -> Int64? {
        lock.lock()
        defer { lock.unlock() }
        guard let sample else { return nil }
        let age = sample.received.duration(to: now)
        guard age >= .zero, age < .seconds(21_600) else { return nil }
        return sample.seconds + age.components.seconds
    }

    // Only accept the standard HTTP Date from our non-redirecting HTTPS session.
    @discardableResult
    func observe(_ date: String?, started: ContinuousClock.Instant,
                 received: ContinuousClock.Instant = .now) -> Int64? {
        guard let date, date.utf8.count == 29, started <= received,
              started.duration(to: received) <= .seconds(120) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        guard let instant = formatter.date(from: date), formatter.string(from: instant) == date,
              instant.timeIntervalSince1970 > 0 else { return nil }
        let seconds = Int64(instant.timeIntervalSince1970)
        lock.lock()
        defer { lock.unlock() }
        if let sample, sample.received > received { return nil }
        sample = (seconds, received)
        return seconds
    }

    static func clockRejected(status: Int?, stamp: Int64, server: Int64?) -> Bool {
        guard status == 401, let server else { return false }
        return abs(server - stamp) > 600
    }
}

#if os(iOS)
import CryptoKit
import Security

struct ProRequest: Encodable {
    var op: String
    var audio: Data? = nil
    var draft: String? = nil
    var style: String? = nil
    var preference: String? = nil
    var cloud: Bool? = nil
}

struct ProReply: Decodable {
    struct Catalog: Decodable {
        struct ZDR: Decodable {
            let voices, writings: Set<String>
        }
        let provider: String
        let voices, writings: [String]
        var reasoning: [String: String]? = nil
        var zdr: ZDR? = nil
    }
    var provider: String?
    var catalog: Catalog?
    var quota: ProQuota?
    var text, raw, message, asr, model: String?
    var replies: [String]?
    var configured: Bool?
    var challenge: String?
    var registered: Bool?
    var attest: Bool?
    var speechMS, writingMS: Int?
}

final class VoiceTransport: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum ProConnection {
    static let maximumScalars = 10_000
    static let phraseSeconds = 60
    static let defaultHost = "mboard-pro.eimaung.com"
    enum Failure: Error, CaseIterable {
        case voiceModel, textModel, bothModels, noVoice, noText
        case noModels, voiceRequest, textRequest, catalog, providerAccess
        case providerQuota, providerBusy, registrationRetry, credential, savedKey
        case modelUnavailable, rejectedKey, byokRegistration, enrollment, suspended
        case verification, inviteRequired, invalidCode, inviteVerification, busy
        case limited, unavailable, unsupported, voiceOutput, textOutput

        // Only pair known hints with their original status. Never display server text.
        static func detail(_ status: Int?, _ reason: String?) -> Failure? {
            switch (status, reason) {
            case (406, "voice_model"): return .voiceModel
            case (406, "text_model"): return .textModel
            case (406, "models"): return .bothModels
            case (406, "no_voice"): return .noVoice
            case (406, "no_text"): return .noText
            case (406, "no_models"): return .noModels
            case (406, "voice_request"): return .voiceRequest
            case (406, "text_request"): return .textRequest
            case (406, "catalog"): return .catalog
            case (424, "provider_access"): return .providerAccess
            case (402, "provider_quota"): return .providerQuota
            case (503, "provider_busy"): return .providerBusy
            case (503, "voice_output"): return .voiceOutput
            case (503, "text_output"): return .textOutput
            case (403, "retry_registration"), (422, "retry_registration"): return .registrationRetry
            default: return nil
            }
        }

        var compact: String {
            switch self {
            case .voiceModel: return "Voice Model ပြောင်းပါ"
            case .textModel: return "Text Model ပြောင်းပါ"
            case .bothModels: return "BYOK Model ပြောင်းပါ"
            case .noVoice: return "Voice Model မရှိပါ"
            case .noText: return "Text Model မရှိပါ"
            case .noModels: return "BYOK Model မရှိပါ"
            case .voiceRequest: return "Voice Model စစ်ပါ"
            case .textRequest: return "Text Model စစ်ပါ"
            case .catalog: return "BYOK ပြန်စစ်ပါ"
            case .providerAccess: return "Key ခွင့်ပြုချက် စစ်ပါ"
            case .providerQuota: return "BYOK လက်ကျန် စစ်ပါ"
            case .providerBusy: return "ခဏနေမှ ပြန်စမ်းပါ"
            case .voiceOutput: return "Voice Model ပြန်စမ်းပါ"
            case .textOutput: return "Text Model ပြန်စမ်းပါ"
            case .registrationRetry: return "Pro ပြန်ဖွင့်ပါ"
            case .credential: return "BYOK ပြန်စစ်ပါ"
            case .savedKey: return "BYOK Key ပြန်ထည့်ပါ"
            case .modelUnavailable: return "BYOK Model စစ်ပါ"
            case .rejectedKey: return "API Key စစ်ပါ"
            case .byokRegistration: return "BYOK ပြန်ချိတ်ပါ"
            case .enrollment: return "Pro ပြန်ဖွင့်ပါ"
            case .suspended: return "Pro ရပ်ဆိုင်းထားသည်"
            case .verification: return "Pro ပြန်စစ်ပါ"
            case .inviteRequired: return "Invite Code လိုသည်"
            case .invalidCode: return "Invite Code စစ်ပါ"
            case .inviteVerification: return "Pro ပြန်စစ်ပါ"
            case .busy: return "ခဏနေမှ ပြန်စမ်းပါ"
            case .limited: return "Pro Limit ပြည့်ပြီ"
            case .unavailable: return "Pro ပြန်စမ်းပါ"
            case .unsupported: return "Pro အကူအညီ တောင်းပါ"
            }
        }

        func explanation(provider: String) -> String {
            switch self {
            case .voiceModel: return "BYOK တွင် ရွေးထားသော Voice Model ကို \(provider) မှာ မရနိုင်တော့ပါ။ အခြား Voice Model ရွေးပါ။"
            case .textModel: return "BYOK တွင် ရွေးထားသော Text Model ကို \(provider) မှာ မရနိုင်တော့ပါ။ အခြား Text Model ရွေးပါ။"
            case .bothModels: return "\(provider) တွင် ယခင် Model နှစ်ခုလုံး မရနိုင်တော့ပါ။ BYOK တွင် Voice Model နှင့် Text Model အသစ် ပြန်ရွေးပါ။"
            case .noVoice: return "ဤ Key ဖြင့် \(provider) တွင် MBoard သုံးနိုင်သော Voice Model မတွေ့ပါ။ အသံမှ စာပြောင်းခွင့်ရှိသော Key သို့မဟုတ် အခြား Provider ကို သုံးပါ။"
            case .noText: return "ဤ Key ဖြင့် \(provider) တွင် MBoard သုံးနိုင်သော Text Model မတွေ့ပါ။ စာရေးခွင့်ရှိသော Key သို့မဟုတ် အခြား Provider ကို သုံးပါ။"
            case .noModels: return "\(provider) တွင် MBoard သုံးနိုင်သော Model မတွေ့ပါ။ Key ၏ Model အသုံးပြုခွင့်ကို စစ်ပါ သို့မဟုတ် အခြား Provider ရွေးပါ။"
            case .voiceRequest: return "\(provider) က အသံမှ စာပြောင်းရန် တောင်းဆိုမှုကို လက်မခံပါ။ BYOK တွင် Voice Model ပြောင်းပြီး ပြန်စမ်းပါ။"
            case .textRequest: return "\(provider) က စာရေးရန် တောင်းဆိုမှုကို လက်မခံပါ။ BYOK တွင် Text Model ပြောင်းပြီး ပြန်စမ်းပါ။"
            case .catalog: return "\(provider) ထံမှ Model စာရင်း မရသေးပါ။ ခဏစောင့်ပြီး ထပ်စစ်ပါ။"
            case .providerAccess: return "\(provider) က အသုံးပြုခွင့် မပေးပါ။ Provider အကောင့်တွင် API Key ၏ ခွင့်ပြုချက်နှင့် Model အသုံးပြုခွင့်ကို စစ်ပါ။"
            case .providerQuota: return "\(provider) ၏ အသုံးပြုခွင့် ကန့်သတ်ချက် ပြည့်သွားပါပြီ။ Provider အကောင့်တွင် လက်ကျန်ငွေနှင့် Usage Limit ကို စစ်ပါ။"
            case .providerBusy: return "\(provider) သို့ အချိန်တိုအတွင်း တောင်းဆိုမှု များနေပါသည်။ ခဏစောင့်ပြီး ပြန်စမ်းပါ။"
            case .voiceOutput: return "\(provider) ၏ Voice Model ထံမှ သုံးနိုင်သော ရလဒ် မရပါ။ ပြန်စမ်းပါ သို့မဟုတ် အခြား Voice Model ရွေးပါ။"
            case .textOutput: return "\(provider) ၏ Text Model ထံမှ သုံးနိုင်သော ရလဒ် မရပါ။ ပြန်စမ်းပါ သို့မဟုတ် အခြား Text Model ရွေးပါ။"
            case .registrationRetry: return "စက်အတည်ပြုမှုကို အစမှ ပြန်လုပ်ရန် လိုပါသည်။ ခဏစောင့်ပြီး Pro ကို ပြန်ဖွင့်ပါ။"
            case .credential: return "BYOK တွင် Provider၊ API Key နှင့် Model ရွေးချယ်မှုကို ပြန်စစ်ပါ။"
            case .savedKey: return "ဤစက်တွင် သိမ်းထားသော API Key ကို ဖတ်၍ မရပါ။ စက်ကို လော့ခ်ဖွင့်ပြီး ပြန်စမ်းပါ။ မရသေးလျှင် BYOK တွင် Key ပြန်ထည့်ပါ။"
            case .modelUnavailable: return "\(provider) တွင် ရွေးထားသော Model ကို သုံး၍ မရပါ။ BYOK တွင် Voice Model နှင့် Text Model ကို ပြန်စစ်ပါ။"
            case .rejectedKey: return "\(provider) က API Key ကို လက်မခံပါ။ Provider မှန်မမှန် စစ်ပြီး အသုံးပြုခွင့်ရှိသော Key ကို ပြန်ထည့်ပါ။"
            case .byokRegistration: return "MBoard တွင် ဤစက်ကို မှတ်ပုံတင်၍ မရသေးပါ။ API Key ကို မစစ်ရသေးပါ။ အင်တာနက် စစ်ပြီး ပြန်စမ်းပါ။"
            case .enrollment: return "ဤစက်အတွက် Pro ကို ထပ်မံဖွင့်ရန် လိုပါသည်။ MBoard တွင် Pro ကို ပြန်ဖွင့်ပါ။"
            case .suspended: return "ဤစက်၏ Pro အသုံးပြုခွင့်ကို ရပ်ဆိုင်းထားပါသည်။ အကူအညီအတွက် MBoard ကို ဆက်သွယ်ပါ။"
            case .verification: return "ဤစက်၏ Pro မှတ်ပုံတင်မှုကို အတည်မပြုနိုင်ပါ။ စက်၏ နေ့စွဲနှင့် အချိန် မှန်မမှန် စစ်ပြီး ပြန်စမ်းပါ။"
            case .inviteRequired: return "လောလောဆယ် Pro ကို အလိုအလျောက် ဖွင့်၍ မရပါ။ Invite Code ထည့်ပါ သို့မဟုတ် Request Invite Code ကို နှိပ်ပါ။"
            case .invalidCode: return "Invite Code ကို အတည်မပြုနိုင်ပါ။ စာလုံးများကို ပြန်စစ်ပါ။ လိုအပ်လျှင် Code အသစ် တောင်းပါ။"
            case .inviteVerification: return "Invite Code နှင့် ဤစက်ကို အတည်မပြုနိုင်ပါ။ Code ကို စစ်ပြီး ပြန်စမ်းပါ။ မရသေးလျှင် MBoard ထံ အကူအညီ တောင်းပါ။"
            case .busy: return "Pro ဝန်ဆောင်မှု လောလောဆယ် မအားသေးပါ။ ခဏစောင့်ပြီး ပြန်စမ်းပါ။"
            case .limited: return "Pro အသုံးပြုခွင့် ကန့်သတ်ချက် ပြည့်သွားပါပြီ။ လက်ကျန်နှင့် ပြန်သုံးနိုင်မည့်အချိန်ကို Pro တွင် စစ်ပါ။"
            case .unavailable: return "MBoard Pro နှင့် ချိတ်ဆက်၍ မရသေးပါ။ အင်တာနက် စစ်ပြီး ပြန်စမ်းပါ။"
            case .unsupported: return "ဤစက်ကို အတည်မပြုနိုင်ပါ။ MBoard ထံမှ စက်အတည်ပြုရန် မလိုသော Invite Code တောင်းပါ။"
            }
        }
    }

    static func permitsRetry(_ error: Error) -> Bool {
        switch error as? Failure {
        case .busy, .providerBusy, .voiceOutput, .textOutput: return true
        default: return false
        }
    }

    static func permitsSpeechRecovery(_ error: Error) -> Bool {
        if error is CompatibleAPI.VoiceUnavailable { return true }
        if let network = error as? URLError { return network.code != .cancelled }
        return error as? Failure == .unavailable || permitsRetry(error)
    }

    static func missingSelection(voice: Bool, text: Bool) -> Failure {
        voice && text ? .bothModels : voice ? .voiceModel : .textModel
    }

    static func keyboardMessage(_ error: Error) -> String {
        if error is CompatibleAPI.VoiceUnavailable { return "BYOK Voice Model စစ်ပါ" }
        if error is URLError { return "အင်တာနက် စစ်ပါ" }
        return ((error as? Failure) ?? .unavailable).compact
    }

    static func message(_ error: Error, provider: String = "") -> String {
        if error is URLError { return "MBoard ကို ဆက်သွယ်၍ မရပါ။ အင်တာနက် စစ်ပြီး ပြန်စမ်းပါ။" }
        return ((error as? Failure) ?? .unavailable).explanation(
            provider: BYOKTest.providers.contains(provider) ? provider : "Provider")
    }

    private static let switches = ProSwitches(suite: UserDefaults(suiteName: "group.com.eimg.mboard"))
    static var sessionID: Int { switches.session }
    static var localVoice: Bool { personal && switches.suite?.bool(forKey: "pro.localVoice") == true }
    static var resumeInvitation: Bool { switches.resumeInvitation }
    static var personal: Bool {
        get { switches.personal }
        set { switches.personal = newValue }
    }

    private static var credentialQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrAccessGroup as String: "group.com.eimg.mboard",
         kSecAttrService as String: "com.eimg.mboard.pro.personal.v1",
         kSecAttrAccount as String: "profile"]
    }

    static var hasSavedKey: Bool {
        SecItemCopyMatching(credentialQuery as CFDictionary, nil) != errSecItemNotFound
    }

    static func profile() throws -> ProProfile {
        var query = credentialQuery
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let profile = try? JSONDecoder().decode(ProProfile.self, from: data) else { throw Failure.savedKey }
        return profile
    }

    static func save(_ profile: ProProfile?) throws {
        let query = credentialQuery as CFDictionary
        guard let profile else {
            let status = SecItemDelete(query)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure.unavailable }
            switches.suite?.removeObject(forKey: "pro.localVoice")
            return
        }
        let fields: [String: Any] = [
            kSecValueData as String: try encoded(profile),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let result = SecItemUpdate(query, fields as CFDictionary)
        if result == errSecItemNotFound {
            let entry = credentialQuery.merging(fields) { _, new in new }
            guard SecItemAdd(entry as CFDictionary, nil) == errSecSuccess else { throw Failure.unavailable }
        } else if result != errSecSuccess { throw Failure.unavailable }
        switches.suite?.set(profile.provider == CompatibleAPI.name && profile.voice == CompatibleAPI.offline, forKey: "pro.localVoice")
        if personal { switches.invalidateSession() }
    }

    static var enabled: Bool {
        get {
            #if DEBUG && targetEnvironment(simulator) && MBOARD_DICTATION_SAMPLE
            // Exercise the marked toolbar without enrolling or changing the Pro switch.
            if let folder = KeyboardPreferences.sharedContainer,
               FileManager.default.fileExists(atPath: folder.appendingPathComponent("pro-toolbar-test").path) { return true }
            #endif
            return switches.enabled
        }
        set { switches.enabled = newValue }
    }

    #if targetEnvironment(simulator)
    private static let simulationKey = P256.Signing.PrivateKey()
    private static func signingKey(create: Bool = false) throws -> P256.Signing.PrivateKey { simulationKey }
    #else
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrAccessGroup as String: "group.com.eimg.mboard",
         kSecAttrService as String: "com.eimg.mboard.pro.signing.v1",
         kSecAttrAccount as String: "voice"]
    }

    private static func signingKey(create: Bool = false) throws -> SecureEnclave.P256.Signing.PrivateKey {
        var search = query
        search[kSecReturnData as String] = true
        var item: CFTypeRef?
        let result = SecItemCopyMatching(search as CFDictionary, &item)
        if result == errSecSuccess, let bytes = item as? Data {
            return try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: bytes)
        }
        guard result == errSecItemNotFound else { throw Failure.unavailable }
        guard create else { throw Failure.enrollment }
        guard SecureEnclave.isAvailable,
              let policy = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                                                            [.privateKeyUsage], nil) else { throw Failure.unavailable }
        let key = try SecureEnclave.P256.Signing.PrivateKey(accessControl: policy)
        var entry = query
        entry[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        entry[kSecValueData as String] = key.dataRepresentation
        guard SecItemAdd(entry as CFDictionary, nil) == errSecSuccess else { throw Failure.unavailable }
        return key
    }

    #endif

    static func publicKey() throws -> Data {
        try signingKey(create: true).publicKey.x963Representation
    }

    struct Registration: Encodable {
        var op: String
        let publicKey: Data
        let code: String?
        var challenge: String?
        var keyID: String?
        var proof: Data?

        func activationChallenge(_ reply: ProReply) throws -> (token: String, needsProof: Bool) {
            guard let token = reply.challenge, token.utf8.count == 64, let needsProof = reply.attest else {
                throw Failure.unavailable
            }
            // Never start App Attest for BYOK, even when talking to an older server.
            if op == "personalChallenge" && needsProof { throw Failure.byokRegistration }
            return (token, needsProof)
        }
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.allowsCellularAccess = true
        config.timeoutIntervalForResource = 110
        return URLSession(configuration: config, delegate: VoiceTransport(), delegateQueue: nil)
    }()

    private static let clock = ProSigningClock()

    // The front end answers HEAD / with an empty 404 and a fresh Date.
    // No key, code, signature or user content is needed to align a cold process.
    private static func alignClock() async {
        guard clock.time() == nil, let url = URL(string: "https://\(defaultHost)/") else { return }
        var probe = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4)
        probe.httpMethod = "HEAD"
        let start = ContinuousClock.now
        guard let (_, response) = try? await session.data(for: probe),
              let http = response as? HTTPURLResponse, http.url == url,
              http.statusCode == 404 || http.statusCode == 200 else { return }
        clock.observe(http.value(forHTTPHeaderField: "Date"), started: start)
    }

    static func call(_ request: ProRequest, sessionID: Int,
                     localVoice: ((Data) async throws -> String)? = nil) async throws -> ProReply {
        guard enabled, sessionID == switches.session else { throw Failure.enrollment }
        if personal {
            let saved = try profile()
            if saved.provider == CompatibleAPI.name {
                return try await CompatibleAPI(saved).perform(request, localVoice: localVoice) {
                    guard enabled, personal, sessionID == switches.session else { throw CancellationError() }
                }
            }
            return try await personalCall(request, profile: saved, sessionID: sessionID)
        }
        return try await send(request, path: "/v1/voice", sessionID: sessionID)
    }

    // Only the content-free connection test may run across a different active billing source.
    static func testKey(_ test: BYOKTest) async throws -> ProReply {
        if test.provider == CompatibleAPI.name {
            return try await CompatibleAPI(test).catalog()
        }
        guard test.baseURL == nil else { throw Failure.credential }
        let reply = try await send(test, path: "/v1/voice", checkingEnrollment: true)
        guard let options = reply.catalog, options.provider == test.provider,
              !options.voices.isEmpty, !options.writings.isEmpty, reply.quota != nil else {
            throw Failure.unavailable
        }
        return reply
    }

    static func personalCall(_ request: ProRequest, profile: ProProfile, sessionID: Int? = nil) async throws -> ProReply {
        if profile.provider == CompatibleAPI.name {
            guard request.op == "status", personal else { throw Failure.credential }
            let version = switches.session
            return try await CompatibleAPI(profile).status {
                guard personal, version == switches.session else { throw CancellationError() }
            }
        }
        guard profile.baseURL == nil, profile.manualModels == nil else { throw Failure.credential }
        let envelope = PersonalEnvelope(personal: profile, request: request)
        let reply = try await send(envelope, path: "/v1/voice", checkingEnrollment: request.op == "status",
                                   personalRequest: true, sessionID: sessionID)
        guard reply.provider == profile.provider, reply.asr == profile.voice, reply.model == profile.writing,
              request.op != "status" || reply.quota != nil else { throw Failure.credential }
        return reply
    }

    // Verify a returning device before enabling voice or draft requests.
    static func checkEnrollment() async throws -> ProReply {
        do {
            return try await send(ProRequest(op: "status"), path: "/v1/voice", checkingEnrollment: true)
        } catch Failure.verification {
            // Voice deliberately returns the same 401 for every authorization failure.
            // Prove ownership of the key before asking whether a new invitation is needed.
            let point = try signingKey().publicKey.x963Representation
            return try await register(Registration(op: "check", publicKey: point, code: nil))
        }
    }

    static func register(_ request: Registration) async throws -> ProReply {
        try await send(request, path: "/v1/activate")
    }

    // A 60-second PCM clip can contain long runs of "/" in Base64. Escaping
    // these optional slashes can push a valid recording over the request limit.
    static func encoded<T: Encodable>(_ request: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return try encoder.encode(request)
    }

    private static func send<T: Encodable>(_ request: T, path: String, checkingEnrollment: Bool = false,
                                            personalRequest: Bool = false, sessionID: Int? = nil) async throws -> ProReply {
        #if DEBUG && targetEnvironment(simulator) && MBOARD_DICTATION_SAMPLE
        throw Failure.unavailable
        #else
        guard let url = URL(string: "https://\(defaultHost)\(path)") else { throw Failure.unavailable }
        try Task.checkCancellation()
        let key = try signingKey()
        let body = try encoded(request)
        let boundToSource = path == "/v1/voice" && !(request is BYOKTest)
        func checkSource() throws {
            guard boundToSource else { return }
            guard personalRequest == personal,
                  checkingEnrollment || (enabled && sessionID == switches.session) else { throw Failure.enrollment }
        }
        try checkSource()
        await alignClock()
        var retried = false
        while true {
            try Task.checkCancellation()
            try checkSource()
            let started = ContinuousClock.now
            let stamp = clock.time(at: started) ?? Int64(Date().timeIntervalSince1970)
            let nonce = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
            var payload = Data("POST\n\(defaultHost)\n\(path)\n\(stamp)\n\(nonce)\n".utf8)
            payload.append(body)
            let signature = try key.signature(for: payload).derRepresentation
            let kid = SHA256.hash(data: key.publicKey.x963Representation).map { String(format: "%02x", $0) }.joined()
            var post = URLRequest(url: url, timeoutInterval: path == "/v1/activate" ? 20 : 60)
            post.httpMethod = "POST"
            post.setValue("application/json", forHTTPHeaderField: "Content-Type")
            post.setValue(kid, forHTTPHeaderField: "X-MBoard-Key")
            post.setValue(String(stamp), forHTTPHeaderField: "X-MBoard-Time")
            post.setValue(nonce, forHTTPHeaderField: "X-MBoard-Nonce")
            post.setValue(signature.base64EncodedString(), forHTTPHeaderField: "X-MBoard-Signature")
            // A pre-upgrade profile can request the fast default without adding
            // fields that older workers reject. Explicit choices stay signed.
            if personalRequest { post.setValue("off", forHTTPHeaderField: "X-MBoard-Reasoning-Default") }
            post.httpBody = body
            try Task.checkCancellation()
            try checkSource()
            let (data, response) = try await session.data(for: post)
            try Task.checkCancellation()
            try checkSource()
            guard let http = response as? HTTPURLResponse, http.url == url else { throw Failure.unavailable }
            let status = http.statusCode
            let server = clock.observe(http.value(forHTTPHeaderField: "Date"), started: started)
            if ProSigningClock.clockRejected(status: status, stamp: stamp, server: server) {
                // Only setup and status can be signed again. Never resubmit user content.
                guard !retried, path == "/v1/activate" || checkingEnrollment else { throw Failure.unavailable }
                retried = true
                continue
            }
            if status == 401, path == "/v1/voice", !checkingEnrollment {
                enabled = false
                throw Failure.enrollment
            }
            let reason = http.value(forHTTPHeaderField: "X-MBoard-Error")
            return try decodeReply(status, data, registration: request as? Registration, reason: reason)
        }
        #endif
    }

    static func decodeReply(_ status: Int?, _ data: Data, registration: Registration? = nil,
                            reason: String? = nil) throws -> ProReply {
        if let detail = Failure.detail(status, reason) { throw detail }
        if let registration {
            if registration.op == "personalChallenge" || registration.op == "personalActivate" {
                if status != 200 && status != 423 { throw Failure.byokRegistration }
            } else if status == 400 || status == 409 {
                throw Failure.registrationRetry
            }
        }
        if registration?.op == "publicChallenge" || registration?.op == "publicActivate" {
            if status == 428 { throw Failure.inviteRequired }
            if status == 422 { throw Failure.unsupported }
            if status == 403 { throw Failure.verification }
        }
        switch status {
        case 200:
            let reply = try JSONDecoder().decode(ProReply.self, from: data)
            guard reply.configured == true else { throw Failure.unavailable }
            return reply
        case 401, 422: throw Failure.verification
        case 410: throw Failure.enrollment
        case 400: throw Failure.credential
        case 406: throw Failure.modelUnavailable
        case 424: throw Failure.rejectedKey
        case 423: throw Failure.suspended
        case 403: throw registration?.op == "activate" ? Failure.inviteVerification : Failure.invalidCode
        case 402: throw Failure.limited
        case 429, 503: throw Failure.busy
        default: throw Failure.unavailable
        }
    }
}
#endif
