import UIKit

/// Only a deliberate keyboard mic tap enters this mode. Companion shortcuts can
/// still use the small toolbar preview while someone is typing.
final class DictationPanel: UIView {
    let keyboard = UIButton(type: .system)
    let record = UIButton(type: .system)
    let insert = UIButton(type: .system)
    private let meter = UIImageView()
    private let readingArea = UILayoutGuide()
    private let transcript = UITextView()
    private var followLatestWords = false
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
        record.configuration = .filled()
        record.configuration?.baseBackgroundColor = .systemBlue
        record.configuration?.cornerStyle = .capsule
        record.configuration?.preferredSymbolConfigurationForImage = .init(pointSize: 18, weight: .semibold)
        meter.contentMode = .center
        meter.tintColor = .secondaryLabel
        meter.isAccessibilityElement = true
        meter.accessibilityLabel = "Microphone level"
        meter.accessibilityIdentifier = "dictationLevel"
        record.accessibilityIdentifier = "dictationRecord"
        insert.configuration = .filled()
        insert.configuration?.title = "စာထည့်ရန်"
        insert.configuration?.cornerStyle = .capsule
        insert.accessibilityLabel = "Insert dictation"
        insert.isHidden = true
        let controls = UIStackView(arrangedSubviews: [keyboard, UIView(), meter, insert, record])
        controls.setCustomSpacing(8, after: meter)
        controls.translatesAutoresizingMaskIntoConstraints = false
        addSubview(controls)

        addLayoutGuide(readingArea)
        transcript.contentInsetAdjustmentBehavior = .never
        if #available(iOS 26.0, *) {
            transcript.topEdgeEffect.isHidden = true
            transcript.bottomEdgeEffect.isHidden = true
        }
        transcript.backgroundColor = .clear
        transcript.isEditable = false
        transcript.isSelectable = false
        transcript.isAccessibilityElement = true
        transcript.accessibilityTraits = .staticText
        transcript.accessibilityIdentifier = "dictationTranscript"
        transcript.textContainerInset = .zero
        transcript.textContainer.lineFragmentPadding = 0
        addSubview(transcript)
        let recordWidth = record.widthAnchor.constraint(equalToConstant: 44)
        recordWidth.priority = .defaultHigh // The stack collapses this button for Insert.
        NSLayoutConstraint.activate([
            controls.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            controls.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            controls.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            controls.heightAnchor.constraint(equalToConstant: 44),
            keyboard.widthAnchor.constraint(equalToConstant: 48),
            recordWidth,
            readingArea.topAnchor.constraint(equalTo: controls.bottomAnchor, constant: 8),
            readingArea.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            readingArea.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            readingArea.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8)
        ])
    }

    func show(_ state: DictationBridge.State, starting: Bool, final: String?, pending: Bool,
              waveform: UIImage?, canInsert: Bool) {
        let action: String
        let text: String
        if starting {
            action = "Starting dictation"
            text = "စောင့်ပါ…"
        } else {
            switch state.phase {
            case .listening:
                action = "Finish dictation"
                text = state.preview.isEmpty ? "နားထောင်နေသည်…" : state.preview
            case .finishing:
                action = "Transcribing"
                text = state.preview.isEmpty ? "စာပြောင်းနေသည်…" : state.preview
            case .finished, .ready, .failed:
                action = "Dictate again"
                text = state.phase == .failed ? state.preview : final ?? "အသံဖြင့် စာရိုက်ရန် အသင့်ဖြစ်ပါပြီ။"
            }
        }
        let busy = starting || state.phase == .finishing
        if record.accessibilityLabel != action, record.isTracking { record.cancelTracking(with: nil) }
        let listening = state.phase == .listening && !starting
        meter.isHidden = !listening
        meter.image = listening ? waveform : nil
        if listening, let level = state.level {
            meter.accessibilityValue = String(min(8, max(0, level))) + " of 8"
        } else {
            meter.accessibilityValue = nil
        }
        record.configuration?.image = busy ? nil : UIImage(systemName: listening ? "stop.fill" : "mic.fill")
        record.configuration?.showsActivityIndicator = busy
        record.accessibilityLabel = action
        record.isEnabled = !busy && (state.phase == .listening || canInsert)
        record.isHidden = pending && !starting
        insert.isHidden = !record.isHidden
        insert.isEnabled = canInsert
        guard displayedText != text else { return }
        displayedText = text
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        paragraph.alignment = .center
        transcript.attributedText = NSAttributedString(string: text, attributes: [
            .font: UIFont.preferredFont(forTextStyle: .title3), .foregroundColor: UIColor.label,
            .paragraphStyle: paragraph
        ])
        transcript.accessibilityLabel = text
        followLatestWords = true
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let area = readingArea.layoutFrame
        guard area.width > 0, area.height > 0 else { return }
        let width = min(620, area.width)
        let measured = transcript.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        let height = min(area.height, ceil(measured.height))
        let frame = CGRect(x: area.midX - width / 2, y: area.midY - height / 2, width: width, height: height)
        let resized = transcript.frame != frame
        if resized { transcript.frame = frame }
        if followLatestWords || resized {
            followLatestWords = false
            let length = transcript.textStorage.length
            if length > 0 { transcript.scrollRangeToVisible(NSRange(location: length - 1, length: 1)) }
        }
    }

    override func accessibilityPerformEscape() -> Bool {
        keyboard.sendActions(for: .touchUpInside)
        return true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
