# Testing and release verification

This project follows the Punt Labs [Testing](https://github.com/punt-labs/punt-kit/blob/main/standards/testing.md)
and [CI](https://github.com/punt-labs/punt-kit/blob/main/standards/ci.md)
standards. The supported matrix is Linux and macOS with stable Go 1.26.x
(minimum 1.26.0). The example uses Go's installer from the checkout or a
versioned source module; the library is a Go module. There are no standalone
installer scripts, binary releases, real-provider tests, or agent harnesses.

## Local commands

Use a native Linux or macOS host with Go 1.26, a C compiler for `-race`,
Node.js 24/npm for Markdown lint, and Make. Run `make tools gitleaks-tool hooks`
to provision pinned linters and install the hooks. The installer refuses
hooks directories outside this repository's Git directory. Existing custom
hooks must call the targets below instead of being overwritten.

| Check | Command and behavior |
| --- | --- |
| Pre-commit | `make pre-commit` scans the staged diff with Gitleaks. A finding or scanner error blocks the commit; target under 30 seconds. |
| Pre-push | The hook runs `make secret-scan` for each outgoing ref, then `make test` for the credential-free race suite and installed checkout smoke. Failure blocks the push; target under three minutes. |
| Quality | `make check` runs the pinned Go lint and format checks, Markdown lint, and the default tests. |
| Installed E2E | `make smoke` installs and runs the example in an isolated home. It verifies multiple writers, rotation, redaction, SQLite capture, detached workers, and startup under a held lock. |
| Subprocess | `go test -race -count=1 -run '^Test(IndependentWritersRotate\|InstalledSmoke)$' ./logging ./internal/smoke` selects local process-boundary tests. |
| Coverage | `make coverage` collects statement coverage of packages and the installed process tree separately. |

Local diagnostics and telemetry use synthetic, isolated state. OTLP tests
do not require an external provider. Go reports statements, not branch
coverage. Package profiles do not claim coverage for spawned processes;
the installed profile covers the example and exercised library code in its
parent and worker processes. No percentage threshold is enforced.

## Hosted checks

| Tier | Workflow and blocking behavior |
| --- | --- |
| PR and merge to main | [Test](.github/workflows/test.yml) and [Docs](.github/workflows/docs.yml) run in parallel. Require the GitHub Actions contexts `lint`, `test (ubuntu-latest)`, `test (macos-latest)`, `gitleaks`, and `docs` on `main`. |
| Nightly | [Nightly](.github/workflows/nightly.yml) runs both native platforms at 07:23 UTC, skips the matrix when the latest completed run succeeded on the same SHA, uploads commit-linked coverage, and alerts `jmf-pobox` via Biff on a failure. It has a one-hour budget and does not gate PRs. |
| Release candidate | [Release](.github/workflows/release.yml) verifies the captured source candidate via native installs and full installed smoke on both platforms, with a 15-minute budget per leg; failure prevents tagging. |
| Publish and post-release | Both native runners fetch the exact version from the public Go proxy with fresh module caches and must verify it in under two minutes. The window starts at the tag request when publishing, or at the attempt start when reusing the candidate's existing tag. If publishing or verification fails or is cancelled, the workflow alerts `jmf-pobox`. GitHub bypasses `always()` and skips `notify` on a force-cancelled run, so whoever force-cancels it must alert `jmf-pobox` manually. |

The expected slowest PR leg is the native race-test/installed-smoke job on
a cold runner. The target is five minutes wall clock; the jobs time out
before ten minutes. Track hosted budget overruns rather than dropping
required checks. Keep the first failing run link, classify the failure
before retrying, and fix or quarantine a flake the same day. Record any
quarantine in Linear with an owner and a fix-or-remove deadline within 14
days; there are no active quarantines. If main breaks, revert first by
default or merge the fix before unrelated changes.

Nightly and release alerts require the organization relay URL and
handshake setting in Actions variables and the relay token in Actions
secrets. PR jobs do not use that token.

## Publishing a Go module release

After the release commit lands on a green `main`, dispatch **Release** on
`main` with the approved unused `v0.x.y` or `v1.x.y` version. Do not push
release tags manually. The workflow retrieves the Go distribution archive
for the exact main commit once, verifies its origin, and shares it with the
native candidate jobs through a private-to-the-run file proxy. It then tags
that same Git commit; Go module publication uses the tag, not a rebuilt
binary. No staging registry is needed. On a red post-release smoke, preserve
the run and investigate. To retry, use **Re-run job** on the `publish` job;
GitHub reruns its dependent smoke jobs. **Re-run failed jobs** alone would
keep the old deadline if `publish` had already succeeded. Never move a
published tag.

The [SLSA](https://slsa.dev/spec/v1.0/levels) provenance target is Build L1
if standalone binaries or installers are shipped. The current release
publishes source only and records its candidate commit and verification
in Actions; it does not claim a SLSA level.
