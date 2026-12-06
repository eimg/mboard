import UIKit

/// Only a deliberate keyboard mic tap enters this mode. Companion shortcuts can
/// still use the small toolbar preview while someone is typing.
final class DictationPanel: UIView {
    let keyboard = UIButton(type: .system)
    let record = UIButton(type: .system)
    let insert = UIButton(type: .system)
    private let transcript = UITextView()
    private var displayedText = ""

    init(theme: KeyboardTheme) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        accessibilityViewIsModal = true
        accessibilityIdentifier = "dictationPanel"
        overrideUserInterfaceStyle = theme.style
        backgroundColor = theme == .system ? .clear : theme.palette.letter
        tintColor = .label

        keyboard.configuration = .plain()
        keyboard.configuration?.image = UIImage(systemName: "keyboard")
        keyboard.accessibilityLabel = "Back to Keyboard"
        keyboard.accessibilityIdentifier = "dictationKeyboard"
        record.configuration = .tinted()
        record.configuration?.cornerStyle = .capsule
        record.configuration?.imagePadding = 8
        record.accessibilityIdentifier = "dictationRecord"
        insert.configuration = .filled()
        insert.configuration?.title = "စာထည့်ရန်"
        insert.configuration?.cornerStyle = .capsule
        insert.accessibilityLabel = "Insert dictation"
        insert.isHidden = true
        let controls = UIStackView(arrangedSubviews: [keyboard, UIView(), insert, record])
        controls.translatesAutoresizingMaskIntoConstraints = false
        addSubview(controls)

        transcript.translatesAutoresizingMaskIntoConstraints = false
        transcript.backgroundColor = .clear
        transcript.isEditable = false
        transcript.isSelectable = false
        transcript.isAccessibilityElement = true
        transcript.accessibilityTraits = .staticText
        transcript.accessibilityIdentifier = "dictationTranscript"
        transcript.textContainerInset = .init(top: 0, left: 0, bottom: 4, right: 0)
        addSubview(transcript)
        NSLayoutConstraint.activate([
            controls.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            controls.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            controls.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            controls.heightAnchor.constraint(equalToConstant: 44),
            keyboard.widthAnchor.constraint(equalToConstant: 48),
            transcript.topAnchor.constraint(equalTo: controls.bottomAnchor, constant: 3),
            transcript.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            transcript.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            transcript.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2)
        ])
    }

    func show(_ state: DictationBridge.State, starting: Bool, final: String?, pending: Bool,
              image: UIImage?, canInsert: Bool) {
        let action: (title: String, label: String)
        let text: String
        if starting {
            action = ("စောင့်ပါ…", "Starting dictation")
            text = action.title
        } else {
            switch state.phase {
            case .listening:
                action = ("အဆုံးသတ်ရန်", "Finish dictation")
                text = state.preview.isEmpty ? "နားထောင်နေသည်…" : state.preview
            case .finishing:
                action = ("စာပြောင်းနေသည်…", "Transcribing")
                text = state.preview.isEmpty ? action.title : state.preview
            case .finished, .ready, .failed:
                action = ("ထပ်ပြောရန်", "Dictate again")
                text = state.phase == .failed ? state.preview : final ?? "အသံဖြင့် စာရိုက်ရန် အသင့်ဖြစ်ပါပြီ။"
            }
        }
        let busy = starting || state.phase == .finishing
        if record.accessibilityLabel != action.label, record.isTracking { record.cancelTracking(with: nil) }
        record.configuration?.title = action.title
        record.configuration?.image = image
        record.configuration?.showsActivityIndicator = busy
        record.accessibilityLabel = action.label
        record.isEnabled = !busy && (state.phase == .listening || canInsert)
        record.isHidden = pending && !starting
        insert.isHidden = !record.isHidden
        insert.isEnabled = canInsert
        guard displayedText != text else { return }
        displayedText = text
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        transcript.attributedText = NSAttributedString(string: text, attributes: [
            .font: UIFont.preferredFont(forTextStyle: .body), .foregroundColor: UIColor.label,
            .paragraphStyle: paragraph
        ])
        transcript.accessibilityLabel = text
        let length = transcript.textStorage.length
        if length > 0 { transcript.scrollRangeToVisible(NSRange(location: length - 1, length: 1)) }
    }

    override func accessibilityPerformEscape() -> Bool {
        keyboard.sendActions(for: .touchUpInside)
        return true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
