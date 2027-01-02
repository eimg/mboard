# MBoard Pro service

This is the Python backend for optional online voice typing and writing in MBoard on iOS and Android. Ordinary typing and offline dictation work independently. The shipped apps connect to the MBoard service. A separate deployment needs its own app builds, signing identities and domain.

## Run the tests

From this directory, with [uv](https://docs.astral.sh/uv/), Python 3.12 and JDK 21 on macOS or Linux, run the following commands in a shell without deployment settings. The Gradle wrapper builds only the server helper.

```sh
uv venv --python 3.12
uv pip install -r requirements.txt
../android/gradlew -p verifier --no-daemon installDist
.venv/bin/python -B -m unittest
```

The tests generate temporary signing keys and mock provider responses. They need no invitation, production database, phone or API key. They cover registration, proof checks, replay rejection, suspension during reactivation, recovery grants after the redemption deadline, request and spending limits, queue recovery, provider selection and content handling.

For an optional one-minute load check, run `.venv/bin/python -B load_check.py`. It simulates a burst and then 5,000 actions from 1,000 installations. All traffic stays in the process. Timing includes simulated upstream delays. The results describe the local worker only.

## Shared mobile prompts

OpenAI Compatible sends Chat Completions directly to the user’s endpoint. Both clients bundle [the same assets](../android/app/src/main/assets/ProPrompts) generated from `pilot.writing_messages`. The generator uses synthetic inputs and removes the final user message. Each client supplies that message at request time. The worker continues to handle the four preset providers.

The index also carries the command patterns and phrases from `intent.py` so both mobile clients can reject echoed instructions without retrying. After changing writing prompts or echo rules, run these commands from `server` and include the regenerated files in the app release. Remove any obsolete templates reported by the check.

```sh
.venv/bin/python -B mobile_prompts.py
.venv/bin/python -B mobile_prompts.py --check
.venv/bin/python -B -m unittest test_pilot.MobilePrompts
```

The mobile test checks for drift and keeps each file within 8 KiB. Direct clients reuse the first-pass messages. They omit provider-specific sampling settings and automatic retries. App updates deliver new templates without a prompt request or background refresh.

## Follow a request

- [pilot.py](pilot.py) defines the two public POST routes. It checks the signed host, route, timestamp, nonce and payload. It limits uploads, rejects replays and rechecks access before each paid call.
- [enrollment.py](enrollment.py) handles invitation checks, one-time challenges and Apple App Attest. [android_attestation.py](android_attestation.py) verifies Android hardware proofs against the package, signer, verified boot state, certificate chain and current revocation information. Compare [the pinned roots](android-roots.json) with [Google’s Android attestation roots](https://android.googleapis.com/attestation/root) during maintenance.
- Deploy the matching server revision before releasing the clients. For 0.9.1, verify the ten-minute signing window, replay protection and HTTPS time check described below. For 0.9.0, deploy the enrollment and request limit changes together so automatic activation, BYOK registration without attestation, writing preferences, one-minute audio and longer drafts work with the new clients. [pilot.py](pilot.py) depends on the updated [intent.py](intent.py), [refine.py](refine.py), [voice_schema.py](voice_schema.py), [byok.py](byok.py) and [service_stats.py](service_stats.py). Refine, translation and Quick Reply share the `style` operation. The `Quick Reply` style (Auto) or an allowlisted variant such as `Quick Reply: Partner` returns a `replies` array of three distinct strings of up to 500 Unicode code points each instead of `text`. A malformed set fails as a whole. Use `Proofread` for corrections only. Older clients can still request `Gen Z`. Voice Instruction keeps the `intent` operation.
- Only `style` accepts an optional `preference` string. Clients limit each preference to 300 written units, counting a Burmese stack once. The clients and server separately cap it at 3,000 Unicode code points to bound combining sequences. New clients omit it for defaults. Older servers reject the field. Deploy the server first. The server passes it only in the final JSON user message alongside `draft` or `incoming`. The tests use mock providers to verify prompt separation, request validation and BYOK forwarding.
- [refine.py](refine.py) contains the tiered editing rules and per-style sampling temperatures. Only `Proofread` uses restrained error-only rules; practical styles (`Natural`, `Polite`, `Professional`, `Casual`, `Confident`, `Simpler`) freely rework phrasing while keeping facts honest; `Add Emojis` freely polishes and livens up the draft with expressive emoji; `Shorter`, `Longer` and `Formal` restructure aggressively; and creative styles (`Friendly`, `Funny`, `Sarcastic`, `Playful`, `Dramatic`, `Romantic`, `Poetic`, `Gen Z`) use higher temperatures and expressive prompts. For drafts containing Myanmar letters, the service adds Burmese guidance and examples of the selected style. The draft stays in the last JSON user message. A valid unchanged result never triggers another provider call.
- [voice_schema.py](voice_schema.py) defines request types, translation targets and models. [speech.py](speech.py) prepares audio in memory. [intent.py](intent.py) composes or edits text from spoken instructions, matches the requested style and checks for repeated instructions.
- [codes.py](codes.py) manages invitations. [clients.py](clients.py) lists installation usage and suspends or resumes one registration. Both are local commands. No HTTP administration API is needed.

## Signed request time

Activation, recovery, status, BYOK and processing requests accept signed Unix timestamps within 600 seconds of the server clock, inclusive at whole-second precision. Check before reading the body and again after signature verification. Upload time counts toward the window. Store each admitted nonce through the signed timestamp plus 600 seconds, including for a fast phone. Cleanup removes it after that deadline. One-time enrollment challenges still last three minutes. Quotas, invitation expiry and platform proof checks continue to use server time. The wider window also works with older clients.

Updated mobile clients read the HTTPS `Date` header from the front end’s empty `HEAD /` response (currently 404) and from signed request responses. Preserve the header, no-store policy and direct HTTPS connection if replacing the proxy. The time check needs no worker route, credentials or request body. Both clients use the sample for signatures only and leave the phone clock alone.

When upgrading a quota database from the 90-second window, the worker extends outstanding nonce expirations once and saves the earliest timestamp still covered by the old worker. This temporarily limits slow clocks until 510 seconds have elapsed. Restarts preserve the cutoff. If rolling back to the 90-second worker, keep the quota database. Before upgrading again after that worker has served requests, stop it and clear the singleton row in `replay_window` to start a fresh transition. Never clear the nonce table.

The private usage report includes `clock.activation.*` and `clock.voice_or_status.*` counters. `tolerated` counts signed requests that pass the clock checks outside the previous window, before any later authorization, replay or quota checks. `rejected` counts out-of-window timestamps at intake, before signature verification. `expired_during_upload` counts those outside the window after verification, and `before_upgrade` counts timestamps preceding the migration cutoff. Counts measure requests and can include retries or delays. They cannot establish a device's clock setting. No clock offsets, user identities or timestamps are added to reports.

## Client error messages

The apps use the HTTP status and an optional `X-MBoard-Error` response header. Preserve this header at the reverse proxy. With an older worker or an unknown or mismatched hint, clients fall back to the status and operation. The response body stays generic. The header only selects local copy. Never put provider messages, model IDs, keys, installation data or proof details into it.

| Status | Optional hint | Meaning |
| --- | --- | --- |
| 403 or 422 | `retry_registration` | Start a fresh registration attempt. The previous challenge is no longer usable. |
| 406 | `no_voice`, `no_text`, `no_models` | The catalog lacks a compatible option in one or both categories. |
| 406 | `voice_model`, `text_model`, `models` | One or both saved choices are unavailable. |
| 406 | `voice_request`, `text_request`, `catalog` | The provider rejected a request at this step. |
| 424 | `provider_access` | Access was denied. Check permissions before replacing the key. |
| 402 | `provider_quota` | The provider reported a billing or quota limit. |
| 503 | `provider_busy` | The provider rate-limited the request. |
| 503 | `voice_output`, `text_output` | The voice or writing step returned unusable output. Keep the existing recovery options. |

## BYOK access and quota

**Test Connection** completes the Personal device challenge, then signs a POST to `/v1/voice` with `op` set to `testKey`, `provider`, `key` and `providerPolicy: true`. Only provider metadata is requested. No audio, draft or inference is allowed during the test. A successful check does not establish a credit balance, permission to run every model or Burmese accuracy.

Invitation access and OpenRouter profiles with a missing or false `providerPolicy` use the original ZDR allowlists and safety retention checks. Older clients can still request `catalog` on `/v1/activate`. The full OpenRouter key test returns `catalog.zdr.voices` and `catalog.zdr.writings` for listed models on the ZDR allowlists. These lists describe policy eligibility. Each request still needs a live eligible endpoint. Updated clients save `providerPolicy: true` only when enabling new credentials after disclosure or confirming a model change outside those lists. A metadata check, a Reasoning edit or reactivation of saved credentials preserves the existing policy. Old workers reject the new field. Never retry as Managed.

The new catalog combines OpenRouter STT and chat endpoints or Hugging Face hosted ASR and live chat models. Cache only public lists for five minutes. OpenRouter authenticates with key metadata. Hugging Face authenticates with whoami-v2. OpenAI and Google Gemini use the caller’s model lists, filtered by supported API families. Account-specific results stay request-local. Before sending the key for each additional Gemini page, the worker rechecks the connection, service availability and installation grant. The shared HTTP client discards provider cookies between requests. Recheck both chosen models on status, including the eligible zero-retention routes for legacy profiles. Reject unavailable selections without substitution. HTTP 406 indicates a missing or incompatible selection. All provider hosts are fixed. No key goes in a URL. Filter credential echoes out of account-specific model lists and reject them in model selections and pagination tokens.

Deploy the worker before the new clients. The signed `personal` profile accepts a strict Boolean `reasoning`. Omission preserves the original provider request for older clients. Updated apps send the `X-MBoard-Reasoning-Default: off` header for personal requests. This selects Off for saved provider-policy profiles without a choice, keeping the original body compatible with an older worker. Only the signed profile can enable reasoning. Apps save the Boolean only for adjustable models advertised by the updated server. Once saved, this field requires the new worker. The optional `catalog.reasoning` map is keyed by exact writing model ID. Values are `optional` (Off disables), `minimum` (Off uses minimum effort) or `required` (fixed, no switch). Absent entries get no extra parameters. A true preference applies only to writing, including the second step of Voice Instruction. Gemini audio always requests the lowest known effort on updated clients. On legacy OpenRouter routes the bundled DeepSeek writing model honors the signed Boolean and defaults to Off. Keep ZDR, deny data collection and disable fallback regardless of the setting. Managed requests remain unchanged.

OpenRouter and Hugging Face use the existing cached model metadata. The server maps documented OpenAI and Gemini IDs directly because those model lists omit effort details. Recheck the [OpenRouter](https://openrouter.ai/docs/guides/best-practices/reasoning-tokens), [Hugging Face](https://huggingface.co/docs/inference-providers/en/hub-api), [OpenAI](https://developers.openai.com/api/docs/guides/reasoning) and [Gemini](https://ai.google.dev/gemini-api/docs/thinking) controls when adding support. Never retry paid calls to probe capabilities. Run `.venv/bin/python -B -m unittest test_pilot.PersonalPilot` to check omitted, Off and On requests with mock providers.

Sign both `personalChallenge` and `personalActivate` with the installation key. Omit the invitation and platform proof fields. The worker returns `attest: false` and accepts the single-use challenge for that key for up to three minutes. This registers the key for BYOK only. Deploy this worker before releasing the clients. They decline any BYOK challenge asking for hardware proof. The worker adds the separate `personal` public-key table on startup. Suspension, replay, burst, rolling and in-flight limits span both modes. Daily processing counters are separate. Only Managed requests reserve and settle service funds. The operator list includes both modes and reports Managed usage.

For Personal, wrap the existing `/v1/voice` payload in an object with `op` set to `personal`, the original payload in `request`, and `provider`, `voice`, `writing` and `key` in `personal`. Sign the entire body. Old servers reject this operation. Never retry as Managed. Keep proxy body capture, redirect following, debug logs, traces and request dumps off. The key only authenticates requests to the selected provider. Never ask for a management key.

Signed Managed status returns `quota.percent` based on both request count and spending including holds, `resetAt` in Unix seconds and a separate `shared` flag covering daily, monthly and applicable cohort limits. Actual operations must still fit their reservation. Only OpenRouter status uses GET `/api/v1/key` with the supplied inference key. Only numeric key limits, usage, normalized effective remaining USD and reset information are returned. Other providers return an empty quota object. No account balance is inferred. A 424 indicates an unusable key. Run `python -B -m unittest test_pilot.PersonalPilot` for offline proof, isolation, replay, quota and redaction checks.

### Gemini model discovery

Both mobile apps refresh the voice and text lists when a saved BYOK profile opens. The worker uses the caller’s paginated `/v1beta/models` response and requires `generateContent`. It accepts new Gemini family names and excludes known specialist models from discovery and inference. Google’s [model metadata](https://aistudio.google.com/api-reference/models) does not describe audio input support, so the two lists contain the same candidates. A new model may still reject audio. The worker prefers `gemini-3.5-flash-lite` when listed for initial setup. Saved selections stay unchanged.

## Pro request limits

Both platforms use mono 16 kHz PCM16. A single phrase or instruction can last 60 seconds (1,920,000 bytes). Continuous dictation still sends segments of at most 30 seconds. Allow 2,800,000 bytes at the proxy and worker for Base64, a JSON-escaped draft and an optional BYOK envelope. Keep the proxy body deadline above the 45-second worker upload deadline and allow time for queueing and processing. Activation retains its separate 52,000-byte and 10-second worker limits.

Drafts and individual results allow 10,000 Unicode code points. Quick Reply retains its three 500-code-point limits. Longer writing tasks can use up to 12,000 output tokens, subject to model and time limits. The worker doubles its spending reservation for audio over 30 seconds or a writing budget over 4,096 tokens. Reported costs replace those holds. Deploy the matching worker and proxy before the new clients.

The example allows 40 processing starts per rolling minute, 1,200 per UTC day and a Managed allowance of USD 1 per installation per UTC day. Recovery, unlocked Android and shared spending ceilings still apply.

## Operational history

Deploy [service_stats.py](service_stats.py) with the worker. It creates a separate SQLite file next to the quota database with the suffix `.stats.sqlite3`. Give it the same private directory and service account. No new public route, client telemetry or provider permission is required. The existing loopback view keeps its worker lifetime and adds `history_enabled`. Check `counts.stats_error` for unavailable writes. A statistics failure leaves request results and budget enforcement intact.

Use the worker’s configuration and service account to read recent UTC periods. The default report covers the latest day.

```sh
.venv/bin/python -B service_stats.py hour --limit 24
.venv/bin/python -B service_stats.py day --limit 7
.venv/bin/python -B service_stats.py month --limit 12
```

- Request completions update hourly, daily and monthly counters together. Retain 720 hourly buckets including the current hour, the current calendar month and eleven preceding months of daily totals, and all monthly totals. Sparse reports omit empty metrics. No identifiers, IPs, model names, provider responses, exception text, content or individual events enter the history file.
- The worker refreshes quota and registration totals at startup, once a minute, before daily rollover and on shutdown. Daily `active_devices` counts distinct installation keys with at least one processing start, deduplicated across both modes inside the quota database. Status checks are excluded. The monthly report sums starts and costs without summing daily active counts. Registration totals are snapshots, and the two modes can overlap. New registrations count inserts, including a fresh grant after removal.
- `http` includes status checks. `feature` counts validated feature requests, with separate success, no-speech and failure counts. `provider` groups speech and writing attempts by Managed or BYOK service. Attempt durations include route checks. Voice Instruction can make multiple attempts in one request. Managed routes use OpenRouter. BYOK spending is unknown. Reported costs reflect settled Managed calls, including failed operations. The per-success figure divides these costs by successful Managed feature requests. The quota ledger's `budget_usd` includes unresolved holds and may differ.
- Latency averages use milliseconds. The 95th percentile is a histogram upper bound, with `over` for more than 120 seconds. Peak running and waiting counts are maxima. Diagnostics distinguish upload timeout, upload disconnect and processing disconnect. A disconnect cannot identify the user's intent. Provider timeouts, rate limits, network faults, upstream failures, unavailable routes and invalid outputs have separate labels. The 50-second operation deadline can cancel a provider attempt.
- A successful speech response containing an empty or whitespace-only string follows the same no-speech path as silence, including for Voice Instruction. Missing fields, invalid content and empty writing responses remain failures. Provider costs settle normally and the grant is rechecked before returning.
- Run the server suite for restart, expiry, privacy and failure mapping checks. The optional load check uses an isolated history file and verifies totals across a simulated restart.

## Android authorization

Four-certificate chains with an expired intermediate require a positive verdict from [Google's Android Key Attestation verifier v0.4](https://github.com/android/keyattestation/releases/tag/v0.4) and its factory provisioning classification. The helper uses the current time, pinned server root, revocation list, challenge and strict app identity. The backend checks the leaf lifetime, certificate signatures, attested key and proof before invoking Java. Ordinary chains continue through the existing verifier. Missing or busy helpers and timeouts deny enrollment with a temporary service error.

Standard registration requires locked, verified boot. Set `unlocked_daily_micros` to a positive shared UTC-day budget to authorize a separate grant for signed unlocked, unverified (ORANGE) reports. Zero or omission disables both enrollment and use of this grant. All other combinations are denied. The Android OS supplies the package and signing certificate claims, so they carry less assurance on unlocked phones. Both classes require the same hardware proof, chain, revocation, app identity, version, challenge and invitation checks for initial registration. The separate grant requires another proof on reactivation.

The existing `devices.paired` column records standard (0), approved development (1), unlocked (2) or recovery (3) access. The additional budget counts every provider reservation inside the global and per-installation limits. Settlement uses the grant at reservation time. Revocation, suspension, rotation and UTC resets apply as usual for unlocked grants. Loopback stats expose `unlocked_registrations`, `unlocked_daily_usd` and `unlocked_day_limit`.

## Recovery invitations

Use recovery only after privately reviewing a support case. Run `codes.py recovery` with stdout redirected to a new owner-only file. The operator command generates a random 128-bit invitation and stores its digest. Never paste the invitation into command arguments, reports or logs. Deliver it privately to one recipient. The first successful claimant can use a custom client because this flow cannot establish app identity or platform. Ordinary invitations still require the usual checks.

The recipient enters the code in **Invite Code** within 24 hours. If automatic activation cannot verify the device, both apps open the field directly. During temporary Apple verification outages, iOS offers **Try Again** and **Use Invite Code**. **Request Invite Code** opens a private email draft on either platform. Review requests before issuing a recovery code. Both activation steps require signed requests. The server requests no platform proof for this invitation and consumes it on successful activation under a write lock. One installation key can reconnect after the deadline. A new key needs a fresh invitation. A recovery grant cannot replace another grant, or qualify as a prior standard proof. Use `codes.py revoke` to withdraw access. Recovery codes cannot rotate or transfer. Pausing only prevents activation.

The pilot allows 20 redemptions total, including reserved slots for pending codes. An unused code releases its reservation upon expiry or revocation. Consumed slots stay counted even after revocation. Each recovery installation can use up to $0.25 per UTC day. All recovery installations share a $2.00 daily limit within the overall service budget. Actual provider costs replace estimated holds when reported. Status requests are free. Loopback `recovery` stats expose seats, pending and redeemed invitations, current registrations, daily spending, limits and aggregate events. Monitoring does not determine grant lifetime.

## Deployment boundary

[config.example.toml](config.example.toml) contains synthetic identities and illustrative limits. Keep the real configuration, proxy, service unit and provisioning scripts outside the public repository. The example alone cannot start the service.

Install a Java 21 runtime on the worker's PATH. Build the verifier as above and deploy the complete `verifier/build/install/mboard-verifier/lib` directory at that relative path beside `android_attestation.py`. Replace the whole library directory on updates. Keep the code and jars read-only to the service account. The helper reads one proof from a private pipe and returns a fixed verdict. One subprocess at a time is allowed, with a six-second timeout.

1. Use a dedicated unprivileged account. Set `MBOARD_CONFIG` to an absolute path to a private TOML file based on the example. Supply your signed request hostname, Apple App ID, Android package, minimum version and SHA-256 digest of the app signing certificate. The hostname must match the one the clients sign. Review spending limits, provider prices and capacity before accepting traffic.
2. Give the service write access to the directory containing its SQLite database. Restrict the controls directory to operator writes. An empty `disabled` file there pauses requests. Leave development key files absent for attestation-only operation.
3. Provide a read-only `openrouter` credential file via `CREDENTIALS_DIRECTORY`. Keep the key out of TOML, app bundles and logs. Disable provider input/output logging and trace forwarding. Set an independent spending cap with the provider.
4. Start `pilot:app` with one Uvicorn worker bound to loopback, with access logs and proxy header processing disabled. The challenge store and concurrency gates are process-local. Disable body logging, request buffering to disk and crash dumps. Set connection, body size and time limits at the proxy.
5. Terminate HTTPS at a trusted reverse proxy. Expose only `POST /v1/activate` and `POST /v1/voice`. Overwrite `X-MBoard-Peer` with the actual peer address on every request. Block external access to `/internal/stats` and to the worker itself.

For an isolated deployment with these controls in place, a minimal worker command is

```sh
.venv/bin/python -B -m uvicorn pilot:app --host 127.0.0.1 --workers 1 \
  --no-access-log --no-proxy-headers --no-server-header --ws none --log-level critical
```

The worker initializes the database on first start. Run the operator commands with the same configuration and database permissions. Supply invitation codes through standard input from a protected file. Use `codes.py issue`, `pause`, `resume`, `rotate` or `revoke`. Rotation reads the old and new codes on separate lines and transfers grants. Revocation removes the associated grants. Use `clients.py --help` for installation controls.

### Automatic Pro access

Deploy the worker first. Startup creates the public invitation table with no active invitation on a new deployment. The updated apps then ask for an Invite Code after confirmation until you open access. Older builds still need a manual code. Existing budgets, free Pro proof requirements, suspensions and BYOK registrations remain in force.

Run these commands in the same environment as the other invitation controls. They take no code or other input.

| Command | Effect |
| --- | --- |
| `codes.py public-open` | Create a fresh server-only invitation shared by iOS and Android. Only available initially or after revocation. |
| `codes.py public-pause` | Require manual codes for new registrations. Existing automatic registrations still work. |
| `codes.py public-resume` | Accept automatic registrations again under the same invitation. |
| `codes.py public-revoke` | End automatic registrations and close automatic access. Affected devices need a manual code while closed. Manual grants and BYOK remain valid. |

The loopback `/internal/stats` response includes `public_access.state` and `public_access.registrations`. The count covers current grants under this invitation. A revoked invitation cannot be resumed. Opening a new invitation allows a new opt-in and never restores deleted grants automatically.

After local confirmation, signed `publicChallenge` and `publicActivate` requests to `/v1/activate` omit the code. The worker chooses the invitation, binds it to the one-time challenge and rechecks it under the write lock after verification. An existing grant returns `registered: true` at challenge time so the app can perform the signed check or resume below. HTTP 428 indicates manual enrollment is required. Use the existing `challenge` and `activate` operations only after the user enters and confirms their own code. Temporary failures permit retry. A device verification failure allows the user to enter a separately issued recovery invitation.

### Returning installations

Deploy the worker before the updated mobile apps. No manual database migration or additional route is required. On `/v1/activate`, signed `check` and `resume` requests carry the installation public key and omit the code. Only a verified signature can receive 410 for missing or ended registration or 423 for a suspended installation. A 401 alone does not establish that the grant has ended. Existing voice and status requests still return a generic 401.

Use `check` to refresh settings and `resume` to turn Android Pro back on. For an unlocked grant, complete the returned challenge with a second signed `resume` and a fresh hardware proof. These operations never create or transfer grants, redeem invitations or make paid calls. Pausing a code still allows existing registrations to reconnect.

## Privacy and reporting

The loopback-only `/internal/stats` response includes `android_proofs`. These counters reset on restart. Each submitted Android proof contributes one outcome. `verified` and `unlocked` count accepted proofs before the final grant check. `verified_factory` and `unlocked_factory` count successes on the Google verifier path separately. `verifier_unavailable` indicates an operational problem. Other labels group errors by cause, including certificate validation, revocation, boot state and app identity. Certificate path labels are diagnostic hints from the verifier.

Package rejections distinguish an absent package entry (`package_missing`), an empty name (`package_empty`), multiple entries (`package_multiple`) and Android's `UnknownPackage` version 1 placeholder (`package_unknown`). For another package, `package_other_expected_signer`, `package_other_signer`, `package_other_no_signer` and `package_other_multiple_signers` describe its signer set. All remain rejections. No raw names, digests, exception text, certificates or device identifiers appear in these counters.

Count attempts separately from installations. Retries count again, challenge requests do not submit proofs, and existing registrations may reactivate without a new proof. If Android Keystore cannot generate a proof, the app can show the same message as a server 422 without sending a second request.

Audio, prompts, drafts and responses are handled in memory. Recheck the connection and the installation grant after route selection and before each inference, including a retry. A disconnect detected at these checks prevents the next inference. Requests already sent may finish and can still incur charges. Reject provider text containing the request’s credential, embedded nulls or invalid Unicode before returning it or using it for a spoken edit. For invitations and legacy OpenRouter profiles the service requests zero-retention routes and filters out providers reporting safety retention. Registration, replay protection, suspension, usage and budget records live in SQLite. Check the [privacy policy](../PRIVACY.md#optional-mboard-pro) for retention details, including the provider’s exception for flagged content. Account settings and infrastructure also affect data handling.

Use [private security reporting](../SECURITY.md) for service issues. Use only invented examples in tests and reports. Keep credentials, real codes, signed requests, device keys, databases, recordings, production configuration and backups out of Git.
