# Third-party notices

MBoard’s original code is distributed under the [MIT license](LICENSE). The following materials have separate terms.

| Material | Source and use | Included notice |
| --- | --- | --- |
| Burmese speech model and vocabulary | [Freococo](https://huggingface.co/freococo/myanmar_asr), with [ONNX export by thura2](https://huggingface.co/thura2/freococo-myanmar-asr-onnx). MBoard modifies the graph for the keyboard using 4-bit matrix weights and FP16 convolution weights, and serializes it as ORT. | [Apache License 2.0](Dictation/Model-LICENSE.txt) and [attribution](Dictation/Attribution.txt) |
| Speech inference runtime | A minimal static build of [ONNX Runtime 1.24.2](https://github.com/microsoft/onnxruntime/tree/v1.24.2) by Microsoft. | [MIT License](Dictation/Runtime-LICENSE.txt) and [notices](Dictation/Runtime-Notices.txt) |
| Speech integration | Recognition and audio conversion adapted from [MSpeech](https://github.com/eimg/mspeech). | [MIT License](Dictation/MSpeech-LICENSE.txt) |
| English next-word suggestions | MBoard derives its frequency table from 41,515 sentences in the November 28, 2026 English CC0 export. [Tatoeba English downloads](https://downloads.tatoeba.org/exports/per_language/eng/) | [CC0 1.0 Universal](https://creativecommons.org/publicdomain/zero/1.0/) |
| Burmese dictionary | MBoard indexes entries from the [ICU 78.1 Burmese word-break dictionary](https://github.com/unicode-org/icu/blob/release-78.1/icu4c/source/data/brkitr/dictionaries/burmesedict.txt) for prefix completion. The dictionary credits the Myanmar Karen Word Lists project. | [Unicode and Myanmar Karen Word Lists notices](Core/Resources/BurmeseWords-LICENSE.txt) |
| Emoji catalog and search terms | The keyboard’s emoji table uses [Unicode Emoji 17.0](https://www.unicode.org/Public/17.0.0/emoji/emoji-test.txt) and CLDR 48 [annotations](https://github.com/unicode-org/cldr/tree/release-48/common/annotations) and [derived annotations](https://github.com/unicode-org/cldr/tree/release-48/common/annotationsDerived) for English and Burmese search. iOS renders the glyphs; MBoard bundles no vendor emoji artwork. | [Unicode license and CLDR notice](Keyboard/Resources/Unicode-LICENSE.txt) |
| Embedded Burmese speech model and vocabulary | [freococo’s Myanmar ASR model](https://huggingface.co/freococo/myanmar_asr), with an [ONNX export by thura2](https://huggingface.co/thura2/freococo-myanmar-asr-onnx). MBoard converts the pinned export to a file-backed ORT model with 4-bit MatMul weights and FP16 convolution weights for offline keyboard recognition. | [Apache License 2.0](Dictation/Model-LICENSE.txt) and [attribution](Dictation/Attribution.txt) |
| ONNX Runtime | Microsoft’s ONNX Runtime 1.24.2, built as a minimal static XCFramework for the embedded model’s operators. | [MIT license](Dictation/Runtime-LICENSE.txt) and [third-party notices](Dictation/Runtime-Notices.txt) |
| Adapted speech recognition and audio conversion code | Code adapted from [MSpeech](https://github.com/eimg/mspeech) for the embedded recognizer. The separate MSpeech app remains an optional companion. | [MSpeech MIT license](Dictation/MSpeech-LICENSE.txt) |

The speech model and runtime are generated build assets excluded from Git. The keyboard bundles them with the vocabulary and dictation attribution/license files. See [Build from source](CONTRIBUTING.md#build-from-source) for the pinned preparation scripts; installed users do not download a model when enabling dictation.

MBoard's [reviewed corrections](Dictionary/corrections.tsv) include 13 entries where visarga (U+1038) preceded asat (U+103A). To reuse the [word list](Core/Resources/BurmeseWords.txt), distribute its [license and attribution notices](Core/Resources/BurmeseWords-LICENSE.txt) with it. See the [maintenance instructions](CONTRIBUTING.md#maintain-the-burmese-word-list) to contribute words or rebuild the list.

Regenerate the emoji table with `python3 Scripts/generate_emoji.py --cache /tmp/mboard-emoji-sources`. The generator pins source versions and SHA-256 checksums, retains fully qualified sequences and merges English/Burmese annotations without variation selectors in lookup keys. Add `--offline` to use an already downloaded, verified cache. The curated ordering and supplemental search aliases are MBoard’s original data under its MIT license.

The Android Gboard screenshots under `references/` document observed layouts and interactions. They are development references, are excluded from MBoard’s MIT license, and are not bundled in the app. Gboard is a trademark of Google.

## Voice Notes

The speech logo, recorder, history, shortcuts and model management use [MSpeech](https://github.com/eimg/mspeech) under its [MIT license](Dictation/MSpeech-LICENSE.txt). Voice Notes uses the unmodified Freococo ONNX export and the full Microsoft ONNX Runtime 1.24.2 under the licenses listed above. The optional Nara SAR and Raj downloads and the bundled Raj inference runtime have separate notices.

- [Nara SAR and Meta omniASR](VoiceNotes/Resources/Nara-NOTICE.txt)
- [Raj 0.6B and Qwen3-ASR](VoiceNotes/Resources/Raj-NOTICE.txt)
- [llama.cpp and ggml](VoiceNotes/Resources/RajRuntime-LICENSE.txt)
