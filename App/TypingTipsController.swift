import UIKit

final class TypingTipsController: UIViewController, UITableViewDataSource {
    private struct Tip {
        let title: String
        let detail: String
        let examples: [String]
        let identifier: String
        var spokenExample: String? = nil
        var inlineMicrophoneLabel: String? = nil
    }

    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private let tips: [Tip] = [
        Tip(title: "အစားထိုးအက္ခရာ",
            detail: "ခလုတ်ကို ခဏဖိထားပြီး လွှတ်ရင် အစားထိုးအက္ခရာ ရပါမယ်။ ကြာကြာဖိထားရင် ရွေးချယ်စရာတွေ ရပါမယ်။",
            examples: ["က → ဥ"],
            identifier: "typingTips.burmese.hold",
            spokenExample: "က ကို ဖိထားပြီး နေရာမရွှေ့ဘဲ လွှတ်ရင် ဥ ကို ရပါမယ်။"),
        Tip(title: "ပါဌ်ဆင့် ရိုက်ရန်",
            detail: "အသတ် ( ် ) ၏ အစားထိုးအက္ခရာဖြစ်သော ( ္ ) ကိုသုံးပါ။ ( Shift + ် ) သို့မဟုတ် ( ် ) ကို ခဏဖိပြီးလွှတ်ပါ။",
            examples: ["က + ◌္ + က → က္က", "င ကို ဖိပြီး င်္ သို့ ဆွဲပါ။"],
            identifier: "typingTips.burmese.stacking",
            spokenExample: "က၊ ပါဌ်ဆင့်၊ က ကို အစဉ်လိုက် နှိပ်ရင် က္က ကို ရပါမယ်။"),
        Tip(title: "ပါဠိနှင့် သက္ကတ အက္ခရာများ",
            detail: "ကီးဘုတ်ဘာသာစကားများထဲက အပိုအက္ခရာများမှာ “ပါဠိနှင့် သက္ကတ အက္ခရာများ” ကို ဖွင့်ပါ။ မြန်မာ၊ တအာင်းနဲ့ ပအိုဝ်ႏ ကီးဘုတ်တွေမှာ ခလုတ်ကို ကြာကြာဖိပြီး လိုချင်တဲ့ အက္ခရာ ဒါမှမဟုတ် ပါဌ်ဆင့်ဆီ ဆွဲပြီး လွှတ်ပါ။ ရေဖကို ရွေးပြီးမှ ဗျည်းကို ရိုက်ပါ။",
            examples: ["ရ → ၒ ၓ ◌ၖ ◌ၗ ရေဖ ၑ", "လ → ၔ ၕ ◌ၘ ◌ၙ", "ယ → ၐ     မ → မ္ဖ"],
            identifier: "typingTips.burmese.paliSanskrit"),
        Tip(title: "တအာင်း အက္ခရာများ",
            detail: "MBoard ပင်မစာမျက်နှာမှာ ကီးဘုတ်ဘာသာစကားများထဲက တအာင်းကို ဖွင့်ပါ။ ကမ္ဘာလုံးပုံကို ဖိထားပြီး “ဟံမ်းတအာင်း” ကို ရွေးပါ။ အပေါ်ဆုံး စာလုံးတန်းမှာ ◌ဴ ကို တိုက်ရိုက်နှိပ်နိုင်ပါတယ်။ အောက်က အစားထိုးအက္ခရာတွေကို ရိုက်ဖို့ Shift ကို သုံးပါ ဒါမှမဟုတ် ခလုတ်ကို ခဏဖိပြီး လွှတ်ပါ။",
            examples: ["ည → ◌ႇ     ယ → ◌ႈ     ◌း → ◌ႏ     ႎ → သ",
                       "◌ဴ ကို ခဏဖိပြီး လွှတ်ရင် ◌ုံ ရပါတယ်။ ႎ ကို ဖိပြီး ဿ သို့ ဆွဲပါ။",
                       "ဉ၊ ဧ နဲ့ ဏ္ဌ ရဖို့ ည၊ ယ နဲ့ ◌း ကို အသီးသီး ဖိထားပြီး ဆွဲရွေးပါ။"],
            identifier: "typingTips.burmese.taAng"),
        Tip(title: "ပအိုဝ်ႏ အက္ခရာများ",
            detail: "MBoard ပင်မစာမျက်နှာမှာ ကီးဘုတ်ဘာသာစကားများထဲက ပအိုဝ်ႏ ကို ဖွင့်ပါ။ ပအိုဝ်ႏ ကီးဘုတ်ရဲ့ အပေါ်ဆုံး စာလုံးတန်းမှာ ႏ နဲ့ ꩻ ကို တိုက်ရိုက်ရိုက်နိုင်ပါတယ်။ ဋ နဲ့ ၏ ရိုက်ဖို့ အဲဒီခလုတ်တွေကို ဖိပြီးလွှတ်ပါ။ Emoji ဖွင့်ဖို့ ၊ ကို ဖိပါ။",
            examples: ["နီခွိုꩻပအိုဝ်ႏ", "ရ ကို ဖိပြီး ◌့ႏ သို့ ဆွဲပါ။ ဂ ကို ဖိပြီး ◌ုဲ သို့ ဆွဲပါ။"],
            identifier: "typingTips.burmese.paO"),
        Tip(title: "ရှမ်း၊ မွန်နှင့် စကောကရင်",
            detail: "MBoard ပင်မစာမျက်နှာမှာ ကီးဘုတ်ဘာသာစကားများထဲက သုံးချင်တဲ့ ဘာသာစကားကို ဖွင့်ပါ။ Space ဘေးက ကမ္ဘာလုံးပုံကို ဖိထားပြီး သုံးချင်တဲ့ ကီးဘုတ်ကို ရွေးပါ။ နောက်တစ်ခုကို ပြောင်းဖို့ ကမ္ဘာလုံးပုံကို နှိပ်ပါ ဒါမှမဟုတ် Space ပေါ်မှာ ဘယ်ဘက်ကို အမြန်ဆွဲပါ။ အရင်တစ်ခုကို ပြန်သွားဖို့ ညာဘက်ကို အမြန်ဆွဲပါ။ စာရိုက်နေချိန်မှာ ပေါ်လာတဲ့ စကားလုံးကို နှိပ်ရွေးနိုင်ပါတယ်။",
            examples: ["တႆး     မ → မႂ်ႇသုင်", "မန်     တ → တ္ၚဲ", "ကညီ     တ → တၢ်ဘျုး"],
            identifier: "typingTips.languages"),
        Tip(title: "ကချင်နှင့် ချင်း အက္ခရာများ",
            detail: "အင်္ဂလိပ်ကီးဘုတ်မှာ a၊ u၊ o နဲ့ t ကို ခဏဖိပြီး လွှတ်ရင် ă၊ ŭ၊ ö နဲ့ ṭ ရပါမယ်။ è နဲ့ ē ရဖို့ e ကို ကြာကြာဖိပြီး ဆွဲရွေးပါ။ စာလုံးကြီးအတွက် Shift ကို အရင်နှိပ်ပါ။",
            examples: ["Jinghpaw     a → ă     u → ŭ     o → ö", "Hakha Chin     t → ṭ"],
            identifier: "typingTips.english.latin"),
        Tip(title: "ကီးဘုတ်နေရာ ချိန်ရန်",
            detail: "MBoard လိုဂိုမှ Resize Keyboard ကို ရွေးပါ။ ကီးဘုတ်ကို အပေါ်တင်ရန် Lift ကို သုံးပါ။ ဘယ်ညာရွှေ့ရန် Width ဖြင့် အကျယ်ကို လျှော့ပြီး Align ဖြင့် နေရာချပါ။ နမူနာကီးဘုတ်ကိုလည်း ဆွဲရွှေ့နိုင်ပါသည်။ သိမ်းရန် အမှန်ခြစ်ကို နှိပ်ပါ။",
            examples: [],
            identifier: "typingTips.position"),
        Tip(title: "Cursor ရွှေ့ရန်",
            detail: "Space ကို ဖိထားပြီး ဘယ်ညာ ရွှေ့ပါ။",
            examples: ["← Space →"],
            identifier: "typingTips.cursor"),
        Tip(title: "Text editing",
            detail: "MBoard လိုဂိုမှ Text editing ကို ရွေးပါ။ မြားခလုတ်များဖြင့် ဘယ်ညာ ရွှေ့နိုင်ပါတယ်။ Line start နဲ့ Line end က စာကြောင်းအစနဲ့ အဆုံးကို ရွှေ့ပေးပါတယ်။ Copy All နဲ့ စာအားလုံးကို ကူးနိုင်ပါတယ်။ Copy All နဲ့ Paste အတွက် Allow Full Access ဖွင့်ပါ။ စာအားလုံးကို စစ်ဆေးနိုင်မှ Delete All ကို တစ်ချက်နှိပ်ပြီး ဖျက်နိုင်ပါတယ်။ ဖျက်ပြီးရင် စာမရိုက်ခင် ညာဘက်အပေါ်ထောင့်က Undo မြားကို နှိပ်ပြီး ပြန်ယူနိုင်ပါတယ်။",
            examples: [],
            identifier: "typingTips.textEditing"),
        Tip(title: "Double-tap Space",
            detail: "Space ကို Double-tap နှိပ်လျှင် အင်္ဂလိပ်စာအတွက် Full Stop နှင့် Space ကို ရရှိပြီး မြန်မာစာအတွက် ပုဒ်မ နှင့် Space ကို ရရှိသည်။",
            examples: ["Hello → Hello. ␣", "ဟုတ်ကဲ့ → ဟုတ်ကဲ့။ ␣"],
            identifier: "typingTips.doubleSpace"),
        Tip(title: "အသံဖြင့် စာရေးရန်",
            detail: "MBoard အက်ပ်တွင် “ကီးဘုတ်တွင် အသံဖြင့် စာရေးရန်” ကို ဖွင့်ပြီး မိုက်ခရိုဖုန်း အသုံးပြုခွင့် ပေးပါ။ iOS Settings တွင် MBoard အတွက် Allow Full Access ကို ဖွင့်ပါ။ ကီးဘုတ်၏ မိုက်ခရိုဖုန်းခလုတ်ကို နှိပ်၍ ပြောပါ။ အစက်ပါလျှင် အွန်လိုင်းပို့ပါမည်။ Offline သုံးရန် ဖိထားပြီး လွှတ်မှ ပြောပါ။ ခဏနားလျှင် စာထည့်ပေးပါမည်။ ပြီးစီးရန် မိုက်ခရိုဖုန်းကို ထပ်နှိပ်နိုင်ပါသည်။",
            examples: [],
            identifier: "typingTips.dictation",
            inlineMicrophoneLabel: "မိုက်ခရိုဖုန်းခလုတ်"),
        Tip(title: "လက်ရေးဖြင့် စာရေးနည်း",
            detail: "MBoard → Offline Tools → လက်ရေး တွင် မြန်မာလက်ရေးမော်ဒယ်ကို ဒေါင်းလုဒ်လုပ်ပါ။ ကီးဘုတ်ရှိ MBoard လိုဂိုကို နှိပ်ပြီး “လက်ရေး” ကို ရွေးပါ။ iPad တွင် ဘောပင်ပုံကိုလည်း နှိပ်နိုင်ပါသည်။ တစ်လုံးချင်းရေးပြီး အပေါ်တန်းမှ လိုချင်သောစာကို ရွေးပါ။ စာကြောင်းအသစ်စရန် ရေးထားသောစာကို ရွေးပြီးမှ ↵ ကို နှိပ်ပါ။ စာပြန်ရိုက်ရန် နောက်ပြန်မြားကို နှိပ်ပါ။",
            examples: [],
            identifier: "typingTips.handwriting"),
        Tip(title: "Language Tools",
            detail: "Offline ဖြင့် မြန်မာ ↔ အင်္ဂလိပ် ဘာသာပြန်ရန်သာ Offline Tools မှ မော်ဒယ် ရယူပါ။ စာမရွေးဘဲ စာအဆုံးတွင် တစ်ချက်တို့ပြီး မိုက်ခရိုဖုန်းဘေးမှ Language Tools ကို ဖွင့်ပါ။ ဘာသာစကားကို စစ်ပြီး ညာဘက်ရှိ အပြာရောင် ဘာသာပြန်ပုံကို နှိပ်ပါ။ ဘာသာပြန်ချက်ကို စစ်ဆေးပြီး အမှန်ခြစ်ပုံကို နှိပ်ပါ။ စာရှည်လျှင် “အစားထိုးပါ” သို့မဟုတ် “အောက်မှာထည့်ပါ” ကို ရွေးပါ။",
            examples: [],
            identifier: "typingTips.translation"),
        Tip(title: "ကူးထားသောစာကို ဘာသာပြန်ရန်",
            detail: "ကူးထားသောစာကို မြန်မာလို ဘာသာပြန်ရန် Allow Full Access ကို ဖွင့်ပါ။ Language Tools တွင် Paste ကို နှိပ်ပါ။ အပြာရောင် ဘာသာပြန်ပုံကို နှိပ်ပါ။ ဘာသာပြန်ချက်ကို နားထောင်ရန် စပီကာပုံကို နှိပ်ပါ။",
            examples: [],
            identifier: "typingTips.readInBurmese"),
        Tip(title: "Read Aloud",
            detail: "MBoard → Offline Tools → အသံထွက်ဖတ်ပြခြင်း တွင် အသံနမူနာ ၄ မျိုးကို နားထောင်ပြီး နှစ်သက်ရာအသံကို တစ်ကြိမ် ဒေါင်းလုဒ်လုပ်ပါ။ ရေးထားသောစာကို ဖတ်ပြရန် Language Tools မှ စပီကာပုံကို နှိပ်ပါ။ ကူးထားသောစာကို ဖတ်ပြရန် Allow Full Access ကို ဖွင့်ပြီး ကလစ်ဘုတ်ပုံကို နှိပ်ပါ။ ဖတ်နှုန်းကို ရွေးနိုင်ပါသည်။ ဘာသာပြန်မော်ဒယ် မလိုပါ။",
            examples: [],
            identifier: "typingTips.readAloud")
    ]

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        tableView.backgroundColor = .clear
        tableView.accessibilityIdentifier = "typingTips"
        tableView.allowsSelection = false
        tableView.dataSource = self
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)
        NotificationCenter.default.addObserver(self, selector: #selector(contentSizeDidChange),
                                               name: UIContentSizeCategory.didChangeNotification, object: nil)

        let safeArea = view.safeAreaLayoutGuide
        let fullWidth = tableView.widthAnchor.constraint(equalTo: safeArea.widthAnchor)
        fullWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            tableView.centerXAnchor.constraint(equalTo: safeArea.centerXAnchor),
            tableView.widthAnchor.constraint(lessThanOrEqualTo: safeArea.widthAnchor),
            tableView.widthAnchor.constraint(lessThanOrEqualToConstant: SetupLayout.maximumWidth),
            fullWidth,
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        tips.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let tip = tips[indexPath.row]
        let title = makeGuideTextView(tip.title, style: .headline, color: .label,
                                     spacing: .primary, traits: traitCollection)
        let body = makeGuideTextView(tip.detail, style: .body, color: .label,
                                    spacing: tip.inlineMicrophoneLabel == nil ? .paragraph : .primary, traits: traitCollection)
        if let label = tip.inlineMicrophoneLabel, let font = body.font {
            let configuration = UIImage.SymbolConfiguration(font: font.withSize(font.pointSize * 1.125))
            let symbol = UIImage(systemName: "mic", withConfiguration: configuration)
                ?? UIImage(systemName: "mic.circle", withConfiguration: configuration)
            if let symbol, let range = tip.detail.range(of: label) {
                let attachment = NSTextAttachment()
                let ink = KeyboardTheme.system.microphoneTint.resolvedColor(with: traitCollection)
                attachment.image = symbol.withTintColor(ink, renderingMode: .alwaysOriginal)
                let attributed = NSMutableAttributedString(attributedString: body.attributedText)
                let word = NSRange(range, in: tip.detail)
                attributed.replaceCharacters(in: word, with: "\u{fffc}")
                attributed.addAttribute(.attachment, value: attachment, range: NSRange(location: word.location, length: 1))
                body.attributedText = attributed
            }
        }
        let examples = UIStackView(arrangedSubviews: tip.examples.map { text in
            makeGuideTextView(text, style: .subheadline, color: .systemBlue,
                              spacing: .secondary, traits: traitCollection)
        })
        examples.axis = .vertical
        examples.spacing = 12

        let stack = UIStackView(arrangedSubviews: [title, body, examples])
        stack.axis = .vertical
        stack.spacing = 8
        stack.isUserInteractionEnabled = false
        stack.accessibilityElementsHidden = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        let cell = UITableViewCell()
        cell.contentView.addSubview(stack)
        let margins = cell.contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            stack.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -12)
        ])
        cell.isAccessibilityElement = true
        cell.accessibilityIdentifier = tip.identifier
        cell.accessibilityLabel = [tip.title + ".", tip.detail, tip.spokenExample].compactMap { $0 }.joined(separator: " ")
        cell.accessibilityTraits = .staticText
        return cell
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if isViewLoaded && traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            tableView.reloadData()
        }
    }

    @objc private func contentSizeDidChange() {
        tableView.reloadData()
    }
}
