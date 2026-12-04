# Private delivery pilot — P2 handoff (2026-12-04)

Candidate only. Do not merge, release, install or deploy. This isolated branch of the private pilot repository is not the production distribution service. The public hub contains no private deployment payloads.

## Roadmap and evidence

| Work package | Weight | Evidence | Remaining gate |
|---|---:|---|---|
| P2-1 App authorization | 30% | Official Octokit API source and v8.3.1 release inspected; Node syntax and four offline mock cases pass | Generate and audit dependency lock; real App scoped read and denied-write/other-repository tests; verify expiry/revocation |
| P2-2 Release synchronization | 40% | Real OpenSSL, SHA256, jq, Bash and filesystem operations; ten offline transport-mock cases pass | Real gh CLI download of a private approved signed asset; separate writer/reader permissions and atomic publication on target |
| P2-3 Access delivery | 30% | Official origin JWT validation configuration and YAML structure checked | Actual Caddy validation, isolated listener, Access email OTP on headless VPS, denial/expiry/cache cleanup, no alternate origin path |

Formal P2 acceptance: 0%. No production modification, account configuration, key creation, release publication or paid resource. Source repo base: 8da1ed9e07bb9245729856f949839878e15a9b38. Candidate code revision before this handoff: 13b25846e23331c6e10edb5b541ab9e20e8dedf1.

## Local tests

Run `bash -n sync-release.sh`, `node --check app-sync.mjs`, `python3 test-sync-release.py` and `python3 test-app-sync.py`. The SDK/transport mocks do not establish live API behavior. Gitleaks 8.30.1 checksum-verified executable scanned the candidate files with no findings; full repository scan and hosted independent gate are pending. No SDK install was possible in the sandbox; package.json pins the official SDK, but there is no verified lockfile yet.

## Integration contract

The central writer uses a dedicated private App installed only on selected repositories with Contents read and Metadata read. Supply numeric IDs and the path to a protected, owner-only App key through local environment configuration; never upload the key, tokens, audience identifiers or actual host settings. The SDK mints a scoped installation token, the adapter checks repository identity and attempts revocation after use. Do not use a PAT or expose the token to target VPS clients.

Release assets: manifest.json, manifest.sig and one payload. Manifest schema 1 binds project (exact OWNER/REPO), version (explicit vMAJOR.MINOR.PATCH), asset (single safe filename) and sha256 (64 lowercase hex digits). A release signing key is separate from the App key. The trusted public key is provisioned separately, not obtained from the download being verified. Use OpenSSL SHA256 detached signatures. Stage outside the served tree on the same filesystem; pre-create the project directory with verified writer ownership and reader permissions. Only the dedicated writer may modify those roots. Caddy runs under a separate read-only identity. A version cannot be overwritten by the adapter. No automated publication or rollback is enabled.

Before enabling the example tunnel, replace placeholders only in protected local configuration, configure a dedicated Access application with a 1-hour policy/session and no bypass, disable edge caching, validate JWT audience at the connector, deny all other routes, and verify no external port or alternative ingress reaches the origin. Headless cloudflared access login stores a token locally by default; test isolated temporary storage, cleanup and session expiry before implementing the public bootstrap client. Do not create permanent service tokens for target VPS use.

Next task: authorize a dedicated private App and nonproduction central host; create an approved signed synthetic release asset; perform live gates in one batch. Do not treat existing releases without assets as installable payloads. The original three central P2 PR slots remain reserved for validated integration; this private branch is the pilot, not a change to the public hub architecture.
