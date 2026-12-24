# Reporting a security issue

If you find a way for MBoard to disclose typing or dictation audio/text, expose learned choices, keep recording beyond the intended microphone lifecycle, or change text outside the intended selection, please report it privately. On GitHub, use **Security → Report a vulnerability** when that option is available. You can also email the maintainer at [eimg@fairwayweb.com](mailto:eimg@fairwayweb.com).

Include the affected version or commit, the iOS, iPadOS or Android version, the host app, and steps that reproduce the issue using invented text. Omit private messages, credentials, and signing files. Ordinary layout or suggestion-quality reports can follow the [contributing guide](CONTRIBUTING.md#report-a-typing-issue).

## MBoard Pro

Report unexpected Pro activation, recording after dismissal, uploads without an explicit action, or service access after revocation through the private channel above. Include the platform, build, approximate time with time zone, and which action you chose. Use invented examples. Never send invitation codes, signed requests, device keys, clipboard contents, or real recordings.

For changes to service access, check signed activation, single-use challenges, authorization before each inference step, expiry, revocation, replay rejection, and rate and spend controls with synthetic inputs in isolation. Verify that a preference or device pairing alone cannot authorize inference. Use simulated provider responses to check that disallowed routes receive no content and failures preserve the local draft. Use the [server test guide](server/README.md#run-the-tests) for isolated checks. Keep live configuration, deployment scripts, credentials, registration data and backups outside the public repository.
