# MBoard Pro service

This is the Python backend for optional online voice typing and writing in MBoard on iOS and Android. Ordinary typing and offline dictation work independently. The shipped apps connect to the MBoard service. A separate deployment needs its own app builds, signing identities and domain.

## Run the tests

From this directory, with [uv](https://docs.astral.sh/uv/) and Python 3.12 on macOS or Linux, run the following commands in a shell without deployment settings.

```sh
uv venv --python 3.12
uv pip install -r requirements.txt
.venv/bin/python -B -m unittest
```

The tests generate temporary signing keys and mock provider responses. They need no invitation, production database, phone or API key. They cover registration, proof checks, replay rejection, suspension, request and spending limits, queue recovery, provider selection and content handling.

For an optional one-minute load check, run `.venv/bin/python -B load_check.py`. It simulates a burst and then 5,000 actions from 1,000 installations. All traffic stays in the process. Timing includes simulated upstream delays. The results describe the local worker only.

## Follow a request

- [pilot.py](pilot.py) defines the two public POST routes. It checks the signed host, route, timestamp, nonce and payload. It limits uploads, rejects replays and rechecks access before each paid call.
- [enrollment.py](enrollment.py) handles invitation checks, one-time challenges and Apple App Attest. [android_attestation.py](android_attestation.py) verifies Android hardware proofs against the package, signer, verified boot state, certificate chain and current revocation information. Compare [the pinned roots](android-roots.json) with [Google’s Android attestation roots](https://android.googleapis.com/attestation/root) during maintenance.
- [voice_schema.py](voice_schema.py) defines request types, allowed styles and models. [speech.py](speech.py) prepares audio in memory. [intent.py](intent.py) composes messages from spoken instructions and checks for repeated instructions.
- [codes.py](codes.py) manages invitations. [clients.py](clients.py) lists installation usage and suspends or resumes one registration. Both are local commands. No HTTP administration API is needed.

## Deployment boundary

[config.example.toml](config.example.toml) contains synthetic identities and illustrative limits. Keep the real configuration, proxy, service unit and provisioning scripts outside the public repository. The example alone cannot start the service.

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

## Privacy and reporting

Audio, prompts, drafts and responses are handled in memory. The service requests zero-retention routes and filters out providers reporting safety retention. Registration, replay protection, suspension, usage and budget records live in SQLite. Check the [privacy policy](../PRIVACY.md#optional-mboard-pro) for retention details, including the provider’s exception for flagged content. Account settings and infrastructure also affect data handling.

Use [private security reporting](../SECURITY.md) for service issues. Use only invented examples in tests and reports. Keep credentials, real codes, signed requests, device keys, databases, recordings, production configuration and backups out of Git.
