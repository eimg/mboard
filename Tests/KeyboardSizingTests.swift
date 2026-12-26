import XCTest
@testable import MBoardCore

final class KeyboardSizingTests: XCTestCase {
    private func sizing(pad: Bool = true, width: CGFloat = 1032, height: CGFloat = 1376,
                        compact: Bool = false, language: Language = .burmese, numbers: Bool = false,
                        style: KeyboardHeight = .default, theme: KeyboardTheme = .system) -> KeyboardSizing {
        KeyboardSizing(isPad: pad, width: width, availableHeight: height, compact: compact,
                       language: language, numberRow: numbers, heightStyle: style, theme: theme)
    }

    func testPositionYieldsToShortAndNarrowWindowsWithoutLosingTheSavedSide() {
        let position = DockPosition(lift: 80, width: 50, alignment: 100)
        for width: CGFloat in [240, 360, 768] {
            let margins = position.margins(in: width)
            XCTAssertEqual(margins.right, 0)
            XCTAssertGreaterThanOrEqual(width - margins.left, min(300, width))
        }
        XCTAssertEqual(position.margins(in: 768).left, 384)
        XCTAssertEqual(DockPosition.liftLimit(availableHeight: 390, content: 275, pad: false), 0)
        XCTAssertEqual(DockPosition.liftLimit(availableHeight: 800, content: 410, pad: true), 30)
        XCTAssertEqual(DockPosition.liftLimit(availableHeight: 844, content: 285, pad: false), 80)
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
                        let other = sizing(pad: pad, height: height,
                                           language: language == .english ? .burmese : .english,
                                           numbers: numbers, style: .taller)
                        XCTAssertEqual(tall.typingHeight, other.typingHeight)
                    }
                }
            }
        }
    }

    func testPhonesAndNarrowOrShortTabletWindowsKeepExistingSizes() {
        for language in [Language.english, .burmese] {
            for numbers in [false, true] {
                let expected: CGFloat = numbers ? 322 : 275
                let reference = sizing(pad: false, language: language)
                for value in [sizing(pad: false, language: language, numbers: numbers),
                              sizing(width: 430, language: language, numbers: numbers),
                              sizing(width: 600, language: language, numbers: numbers),
                              sizing(height: 500, language: language, numbers: numbers),
                              sizing(height: 0, language: language, numbers: numbers)] {
                    XCTAssertEqual(value.typingHeight, expected, accuracy: 0.01)
                    XCTAssertEqual(value.letterKeyHeight, reference.letterKeyHeight, accuracy: 0.5)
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
