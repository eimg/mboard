import UIKit

/// Shared presentation for keyboard and companion-initiated phrases.
final class DictationPanel: UIView {
    let keyboard = UIButton(type: .system)
    let delete = UIButton(type: .system)
    let record = UIButton(type: .system)
    let insert = UIButton(type: .system)
    enum RecordingAction: Equatable {
        case start(after: UUID?)
        case stop(UUID)

        init?(_ state: DictationBridge.State) {
            guard state.microphoneReleased != true else { return nil }
            switch state.phase {
            case .listening:
                guard let id = state.phrase else { return nil }
                self = .stop(id)
            case .ready, .finished, .failed:
                guard state.externalStart == nil else { return nil }
                self = .start(after: state.phrase)
            case .finishing:
                return nil
            }
        }
    }
    private(set) var recordingAction: RecordingAction?
    private let controlsHeight: CGFloat = 44
    private let topMargin: CGFloat = 6
    private let readingMargin: CGFloat = 8
    private let lineHeightMultiple: CGFloat = 1.7
    private let meter = UIImageView()
    private let readingArea = UILayoutGuide()
    private let transcript = UITextView(usingTextLayoutManager: false)
    private var fittedArea = CGRect.null
    private var fittedCategory: UIContentSizeCategory?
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
        delete.configuration = .plain()
        delete.configuration?.image = UIImage(systemName: "delete.left")
        delete.configuration?.preferredSymbolConfigurationForImage = .init(pointSize: 15, weight: .regular)
        delete.configuration?.baseForegroundColor = .secondaryLabel
        delete.accessibilityLabel = "Backspace"
        delete.accessibilityHint = "Deletes from the active text field."
        delete.accessibilityIdentifier = "dictationDelete"
        record.configuration = .filled()
        record.configuration?.baseBackgroundColor = .systemBlue
        record.configuration?.cornerStyle = .capsule
        record.configuration?.background.backgroundInsets = .init(top: 7, leading: 7, bottom: 7, trailing: 7)
        record.configuration?.contentInsets = .zero
        record.configuration?.preferredSymbolConfigurationForImage = .init(pointSize: 15, weight: .semibold)
        meter.contentMode = .scaleAspectFit
        meter.tintColor = .label
        meter.isAccessibilityElement = true
        meter.accessibilityLabel = "Microphone level"
        meter.accessibilityIdentifier = "dictationLevel"
        record.accessibilityIdentifier = "dictationRecord"
        insert.configuration = .filled()
        insert.configuration?.title = "စာထည့်ရန်"
        insert.configuration?.cornerStyle = .capsule
        insert.accessibilityLabel = "Insert dictation"
        insert.isHidden = true
        let controls = UIStackView(arrangedSubviews: [keyboard, delete, UIView(), meter, insert, record])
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
        transcript.textContainerInset = .init(top: 5, left: 0, bottom: 5, right: 0)
        transcript.textContainer.lineFragmentPadding = 0
        addSubview(transcript)
        let recordWidth = record.widthAnchor.constraint(equalToConstant: 44)
        recordWidth.priority = .defaultHigh // The stack collapses this button for Insert.
        let meterWidth = meter.widthAnchor.constraint(equalToConstant: 42)
        meterWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            controls.topAnchor.constraint(equalTo: topAnchor, constant: topMargin),
            controls.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            controls.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            controls.heightAnchor.constraint(equalToConstant: controlsHeight),
            keyboard.widthAnchor.constraint(equalToConstant: 48),
            delete.widthAnchor.constraint(equalToConstant: 44),
            meterWidth, recordWidth,
            readingArea.topAnchor.constraint(equalTo: controls.bottomAnchor, constant: readingMargin),
            readingArea.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            readingArea.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            readingArea.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -readingMargin)
        ])
    }

    func preferredHeight(typingHeight: CGFloat, compact: Bool) -> CGFloat {
        let standard = min(184, max(compact ? 112 : 144, ceil(typingHeight / 2)))
        let font = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traitCollection)
        let textInsets = transcript.textContainerInset
        let oneLine = ceil(font.pointSize * lineHeightMultiple) + textInsets.top + textInsets.bottom
        return max(standard, topMargin + controlsHeight + 2 * readingMargin + oneLine)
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
        let nextAction = starting || pending ? nil : RecordingAction(state)
        if recordingAction != nextAction, record.isTracking { record.cancelTracking(with: nil) }
        recordingAction = nextAction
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
        record.isEnabled = recordingAction != nil && (state.phase == .listening || canInsert)
        record.isHidden = pending && !starting
        insert.isHidden = !record.isHidden
        insert.isEnabled = canInsert
        updateTranscript(text)
    }

    private func updateTranscript(_ text: String) {
        guard displayedText != text else { return }
        displayedText = text
        transcript.accessibilityLabel = text
        fittedArea = .null
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let area = readingArea.layoutFrame
        let category = traitCollection.preferredContentSizeCategory
        guard area.width > 0, area.height > 0, fittedArea != area || fittedCategory != category else { return }
        fittedArea = area
        fittedCategory = category
        let width = min(620, area.width)
        let padding = transcript.textContainerInset.top + transcript.textContainerInset.bottom
        transcript.bounds.size = CGSize(width: width, height: area.height)
        let manager = transcript.layoutManager
        let container = transcript.textContainer
        var height: CGFloat = padding
        for style in [UIFont.TextStyle.title3, .body, .subheadline] {
            let font = UIFont.preferredFont(forTextStyle: style, compatibleWith: traitCollection)
            let paragraph = NSMutableParagraphStyle()
            paragraph.minimumLineHeight = ceil(font.pointSize * lineHeightMultiple)
            paragraph.lineSpacing = 4
            paragraph.alignment = .center
            transcript.attributedText = NSAttributedString(string: displayedText, attributes: [
                .font: font, .foregroundColor: UIColor.label, .paragraphStyle: paragraph
            ])
            manager.ensureLayout(for: container)
            height = ceil(manager.usedRect(for: container).maxY) + padding
            if height <= area.height { break }
        }
        // Size an overflowing viewport to whole trailing lines so earlier marks
        // do not peek into the top edge when the newest words come into view.
        if height > area.height, manager.numberOfGlyphs > 0 {
            let bottom = manager.usedRect(for: container).maxY
            var glyph = manager.numberOfGlyphs - 1
            height = area.height
            while glyph >= 0 {
                var range = NSRange()
                let line = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &range)
                let visibleHeight = ceil(bottom - line.minY) + transcript.textContainerInset.bottom
                guard visibleHeight <= area.height else { break }
                height = visibleHeight
                glyph = range.location - 1
            }
        }
        transcript.frame = CGRect(x: area.midX - width / 2, y: area.midY - height / 2, width: width, height: height)
        transcript.layoutIfNeeded()
        transcript.setContentOffset(CGPoint(x: 0, y: max(0, transcript.contentSize.height - height)), animated: false)
    }

    override func accessibilityPerformEscape() -> Bool {
        keyboard.sendActions(for: .touchUpInside)
        return true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

/// A short history of MSpeech's coarse levels, drawn at toolbar size and scaled by the panel.
struct SpeechWaveform {
    private var levels = Array(repeating: 0, count: 13)
    private var phraseID: UUID?
    private var lastSampleTime: TimeInterval = 0

    mutating func image(phrase: UUID?, level: Int) -> UIImage {
        let now = ProcessInfo.processInfo.systemUptime
        let sample = min(8, max(0, level))
        if phrase != phraseID || lastSampleTime == 0 {
            phraseID = phrase
            levels = Array(repeating: sample, count: levels.count)
            lastSampleTime = now
        } else {
            // State updates are irregular. Fill elapsed intervals with the last
            // observed level so extra UI refreshes cannot speed up the trace.
            let steps = min(levels.count, Int((now - lastSampleTime) / 0.15))
            if steps > 0 {
                let previous = levels[levels.count - 1]
                levels.removeFirst(steps)
                levels.append(contentsOf: repeatElement(previous, count: steps))
                lastSampleTime = now
            }
            levels[levels.count - 1] = sample
        }
        let size = CGSize(width: 26, height: 18)
        return UIGraphicsImageRenderer(size: size).image { _ in
            let trace = UIBezierPath()
            trace.lineWidth = 0.9
            trace.lineCapStyle = .round
            for (index, value) in levels.enumerated() {
                let position = CGFloat(index) / CGFloat(levels.count - 1)
                let taper = 0.45 + 0.55 * sin(.pi * position)
                let halfHeight = 0.25 + CGFloat(value) * taper
                let x = CGFloat(index * 2 + 1)
                trace.move(to: CGPoint(x: x, y: size.height / 2 - halfHeight))
                trace.addLine(to: CGPoint(x: x, y: size.height / 2 + halfHeight))
            }
            trace.stroke()
        }.withRenderingMode(.alwaysTemplate)
    }
}
