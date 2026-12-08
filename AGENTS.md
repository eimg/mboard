# MBoard

Read [the product specification](PROJECT_SPEC.md) before changing keyboard behavior. Keep it aligned with implementation decisions and limitations. Use [the contributing guide](CONTRIBUTING.md) for tests.

On the maintainer’s Mac, follow `~/AGENTS.md` for developer network access and restoration. Preserve optional PATH settings. MBoard is native Swift/UIKit and requires no Fairway services.

Use a simulator for routine validation. Install on a physical device when the maintainer requests it.

WebKit microphone capture is a required part of direct keyboard dictation. Preserve and test this path when changing dictation; keep the offline embedded model and in-keyboard experience working. MSpeech is an additional supported workflow.

Finish commit-and-push work on `main` with a clean working tree and verify that `origin/main` matches.
