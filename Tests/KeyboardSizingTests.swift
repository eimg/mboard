import XCTest
@testable import MBoardCore

final class KeyboardSizingTests: XCTestCase {
    private func sizing(pad: Bool = true, width: CGFloat = 1032, height: CGFloat = 1376,
                        compact: Bool = false, language: Language = .burmese, numbers: Bool = false,
                        style: KeyboardHeight = .default, theme: KeyboardTheme = .system) -> KeyboardSizing {
        KeyboardSizing(isPad: pad, width: width, availableHeight: height, compact: compact,
                       language: language, numberRow: numbers, heightStyle: style, theme: theme)
    }

    func testLongTranslationUsesOnePortraitHeightWithRoomForHost() {
        let phone = sizing(pad: false, width: 430, height: 932)
        XCTAssertEqual(phone.translationGrowth, 60)
        let themed = sizing(pad: false, width: 430, height: 932, theme: .builtIn(.jade))
        XCTAssertEqual(KeyboardSizing.topInset + themed.typingHeight + 2 * themed.verticalThemeInset
                       + themed.translationGrowth, 345)
        XCTAssertEqual(sizing(pad: false, width: 430, height: 932, numbers: true).translationGrowth, 0)
        XCTAssertEqual(sizing(pad: false, width: 430, height: 932, style: .taller).translationGrowth, 0)
        XCTAssertEqual(sizing(pad: false, width: 430, height: 480).translationGrowth, 0)
        XCTAssertEqual(sizing(pad: false, width: 932, height: 430, compact: true).translationGrowth, 0)
        XCTAssertEqual(sizing(width: 600, height: 550).translationGrowth, 0)
        XCTAssertEqual(sizing().translationGrowth, 0)
    }

    func testTranslationHonorsTallerEvenWhenTheWindowCapsKeyGrowth() {
        for language in [Language.burmese, .english] {
            let normal = sizing(pad: false, width: 320, height: 568, language: language)
            let taller = sizing(pad: false, width: 320, height: 568, language: language, style: .taller)
            XCTAssertGreaterThan(normal.translationGrowth, 0)
            XCTAssertGreaterThan(taller.typingHeight, normal.typingHeight)
            XCTAssertEqual(taller.translationGrowth, 0)
            XCTAssertEqual(sizing(pad: false, width: 320, height: 568, language: language, numbers: true).translationGrowth, 0)
        }
    }

    func testThemePaddingUsesOnlySpareHeight() {
        let system = sizing()
        XCTAssertEqual(system.verticalThemeInset, 0)
        for theme in KeyboardTheme.builtIns where theme != .system {
            let colored = sizing(theme: theme)
            XCTAssertEqual(colored.verticalThemeInset, 4)
            XCTAssertEqual(colored.typingHeight, system.typingHeight)
            XCTAssertEqual(colored.keyScale, system.keyScale)
        }
        let short = sizing(pad: false, width: 375, height: 667, language: .english,
                           numbers: true, style: .taller, theme: .builtIn(.jade))
        XCTAssertEqual(short.verticalThemeInset, 0)
        let compact = sizing(pad: false, width: 844, height: 390, compact: true, theme: .builtIn(.jade))
        XCTAssertEqual(compact.verticalThemeInset, 2)
    }

    func testHeightPreferenceDefaultsAndReloadsSavedChoices() throws {
        let name = "KeyboardHeightTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(KeyboardHeight(defaults: defaults), .default)
        for style in KeyboardHeight.allCases {
            defaults.set(style.rawValue, forKey: KeyboardHeight.preferenceKey)
            XCTAssertEqual(KeyboardHeight(defaults: defaults), style)
        }
        defaults.set("unknown", forKey: KeyboardHeight.preferenceKey)
        XCTAssertEqual(KeyboardHeight(defaults: defaults), .default)
    }

    private func keyHeight(_ value: KeyboardSizing, language: Language, numbers: Bool) -> CGFloat {
        let rows: CGFloat = (language == .english ? 4 : 5) + (numbers ? 1 : 0)
        let fixed = KeyboardSizing.toolbarHeight + 2 * KeyboardSizing.rowSpacing + 4
            + (rows - 2) * KeyboardSizing.rowSpacing
        return (value.typingHeight - fixed) / rows
    }

    func testTallerGrowsKeysTwentyPercentWithoutScalingLabels() {
        for pad in [false, true] {
            let width: CGFloat = pad ? 1032 : 430
            let height: CGFloat = pad ? 1376 : 932
            for language in [Language.english, .burmese] {
                for numbers in [false, true] {
                    let standard = sizing(pad: pad, width: width, height: height, language: language, numbers: numbers)
                    let tall = sizing(pad: pad, width: width, height: height, language: language, numbers: numbers, style: .taller)
                    XCTAssertEqual(keyHeight(tall, language: language, numbers: numbers),
                                   keyHeight(standard, language: language, numbers: numbers) * 1.20, accuracy: 0.01)
                    XCTAssertEqual(tall.keyScale, standard.keyScale)
                }
                let plain = sizing(pad: pad, width: width, height: height, language: language, style: .taller)
                let numbers = sizing(pad: pad, width: width, height: height, language: language, numbers: true, style: .taller)
                XCTAssertEqual(keyHeight(plain, language: language, numbers: false),
                               keyHeight(numbers, language: language, numbers: true), accuracy: 0.5)
            }
        }
    }

    func testTallerRespectsCompactAndShortWindowLimits() {
        for pad in [false, true] {
            for language in [Language.english, .burmese] {
                for numbers in [false, true] {
                    let compact = sizing(pad: pad, compact: true, language: language, numbers: numbers)
                    XCTAssertEqual(sizing(pad: pad, compact: true, language: language, numbers: numbers,
                                          style: .taller).typingHeight, compact.typingHeight)
                    for height: CGFloat in [0, 400, 667, 820, 900, 1032, 1376] {
                        let standard = sizing(pad: pad, height: height, language: language, numbers: numbers)
                        let tall = sizing(pad: pad, height: height, language: language, numbers: numbers, style: .taller)
                        XCTAssertGreaterThanOrEqual(tall.typingHeight, standard.typingHeight)
                        let reserved = KeyboardSizing.topInset + KeyboardSizing.emojiSearchResultsHeight
                            - KeyboardSizing.toolbarHeight
                        XCTAssertLessThanOrEqual(tall.typingHeight + reserved,
                                                max(standard.typingHeight + reserved, height * (pad ? 0.55 : 0.70)) + 0.01)
                        XCTAssertEqual(tall.keyScale, standard.keyScale)
                    }
                }
            }
        }
    }

    func testSmallPhoneLimitsExtraHeightBeforeOpeningEmojiSearch() {
        let standard = sizing(pad: false, width: 375, height: 667, language: .english, numbers: true)
        let tall = sizing(pad: false, width: 375, height: 667, language: .english, numbers: true, style: .taller)
        XCTAssertGreaterThan(tall.typingHeight, standard.typingHeight)
        XCTAssertLessThan(keyHeight(tall, language: .english, numbers: true),
                          keyHeight(standard, language: .english, numbers: true) * 1.20)
        XCTAssertEqual(KeyboardSizing.topInset + tall.typingHeight + KeyboardSizing.emojiSearchResultsHeight
                       - KeyboardSizing.toolbarHeight, 667 * 0.70, accuracy: 0.01)
        XCTAssertEqual(sizing(pad: false, height: 0, style: .taller).typingHeight,
                       sizing(pad: false, height: 0).typingHeight)
    }

    func testPhonesAndNarrowOrShortTabletWindowsKeepExistingSizes() {
        for language in [Language.english, .burmese] {
            for numbers in [false, true] {
                let expected: CGFloat = 275 + (numbers ? (language == .english ? 58 : 47) : 0)
                for value in [sizing(pad: false, language: language, numbers: numbers),
                              sizing(width: 430, language: language, numbers: numbers),
                              sizing(width: 600, language: language, numbers: numbers),
                              sizing(height: 500, language: language, numbers: numbers),
                              sizing(height: 0, language: language, numbers: numbers)] {
                    XCTAssertEqual(value.typingHeight, expected)
                    XCTAssertEqual(value.keyScale, 1)
                }
                let compact = sizing(compact: true, language: language, numbers: numbers)
                XCTAssertEqual(compact.typingHeight, numbers ? 223 : 199)
                XCTAssertEqual(compact.keyScale, 1)
            }
        }
    }

    func testFullWidthTabletsEnlargeTargetsAndLabelsGradually() {
        let mini = sizing(width: 744, height: 1133)
        let large = sizing()
        XCTAssertGreaterThan(mini.typingHeight, 300)
        XCTAssertGreaterThan(large.typingHeight, mini.typingHeight)
        XCTAssertGreaterThan(large.keyScale, mini.keyScale)
        XCTAssertGreaterThan(mini.keyScale, 1)
        XCTAssertLessThanOrEqual(large.keyScale, 1.3)
        XCTAssertEqual(sizing(width: 1600).typingHeight, large.typingHeight)
    }

    func testNumberRowPreservesEnlargedLetterHeightWithRoomAvailable() {
        for language in [Language.english, .burmese] {
            let plain = sizing(language: language)
            let numbers = sizing(language: language, numbers: true)
            let rows: CGFloat = language == .english ? 4 : 5
            // Toolbar, its two adjacent gaps, bottom inset and inter-key gaps.
            let fixed: CGFloat = KeyboardSizing.toolbarHeight + 2 * KeyboardSizing.rowSpacing + 4
            let plainKey = (plain.typingHeight - fixed - (rows - 2) * KeyboardSizing.rowSpacing) / rows
            let numberKey = (numbers.typingHeight - fixed - (rows - 1) * KeyboardSizing.rowSpacing) / (rows + 1)
            XCTAssertEqual(numberKey, plainKey, accuracy: 0.5)
            XCTAssertEqual(numbers.keyScale, plain.keyScale)
        }
    }

    func testShorterTabletScenesLeaveRoomForHostAndEmojiSearch() {
        for height: CGFloat in [820, 900, 1032] {
            for language in [Language.english, .burmese] {
                for numbers in [false, true] {
                    let value = sizing(width: 1376, height: height, language: language, numbers: numbers)
                    let withSearch = KeyboardSizing.topInset + value.typingHeight
                        + KeyboardSizing.emojiSearchResultsHeight - KeyboardSizing.toolbarHeight
                    XCTAssertLessThanOrEqual(withSearch, height * 0.55 + 0.01)
                    XCTAssertGreaterThanOrEqual(value.keyScale, 1)
                }
            }
        }
    }
}
