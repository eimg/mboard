import CoreText
import UIKit
import XCTest

#if targetEnvironment(simulator)
@MainActor
final class KeyAlternativeHintTests: XCTestCase {
    func testEnglishAccentStripKeepsDefaultAndFitsNarrowBoards() throws {
        for width: CGFloat in [320, 360, 390, 430] {
            let board = UIView(frame: CGRect(x: 0, y: 0, width: width, height: 252))
            let popup = KeyPopup()
            for shift in [false, true] {
                let rows = KeyboardLayout.letters(.english, shift: shift)
                let strips: [(LetterKey, CGFloat, String, String)] = [
                    (rows[1][0], 0.1, "ăàáāäâã", "ā"), (rows[0][7], 0.75, "īíìïî", "ī"),
                    (rows[0][8], 0.85, "ø̀ǿöòōóôøõ", "ō"), (rows[0][6], 0.65, "ūŭùúüû", "ū")
                ]
                for (letter, position, order, macron) in strips {
                    let key = KeyButton(title: letter.text)
                    board.addSubview(key)
                    let expected = (shift ? order.uppercased() : order).map(String.init)
                    let previous = letter.alternatives.filter { $0.lowercased() != macron }
                    var original = LetterKey(letter.text, alternatives: previous)
                    original.singleRowHold = true
                    original.leadingHoldChoices = macron == "ō" ? 2 : 0
                    func labels() -> [UILabel] {
                        popup.subviews.compactMap { $0 as? UILabel }.filter { !$0.isHidden }
                    }
                    for y: CGFloat in [38, 80] {
                        key.frame = CGRect(x: width * (position - 0.05), y: y, width: width / 10, height: 42)
                        let start = CGPoint(x: key.frame.midX, y: key.frame.midY)
                        key.letter = original
                        popup.show(previous, for: key, in: board, start: start)
                        let oldTargets = labels().map { label in
                            (label.text, popup.convert(label.center, to: board))
                        }
                        key.letter = letter
                        popup.show(letter.alternatives, for: key, in: board, start: start)
                        XCTAssertTrue(board.bounds.contains(popup.frame))
                        XCTAssertLessThanOrEqual(popup.frame.maxY, key.frame.minY)
                        popup.track(start)
                        XCTAssertEqual(popup.selectedAlternate, previous.first)
                        XCTAssertEqual(labels().compactMap(\.text), expected)
                        for (value, point) in oldTargets {
                            popup.track(point)
                            XCTAssertEqual(popup.selectedAlternate, value, "Previous slide on \(width) pt")
                        }
                        for label in labels() {
                            XCTAssertGreaterThanOrEqual(label.bounds.width, key.bounds.width)
                            popup.track(popup.convert(label.center, to: board))
                            XCTAssertEqual(popup.selectedAlternate, label.text)
                            if width == 320 && y == 38 {
                                // Measure the glyph alone, excluding the full-height selection tint.
                                label.backgroundColor = .clear
                                let rendered = try ink(of: label, in: label)
                                XCTAssertGreaterThan(rendered.minX, 0)
                                XCTAssertLessThan(rendered.maxX, label.bounds.width)
                                XCTAssertGreaterThan(rendered.minY, 0)
                                XCTAssertLessThan(rendered.maxY, label.bounds.height)
                            }
                        }
                        popup.dismiss()
                    }
                    key.removeFromSuperview()
                }
            }
        }
    }

    func testBurmeseSlideTargetsReachAddedChoicesAndOriginalStacks() throws {
        let board = UIView(frame: CGRect(x: 0, y: 0, width: 402, height: 300))
        let popup = KeyPopup()
        let rows = RegionalLanguage.taAng.rows(shift: false, numberRow: false, paliSanskrit: true)
        let paO = RegionalLanguage.paO.rows(shift: false, numberRow: false, paliSanskrit: true)
        for (row, col, expected) in [(0, 1, "၂"), (0, 7, "၈"), (1, 3, "မ္ဖ"), (1, 6, "က္လ"),
                                     (1, 1, "တွ"), (1, 2, "န္ထ"), (0, 6, "့ႏ"), (0, 7, "ုဲ"), (0, 9, "၀"), (0, 2, "ဋ္ဌ"),
                                     (0, 6, "ရ်္"), (3, 3, "ၙ"), (2, 2, "ိုက်"), (2, 5, "ႇ"), (2, 9, "ႈ"),
                                     (0, 3, "ုံ"), (0, 3, "ုံး"), (2, 9, "ဏ္ဌ"), (3, 5, "ဉ"), (3, 7, "ဧ"),
                                     (1, 8, "ဿ"), (1, 8, "သ္တ")] {
            let letter = (["့ႏ", "ုဲ"].contains(expected) ? paO : rows)[row][col]
            let key = KeyButton(title: letter.text)
            key.frame = CGRect(x: 40 * col + 2, y: 42 + 46 * row, width: 36, height: 42)
            key.letter = letter
            board.addSubview(key)
            let start = CGPoint(x: key.frame.midX, y: key.frame.midY)
            popup.show(letter.alternatives, for: key, in: board, start: start)
            XCTAssertTrue(board.bounds.contains(popup.frame))
            if row == 0 {
                XCTAssertLessThanOrEqual(popup.frame.maxY, key.frame.minY)
                let labels = popup.subviews.compactMap { $0 as? UILabel }.filter { !$0.isHidden }
                XCTAssertEqual(Set(labels.map { $0.frame.midY }).count, 1)
                XCTAssertEqual(labels.sorted { $0.frame.midX < $1.frame.midX }.compactMap(\.text),
                               letter.alternatives.map { LetterKey.label(for: $0) })
                // A strip can fit above the key while clipping the tail of ၇.
                let digit = try XCTUnwrap(labels.last)
                let rendered = try ink(of: digit, in: digit)
                let glyph = GlyphMetrics(try XCTUnwrap(digit.text), font: digit.font)
                XCTAssertGreaterThanOrEqual(rendered.height, glyph.inkHeight - 1.1)
            }
            if letter.text == "က" {
                popup.track(CGPoint(x: start.x + 54, y: start.y))
                XCTAssertEqual(popup.selectedAlternate, "က္က")
            }
            let target = popup.subviews.compactMap { $0 as? UILabel }.first { !$0.isHidden && $0.text == LetterKey.label(for: expected) }
            guard let target else { return XCTFail("Missing \(expected)") }
            if expected == "ရ်္" { XCTAssertEqual(target.text, "ရ်္◌") }
            popup.track(target.convert(CGPoint(x: target.bounds.midX, y: target.bounds.midY), to: board))
            XCTAssertEqual(popup.selectedAlternate, expected)
            popup.dismiss()
        }
    }

    func testPendingAlternatesCancelWhenSourceMovesOrDisappears() async throws {
        let board = UIView(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        let key = KeyButton(title: "e")
        let letter = KeyboardLayout.letters(.english, shift: false)[0][2]
        key.letter = letter
        let original = CGRect(x: 100, y: 200, width: 35, height: 42)
        let popup = KeyPopup()

        for change in 0..<3 {
            board.frame.size.width = 400
            key.frame = original
            board.addSubview(key)
            popup.showAlternates(letter, for: key, in: board,
                                 start: CGPoint(x: original.midX, y: original.midY), expansionDelay: 0.04)
            switch change {
            case 0: board.frame.size.width = 300
            case 1: key.frame.origin.x += 10
            default: key.removeFromSuperview()
            }
            try await Task.sleep(nanoseconds: 150_000_000)
            XCTAssertNil(popup.superview)
            XCTAssertNil(popup.selectedAlternate)
        }

        // A layout change also cancels a menu that has already expanded.
        key.frame = original
        board.addSubview(key)
        let start = CGPoint(x: original.midX, y: original.midY)
        popup.showAlternates(letter, for: key, in: board, start: start, expansionDelay: 0.04)
        try await Task.sleep(nanoseconds: 150_000_000)
        key.frame.origin.y -= 20
        popup.track(start)
        XCTAssertNil(popup.selectedAlternate)
        XCTAssertNil(popup.superview)

        var transient: KeyButton? = KeyButton(title: "e")
        transient?.frame = original
        board.addSubview(transient!)
        popup.showAlternates(letter, for: transient!, in: board, start: start, expansionDelay: 0.04)
        transient?.removeFromSuperview()
        transient = nil
        try await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertNil(popup.selectedAlternate)
        XCTAssertNil(popup.superview)
    }

    /// Render labels separately on a padded, transparent surface. Checking the
    /// pixels catches fallback-glyph clipping that UILabel.frame cannot reveal.
    private func ink(of label: UILabel, in key: UIView, minimumAlpha: UInt8 = 0) throws -> CGRect {
        let labels = key.subviews.compactMap { $0 as? UILabel }
        let hidden = labels.map(\.isHidden)
        labels.forEach { $0.isHidden = $0 !== label }
        defer { for (label, state) in zip(labels, hidden) { label.isHidden = state } }
        let padding: CGFloat = 20, scale: CGFloat = 3
        let width = Int((key.bounds.width + padding * 2) * scale)
        let height = Int((key.bounds.height + padding * 2) * scale)
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                             bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: padding, y: padding)
        key.layer.render(in: context)
        let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        var minX = width, minY = height, maxX = -1, maxY = -1
        for y in 0..<height {
            // Muted, scaled hints have faint antialiased dotted-circle pixels,
            // especially at iPad's 2× backing scale. They still belong to the glyph.
            for x in 0..<width where bytes[(y * width + x) * 4 + 3] > minimumAlpha {
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        XCTAssertGreaterThanOrEqual(maxX, minX, "Missing glyph: \(label.text ?? "")")
        return CGRect(x: CGFloat(minX) / scale - padding, y: CGFloat(minY) / scale - padding,
                      width: CGFloat(maxX - minX + 1) / scale, height: CGFloat(maxY - minY + 1) / scale)
    }

    func testEmojiCommaKeepsInkBetweenFaceAndKeyEdge() throws {
        for comma in [",", "၊"] {
            let key = KeyButton(title: comma)
            key.surface = .transparent
            key.layer.shadowOpacity = 0
            key.showEmojiShortcut()
            let label = try XCTUnwrap(key.subviews.compactMap { $0 as? UILabel }.first)
            let face = try XCTUnwrap(key.subviews.compactMap { $0 as? UIImageView }.first { $0.image != nil })
            for (height, percent) in [(41, 100), (41, 150), (24, 150), (32, 75)] {
                key.frame = CGRect(x: 0, y: 0, width: 36, height: CGFloat(height))
                key.updateSizing(scale: 1, labelPercent: percent)
                key.layoutIfNeeded()
                face.isHidden = true
                let glyph = try ink(of: label, in: key, minimumAlpha: 32)
                face.isHidden = false
                XCTAssertGreaterThan(glyph.minY, face.frame.maxY, comma)
                XCTAssertLessThan(glyph.maxY, key.bounds.maxY - 0.5, comma)
            }
        }
    }

    func testWordSuggestionsFitTogetherAndKeepTheLiteralOnNarrowRows() throws {
        let row = SuggestionRow()
        let titles = ["မြန်မာနိုင်ငံတော်", "မ", "မြန်မာနိုင်ငံသား"]
        let buttons = titles.enumerated().map { index, title in
            let button = SuggestionButton(type: .system)
            row.add(button, choice: Completion(title: title, suffix: "", action: index == 2 ? .keep : .append), size: 16)
            return button
        }
        for width: CGFloat in [400, 160, 400] {
            row.frame = CGRect(x: 0, y: 0, width: width, height: 44)
            row.layoutIfNeeded()
            let visible = buttons.filter { !$0.isHidden }.sorted { $0.frame.minX < $1.frame.minX }
            XCTAssertEqual(visible, width == 160 ? [buttons[0], buttons[2]] : [buttons[1], buttons[0], buttons[2]])
            XCTAssertEqual(Set(visible.map { $0.titleLabel?.font.pointSize }).count, 1)
            for button in visible {
                let label = try XCTUnwrap(button.displayedLabel)
                XCTAssertGreaterThanOrEqual(label.font.pointSize, 14)
                XCTAssertTrue(button.bounds.inset(by: button.visualInsets).contains(label.frame))
                XCTAssertTrue(row.hitTest(button.center, with: nil) === button)
            }
            for (left, right) in zip(visible, visible.dropFirst()) {
                let a = left.convert(try XCTUnwrap(left.displayedLabel).frame, to: row)
                let b = right.convert(try XCTUnwrap(right.displayedLabel).frame, to: row)
                XCTAssertGreaterThanOrEqual(b.minX - a.maxX, 10)
            }
        }

        row.clear()
        let ranked = ["international", "internationally", "internationalization"].map { title in
            let button = SuggestionButton(type: .system)
            row.add(button, choice: Completion(title: title, suffix: ""), size: 17)
            return button
        }
        row.frame.size.width = 260
        row.layoutIfNeeded()
        XCTAssertEqual(ranked.filter { !$0.isHidden }, Array(ranked.prefix(2)))
        XCTAssertEqual(ranked.first?.titleLabel?.font.pointSize, 17)
    }

    func testLongArithmeticPreviewsFitNarrowSlotsAndExpandWithMoreRoom() throws {
        let context = HostContext(document: UUID(), before: "၁၂၃၄၅၆၇၈၉၀-၀.၂၅=", after: nil, selection: nil)
        let calculation = try XCTUnwrap(ArithmeticSuggestion(at: context))
        for choice in calculation.completions {
            let button = SuggestionButton(type: .system)
            button.showArithmetic(choice, font: .systemFont(ofSize: 16))
            button.visualInsets = UIEdgeInsets(top: 10, left: 0, bottom: 5, right: 0)
            for width in [CGFloat(103), 500, 110] {
                button.frame = CGRect(x: 0, y: 0, width: width, height: 48)
                button.layoutIfNeeded()
                let label = try XCTUnwrap(button.displayedLabel)
                let title = try XCTUnwrap(label.text)
                if width == 500 { XCTAssertEqual(title, choice.title) }
                else if choice.action == .equation { XCTAssertTrue(title.hasSuffix("=…"), title) }
                else { XCTAssertTrue(title.hasPrefix("≈၁."), title) }
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: title, attributes: [.font: label.font!]))
                let fullInk = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
                let rendered = try ink(of: label, in: button)
                XCTAssertTrue(button.bounds.inset(by: button.visualInsets).contains(rendered), title)
                if fullInk.width <= width - 8 {
                    XCTAssertEqual(rendered.width, fullInk.width, accuracy: 1.5, title)
                    XCTAssertEqual(rendered.height, fullInk.height, accuracy: 1.5, title)
                }
            }
        }
    }

    func testAllDefaultHintsKeepTheirFullGlyphsInsideKeys() throws {
        let regional = RegionalLanguage.allCases.flatMap { $0.rows(shift: false, numberRow: false).flatMap { $0 } }
            + [RegionalLanguage.monRa()]
        let keys = KeyboardLayout.letters(.burmese, shift: false).flatMap { $0 }
            + regional
            + KeyboardLayout.letters(.burmese, shift: true).flatMap { $0 }
            + KeyboardLayout.letters(.burmese, shift: true, numberRow: true).flatMap { $0 }
            + KeyboardLayout.letters(.english, shift: false).flatMap { $0 }
            + KeyboardLayout.letters(.english, shift: true).flatMap { $0 }
            + KeyboardLayout.numberKeys(.burmese, punctuation: false)
            + [KeyboardLayout.period, KeyboardLayout.burmesePeriod(), KeyboardLayout.burmesePeriod(regional: .shan)]
        for (width, height, scale, percent) in [(CGFloat(25), CGFloat(41), CGFloat(1), 100),
                                                 (39, 43, 1, 100), (32, 28, 1, 100), (70, 24, 1, 100), (95, 60, 1.3, 100),
                                                 (28, 41, 1, 150), (70, 24, 1, 150), (95, 60, 1.3, 150)] {
            for letter in keys where !letter.alternatives.isEmpty {
                let description = "\(letter.text), \(width) × \(height), scale \(scale)"
                let key = KeyButton(title: LetterKey.label(for: letter.text))
                key.frame = CGRect(x: 0, y: 0, width: width, height: height)
                key.overrideUserInterfaceStyle = .light
                key.surface = .transparent
                key.layer.borderWidth = 0
                key.layer.shadowOpacity = 0
                key.updateSizing(scale: scale, labelPercent: percent)
                key.letter = letter
                key.showAlternativeHint(true)
                key.layoutIfNeeded()
                let labels = key.subviews.compactMap { $0 as? UILabel }
                XCTAssertEqual(labels.count, 2, description)
                let main = try ink(of: XCTUnwrap(labels.first), in: key)
                let hint = try ink(of: XCTUnwrap(labels.last), in: key)
                XCTAssertTrue(key.bounds.insetBy(dx: -0.5, dy: -0.5).contains(main), description)
                XCTAssertTrue(key.bounds.contains(hint), description)
                if main.intersects(hint) {
                    // Faint antialiasing fringes may meet without the visible
                    // characters overlapping. Use solid ink for that distinction.
                    let visibleMain = try ink(of: XCTUnwrap(labels.first), in: key, minimumAlpha: 32)
                    let visibleHint = try ink(of: XCTUnwrap(labels.last), in: key, minimumAlpha: 32)
                    XCTAssertFalse(visibleMain.intersects(visibleHint), description)
                }
                for (label, rendered) in zip(labels, [main, hint]) {
                    let line = CTLineCreateWithAttributedString(NSAttributedString(string: label.text ?? "",
                                                                                  attributes: [.font: label.font!]))
                    let fullInk = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
                    // Keep the clipping lower bound strict. Native backing-scale
                    // rasterization plus this 3× export can add a faint outer halo.
                    XCTAssertGreaterThanOrEqual(rendered.width, fullInk.width * label.transform.a - 1.1, description)
                    XCTAssertLessThanOrEqual(rendered.width, fullInk.width * label.transform.a + 2, description)
                    XCTAssertGreaterThanOrEqual(rendered.height, fullInk.height * label.transform.d - 1.1, description)
                    XCTAssertLessThanOrEqual(rendered.height, fullInk.height * label.transform.d + 2, description)
                }
            }
        }
    }

    func testEnglishLetterLabelsStayAlignedWhenHintsAreOn() throws {
        for (size, percent) in [(CGSize(width: 35, height: 42), 100), (CGSize(width: 32, height: 28), 150)] {
            var scales: [CGFloat] = []
            for letter in [false, true].flatMap({ KeyboardLayout.letters(.english, shift: $0).joined() }) {
                let key = KeyButton(title: letter.text, labelPercent: percent)
                key.frame = CGRect(origin: .zero, size: size)
                key.letter = letter
                key.showAlternativeHint(true)
                key.layoutIfNeeded()
                let label = try XCTUnwrap(key.subviews.compactMap { $0 as? UILabel }.first { $0.text == letter.text })
                XCTAssertEqual(label.center.x, key.bounds.midX, accuracy: 0.5, letter.text)
                XCTAssertEqual(label.center.y, key.bounds.midY, accuracy: 0.5, letter.text)
                scales.append(label.transform.d)
            }
            XCTAssertEqual(scales.max(), scales.min())
        }
    }

    func testBurmeseHintsPreserveBaselineAcrossUpperAndLowerMarks() throws {
        let letters = KeyboardLayout.letters(.burmese, shift: false)
            + KeyboardLayout.letters(.burmese, shift: true, numberRow: true)
        for size in [CGSize(width: 35, height: 42), CGSize(width: 32, height: 28)] {
            var baselines: [CGFloat] = []
            for letter in letters.joined() {
                let key = KeyButton(title: LetterKey.label(for: letter.text))
                key.frame = CGRect(origin: .zero, size: size)
                key.letter = letter
                let label = try XCTUnwrap(key.subviews.compactMap { $0 as? UILabel }.first)
                for hints in [false, true] {
                    key.showAlternativeHint(hints)
                    key.layoutIfNeeded()
                    let fontCenter = (label.font.ascender + label.font.descender) / 2
                    baselines.append(label.center.y + fontCenter * label.transform.d)
                }
            }
            XCTAssertEqual(baselines.max()! - baselines.min()!, 0, accuracy: 0.5)
        }
    }
}
#endif
