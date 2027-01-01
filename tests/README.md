# Repository checks

## Lint checks

Run the same checks as the CI lint job:

```bash
./tests/linter-check.sh
```

Requires Git, Bash and Python 3.10+. CI selects Python in
`.github/workflows/ci.yml`. The command creates `.lint-venv/` for pinned Python
packages and `.lint-tools/` for pinned native linters. Matching installations
are reused; first setup and version updates require internet access. On macOS,
install the Hadolint version in `lint-tools.json` on PATH first (for example
with Homebrew); upstream provides no macOS release binary.

Checks include tracked and non-ignored untracked files that still exist:

- UTF-8, LF, final newlines, trailing whitespace and merge markers.
- JSON syntax and duplicate keys (VS Code's commented settings are excluded).
- Local Markdown links and documented environment variables.
- ShellCheck for shell scripts and Hadolint for Dockerfiles.
- Strict Yamllint and Actionlint for workflows.
- Ruff correctness checks for Python, targeting the minimum Python 3.10.

All checks run even after an earlier failure; the final summary reports
PASS/FAIL, with a nonzero exit status on failure. No source files are fixed.
The VS Code task `lint:all` runs this command. `.env`, `.local/`, active private
configuration copies and tool environments are excluded through Git ignore rules.

Native downloads are checked against SHA-256 hashes. Renovate tracks each
platform's release tag and checksum together. Keep `version` and `sha256`
adjacent in the manifest and preserve its formatting for the recursive matcher.
The installer rejects mixed platform versions. Hadolint updates on macOS also
require the matching version on PATH.

CI validates both standalone Compose files and compares their resolved runtime
settings in both file/RAM modes with `python3 tests/check_compose.py`. Only local image names and build
settings may differ. PHP, syslog-ng and
cron syntax are checked with the real container tools during E2E.

## Automated regression tests

```bash
./tests/test-check.sh
```

These tests require no running stack or network:

- Cleanup: bounded batches, fixed cutoff, empty results, SQL failures and invalid settings.
- Shelly fragment repair: the observed 128-byte JSON split, device/channel/time/
  sequence isolation, separate datagrams, independent text and malformed JSON.
- Native installer: version consistency, release URLs, extraction, checksums and executable versions.
- Release tags: numeric SemVer ordering, invalid tags/counts and safe major/minor/latest aliases.
- Planning: documentation, single-image inputs, coupled stack dependencies, unknown diffs,
  exact-commit CI, bounded waiting for missing/queued/running CI, terminal/API failures,
  immutable reuse, missing-image fallback and historical build paths.
- Publication: failed scans, changed local images and registry config mismatches prevent
  release aliases from being assigned; reused images are freshly scanned too.
- Scan policy: scoped exception boundaries, advisory HIGH findings, fixable CRITICAL failures,
  full JSON/SARIF preservation and technical error handling using the real Trivy converter, run in the
  shared suite after pinned Trivy installation. Missing required tools fail the entry point.

## End-to-end stack test

With Docker running:

```bash
./tests/e2e-check.sh
```

The test builds this checkout with fresh base images and no build-cache reuse.
It uses a unique Compose project, an empty database volume and random
**loopback-only host ports**. Test configuration copies the shipped templates;
your local `.env`, enabled Shelly/debug files and running database are excluded.
File tests use a disposable host directory and a project-scoped RAM volume;
they never write into `data/syslog-ng/logs/`.
The database image is pulled explicitly before startup.

The test sends through the published host ports and verifies:

1. Default standard syslog with Shelly disabled: RFC3164 UDP and two byte-counted
   RFC5424 TCP frames on one connection.
2. Shelly enabled in both `sender` and `device` host modes: NUL-delimited records,
   empty delimiters, trailing NUL, all five levels, script channels 101/102,
   unknown channels, older headers and incomplete fragments.
   The observed power-measurement split is repaired only within one UDP datagram;
   mismatched device/sequence/uptime and separate UDP/TCP inputs remain separate
   in SQL and file history.
3. Copying/removing the optional DNS template: IP-only defaults, resolved
   sender FQDNs in SQL/file history and unchanged supplied syslog hostnames.
   A local host mapping keeps this test independent of external DNS servers.
4. Exact SQL messages and metadata, PIDs, priorities, reception time, Unicode,
   embedded newlines and trailing spaces, without duplicate rows.
5. Standard syslog still working alongside Shelly, normalized/raw diagnostics
   and both message types displayed through published HTTP in LogAnalyzer.
6. Canonical JSON file history matching the SQL messages/metadata, real file
   rotation and continued writes after reopen. Persistent files survive a restart.
7. Switching the same stack to a real 128 MiB tmpfs, with 2 MiB/two-archive
   rotation checked every five minutes. RAM files reset on restart while SQL
   history and previous host archives remain intact.
8. Multiple real cleanup batches removing five expired rows while preserving
   every fresh test row.

Failures print the test stack's logs. Exit and signal handlers remove only its
containers, network, database volume and RAM log volume. No live device traffic is needed.

CI builds once per architecture and uses those same images for E2E and scanning:

```bash
./tests/e2e-check.sh --skip-build
```

This option requires `syslogng-mysql:latest`, `loganalyzer:dev` and
`dbcleanup:latest` to have been built from the checkout under test; it never
pulls published application images as a substitute.

## CI and vulnerability scans

All PRs and main pushes run lint and redacted changed-commit secret scanning.
Non-documentation changes also run offline regressions and Compose validation.
Runtime changes run the full stack checks on native amd64 and arm64 runners. Native runners avoid
QEMU overhead in CI. Documentation-only changes skip image work; `CI required`
still verifies the applicable results. A failed change-detection command fails
CI. New commits cancel superseded CI runs.

Each application image is built once per tested architecture with fresh base
images and `no-cache: true`. All stages are rebuilt without importing or exporting
build caches so package fixes reach the final image. Trivy scans each of these
images and the actual MariaDB image once,
then converts full JSON into SARIF and derives a fixable CRITICAL gate.
HIGH findings from every image layer are printed in the job log without blocking;
scan and report-conversion errors still fail the check.
Reports include all severities and unfixed findings; approved exceptions apply
only to the gate. Raw JSON and SARIF are
retained for seven days even when the gate fails. Code-scanning uploads run
only on main, with separate image/architecture categories. The CVE database is
cached daily; native lint tools and pip downloads are cached independently.

For a local scan of exported images, `tests/scan-images.sh` also accepts
`NAME=archive:/absolute/path/image.tar`. This lets a containerized scanner work
without access to the Docker daemon socket.

See [image scan review](../docs/security-scans.md) for the current MariaDB/gosu
findings and their analysis. Branch protection and mandatory GitHub checks remain
deferred. Renovate may merge only the explicitly allowed Supercronic minor/patch
updates after successful CI; other updates remain manual.

Private capture/replay fixtures belong under `.local/` and are not distributed.
