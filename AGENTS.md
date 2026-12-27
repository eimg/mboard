# MBoard

Read [the product specification](PROJECT_SPEC.md) before changing keyboard behavior. Keep it aligned with implementation decisions and limitations. Use [the contributing guide](CONTRIBUTING.md) for tests.

On the maintainer’s Mac, follow `~/AGENTS.md` for developer network access and restoration. Preserve optional PATH settings. The iOS project uses Swift and UIKit. The native Android project uses Kotlin and Gradle. Neither requires Fairway services. See [the Android specification](android/ANDROID_SPEC.md) and [test guide](android/README.md#build) for Android changes.

Use a simulator or disposable Android emulator for routine validation. Install on a physical device when the maintainer requests it.

For every iOS and iPadOS UI change, allow extra line spacing wherever Burmese can wrap, including mixed-language text, user input, previews, hints and errors in the app and keyboard. Tall vowel signs and stacked consonants need clearance above and below each line. Reuse [MyanmarTypography](Shared/MyanmarTypography.swift) or [makeGuideTextView](App/GuideTextView.swift) and scale spacing with Dynamic Type. Let text wrap and grow or scroll. Check stacked marks on adjacent lines at narrow widths and larger text sizes. Keep the underlying text unchanged.

On iOS, WebKit microphone capture is a required part of direct keyboard dictation. Preserve and test this path when changing dictation; keep the offline embedded model and in-keyboard experience working. MSpeech is an additional supported workflow.

For either store, follow the [store copy guide](CONTRIBUTING.md#store-copy). Keep the existing description concise and limit private reviewer notes to current access, a short test and required disclosures.

Finish commit-and-push work on `main` with a clean working tree and verify that `origin/main` matches.

## Keeping tests focused

- Run affected core tests and a small smoke check for routine changes. Add the relevant integration flow for a feature change. Reserve the broader device, download, stress and export checks for releases or changes to those paths.
- Identify the failure a permanent test would catch. Extend a nearby fixture or table first. Add a separate case when a distinct risk needs its own setup or diagnosis.
- Keep independent coverage for Burmese composition, host edits and Undo, privacy boundaries, microphone ownership, offline inference, migrations and recovery of recordings and notes.
- Keep UI tests for platform integration and representative workflows. MBoard owns keyboard, shortcut and tab interactions. Standalone MSpeech covers its full recorder and model selection. Verify both apps when changing shared formats.
- Retire superseded cases and temporary screenshots with the change. Avoid freezing incidental wording, colors or exact frames. Keep assertions for accessibility, meaningful limits and safety prompts. Keep store and export images opt-in. Update the test guides when changing coverage.
