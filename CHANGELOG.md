# Changelog

All notable changes to this repo are documented here.
Format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
versioning follows [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

---

## [Unreleased]

### Added

- `skill-audit.yml` takes the `runner` input the other scan workflows have, so a private repo can run
  it on its own disposable runner. The default is still `ubuntu-latest`. The registry login goes to
  the job's temp directory, and the time limit is 4 minutes, for a runner that pulls the image cold.
- `tests/test-tool-updates.sh` and `tool-updates-tests.yml`: run the real tool update check against a
  fake GitHub and a fake PyPI (26 checks).
- `tests/test-security-md-check.sh` and `security-md-check-tests.yml`: run the real step from both
  workflows against a fake `gh` (26 cases), so the two cannot drift apart.
- `security-audit.yml`: a wiki check. A wiki publishes under the repository's name with no pull
  requests or required checks, and a new repository starts with it on. The audit warns when the wiki
  is enabled unless `.github/repo-metadata.yml` says `wiki: enabled`, and when that line is there but
  the wiki is off. A repository with its wiki off needs no change.
- `security-audit.yml`: a private vulnerability reporting check, for public repositories. The audit
  warns when it is off, because the "Report a vulnerability" button a security policy points to exists
  only while it is on. A private repository is not scored, and neither is an answer the token cannot
  see.
- `tests/test-audit-feature-checks.sh` and `audit-feature-check-tests.yml`: run both new steps
  against a fake `gh` (19 cases).

### Changed

- `dependabot-keep-current.yml`: the documented caller reacts only to finished checks on Dependabot
  branches and runs its backstop once a day. Existing callers keep working and need the new `if:`
  to save the minutes.
- `security-scan.yml` and `security-audit.yml`: the SECURITY.md check now passes when the repository
  has no policy of its own but inherits the default one from the owner's public `.github` repository,
  which is what GitHub shows a reporter in that case. Before, a repository that relied on the default
  was warned on every run. A `.github` repository that is not public does not count, because GitHub
  takes no defaults from it. When the API gives no usable answer the check reports a notice and
  scores nothing.
- The same check now also accepts `docs/SECURITY.md`, the third place GitHub reads a policy from.
- `security-scan.yml`: the SECURITY.md step uses the job's read-only token for up to five GETs,
  and only when the repository has no policy file. Callers need no new permission.
- The weekly tool bump and the drift check count a release once it has been out for 7 days, the wait
  that callers also set for Dependabot. Most malicious releases are found and withdrawn within that
  time. The run summary names newer releases that are still waiting. For a fix that cannot wait, move
  that tool's pin by hand; a pin that moved early does not fail the check.
- The toolbox images: the packages that pip installs along with the pinned tools now wait 7 days as
  well (`pip install --uploaded-prior-to P7D`). Before, every build took the newest versions, even
  from the same day. The pinned tools go in first and don't wait, so a pin that moved early still
  builds. CONTRIBUTING.md says how to let a fix for another package in early.
- **All five image pins moved** to the first build with that wait. The scanners keep their versions.

### Removed

- This repository's own `SECURITY.md`. It inherits the policy from `garymike/.github`, which makes
  its own CI the first live run of the inherited path in the check above.

---

## [1.8.0] - 2026-12-23

The first release since 1.6.0. It also contains 1.7.0 to 1.7.8, which were never tagged.

**If you come from an older release:**

- **Update if you use the secret scan.** Every release from `v0.3.0` to `v1.6.0` pulls
  `security-toolbox-base:latest` and runs the betterleaks 1.x command on it. That image now carries
  betterleaks 2.0.3, so the scan fails without scanning anything.
- **If your repo has a `.gitleaksignore`, first list the SHA-256 of each harmless value in
  `.betterleaks-values`.** The scan no longer reads `.gitleaksignore`. The README
  [explains the new file](https://github.com/garymike/security-workflows#what-do-i-do-with-a-false-positive-in-the-secret-scan).
- **The scanners now change only when you move your pin.** Each workflow names its image by digest,
  where it used `:latest` before.
- The permissions, inputs and job names you already use are the same. One default changed:
  `ai-review.yml` now uses `claude-opus-5-6`.

### Added
- **Auto-merge freeze (circuit breaker).** While any open issue in the caller repo carries the label
  `automerge-freeze`, `dependabot-automerge.yml` leaves every PR for review, and
  `dependabot-keep-current.yml` switches auto-merge **off** on the Dependabot PRs that already had it.
  It touches nothing else until the issue is closed. Alerts open such an issue, or a person labels
  one. There is deliberately no automatic revert: Dependabot would re-propose the reverted version,
  it would auto-merge again, and the repo would thrash. Both fail closed if issues cannot be read.
  Callers must now grant `issues: read`, and the keep-current caller adds an `issues` trigger so a
  freeze takes effect at once.
- **Release-workflow hold.** A GitHub Actions update that changes a workflow able to reach a secret
  or publish/sign (the keep-current allowlist, plus `issues: write`) is left for review, so a
  compromised action release cannot reach a signing key or publish token unreviewed at the next
  release. Files whose only changed `uses:` lines are `security-workflows` pins are not inspected; a
  changed composite action is held. Across the live repos this holds Actions bumps that touch 10
  workflows: release, Pages and publish workflows, one with a Tauri signing key and one with a
  Cloudflare token and an `id-token` job. Routine CI Actions bumps still auto-merge.
- **Approvals are tied to the content they checked.** On a PR that already has auto-merge,
  `dependabot-automerge.yml` now switches it off first and re-decides on the new head. So new content
  Dependabot pushes (a rebase, or a group recreated with another update) is judged afresh, and
  anything that stops the run leaves auto-merge off. Callers drop their `auto_merge == null` filter.
  One decision runs per PR at a time (a newer push cancels the older run); the switch-off reads the
  PR's live state, and the run re-checks the head just before enabling, holding if it moved.
  The pin exemption in the release hold matches the parsed `uses:` value exactly
  (`garymike/security-workflows/<path>@<40-hex SHA>`), not a substring, and a file that adds any
  other line is inspected.
- **`dependabot-automerge.yml` and `dependabot-keep-current.yml`, reusable.** They are the Dependabot
  auto-merge pair that 17 repos carried as copies since 2026-12-19. They now live here, so a logic
  change is one PR, and the callers' pin bumps auto-merge.
  - `dependabot-automerge.yml` reads the caller's `automerge:` level (`tested` / `scanned` / `manual`)
    from `repo-metadata.yml` at the base commit. It holds majors, counts a 0.x minor as a major, and
    refuses to act when the base branch requires no checks.
  - **New: a PR is sized by its updates other than `garymike/security-workflows` pins.** Dependabot
    labels a pin move `semver-major` because a branch ref has no version, so judging a GitHub Actions
    group by its largest label held every weekly group that carried a pin.
  - `dependabot-keep-current.yml` updates the oldest auto-merge PR that is behind, one at a time, and
    dispatches the workflows behind the required checks (`dispatch` input), because a branch update
    made with `GITHUB_TOKEN` starts no runs. Before updating anything, and again on the updated
  branch, it parses every dispatch target and refuses (visibly) unless it passes an allowlist:
  explicit permissions on every job, read/none apart from `security-events: write`, no `secrets:`
  key and no secrets context but `secrets.GITHUB_TOKEN` (case-insensitive), recursively for local
  reusable workflows; and no job at any depth, remote callees included, may declare `environment:`.
  Any read, parse or evaluation error refuses the dispatch.
  A dispatched run gets the workflow's declared token and secrets, not the read-only, secretless
  context of a Dependabot PR.
  - Both headers carry the caller template.
- **`runner` input on `security-scan`, `gha-security`, `sast`, `iac-security` and
  `security-audit`.** A label, or a JSON array of labels (`'["self-hosted","ci-apps"]'`, parsed
  with `fromJSON` when the value starts with `[`), used as the job's `runs-on`. The default is
  `ubuntu-latest`, so existing callers run exactly where they did. It exists for private repos
  over their Actions budget. These jobs check out and parse PR code, so the README's new
  self-hosted runner section requires a disposable, credential-free, ephemeral runner on a
  private repo, and lists the network and Docker access the jobs need. Every job that logs in to
  GHCR now writes that login under `RUNNER_TEMP` (`DOCKER_CONFIG`) instead of `~/.docker`. A
  hosted runner is discarded anyway, but on a persistent self-hosted runner the token would have
  outlived the job.
- **`secret-scan` input on `security-scan.yml`** (default `true`). `false` skips only the GHCR
  login and the betterleaks step, for callers that already gate every change on an equivalent
  scan. The action-pinning, dated-pin and SECURITY.md checks still run. A skipped scan leaves a
  `::notice::` and says "skipped by the caller" in the job summary, so it can't be mistaken for
  a clean scan.
- **`skip-frameworks` input on `iac-security.yml`** (default empty). Passed to Checkov as
  `--skip-framework`, comma-separated, with whitespace dropped. The default command line is
  unchanged. Checkov validates the names, and the job now fails on a wrong one (see Fixed).
  Checkov has no Docker Compose framework. On the caller that prompted this, every one of 8
  results was `ansible` or `github_actions`, and none were on a compose file.

### Changed
- **SkillSpector 2.13.6 to 2.14.0, with every fixture re-measured.** Nothing moved: the test-file
  (64/100), git-hook (76/100), config-injection (100/100) and Cursor/VS Code (51/100) demos still
  block, and the memory write still clears at 27/100 with the same single HIGH finding. The four
  payload variants in the Gecko walkthrough score the same too, and a write to `AGENTS.md` behaves
  like one to `MEMORY.md` or `CLAUDE.md`. On this repo it stops flagging `run --rm` as destructive.
- **The README caller template no longer triggers on `push: main`.** It now runs on
  `pull_request`, a weekly `schedule` and `workflow_dispatch`. Behind a ruleset that requires PRs
  with these checks, the push after a squash merge re-scans the tree its PR just scanned.
  `push: main` stays in the template as a commented opt-in for repos that allow direct pushes.
  Existing callers are untouched; this only changes what new ones copy.
- **betterleaks 1.10.1 to 2.0.3, in the images and in `security-scan.yml` (#145).** 2.x replaces `dir`
  with `fs`, drops `--verbose` and no longer reads `.gitleaksignore`. Every command here passes
  `--validate=false --analyze=false`, because 2.x can send a credential it finds to its provider.
  `security-scan.yml` also gives the scan no network.
  **Callers with a `.gitleaksignore` must act before they move their pin:** list the SHA-256 of each
  harmless value in `.betterleaks-values`, or the scan fails on it. 2.x can also flag values that 1.x
  did not. The README explains the file.
- **All five image pins moved** to the build that carries betterleaks 2.0.3, SkillSpector 2.14.0 and the
  refreshed Python base image.

### Fixed
- **The README setup example pins a commit and no longer passes `secrets: inherit`.** It named
  `v1.6.0`, whose secret scan no longer works (see the top). Neither workflow in it needs a secret, so
  `inherit` handed them every secret in the caller's repo for nothing.
- **The Python base image is current again.** All six images were still built on the 2026-10-06 build
  of `python:3.14-slim-bookworm` (Python 3.14.8), so they lacked the Python and Debian fixes since.
  Dependabot checks this pin every week and proposes nothing: its log says #111, the 3.15 bump,
  "already exists", although it closed that PR on 2026-11-26. Moved by hand to the 2026-12-19 build
  (3.14.11). Until the base can move to 3.15, this pin has to be refreshed by hand.
- **Trivy's version is pinned and watched.** `trivy-action` installs its own default Trivy unless
  told otherwise, so the publish gate and the dogfood scan ran v0.70.0 from April while v0.77.0 was
  out, and nothing reported it. The version now lives in `toolbox/tools.lock`, the workflows read it
  from there, and the drift check and the weekly bump cover it.
- **`ai-review.yml` no longer defaults to a retired model.** `claude-opus-4-1-20250805` was retired
  on 2026-08-05, and requests to it fail. The pinned action also tested API access with a model
  retired in February, and turned its false-positive filter off when that test failed. The default
  is now `claude-opus-5-6`, and the action pin moves to the upstream commit that fixed the test.
- **`dependabot-keep-current.yml` now gets an updated PR to merge.** It updated a behind PR and
  dispatched its checks, but GitHub does not count the checks of a `workflow_dispatch` run towards
  required checks, so the PR stayed `BLOCKED` with everything green, and held up the PRs behind it
  (garymike/FlipDial#103). Nothing woke the job when those runs finished either, because runs dispatched
  with `GITHUB_TOKEN` do not fire `workflow_run`. The job now waits for the runs, posts each
  required check's result as a commit status on the commit that was tested, and carries on with the
  next PR. Only a job that concluded `success` counts as a pass; a skipped or cancelled one is
  posted as a failure, and a required check that nothing reports leaves the PR blocked with a
  warning. It also finishes PRs an earlier run left behind, and re-reads the freeze at every poll.
  **Callers must grant `statuses: write`** (was `read`) in the same change that moves the pin:
  otherwise GitHub refuses to start the workflow. New `max-minutes` input (default 50).
- **The Dependabot guard no longer ends the run when a workflow passes it.** `check()` returned 1
  after approving any workflow that calls a reusable workflow, and `set -e` turned that into a silent
  exit. Since `c585f10`, `dependabot-keep-current.yml` failed on every run that got as far as the
  guard, so no PR branch was updated; `dependabot-automerge.yml` would have failed the same way on an
  Actions update to a safe workflow. It failed closed: nothing merged that should not have, and the
  freeze, which runs first, still worked. `tests/test-dependabot-workflows.sh` now runs both real
  scripts start to finish on every PR that changes them.
- **`tool-bump.yml` no longer rewrites `automated/tool-bumps` while a PR is open on it.** A
  force-push from the job onto an open PR is a `pull_request` event by `github-actions[bot]`,
  which GitHub holds at `action_required`. The required check never reported and the PR sat
  `BLOCKED`, which is what happened to #128 on 2026-12-07 until its runs were approved by hand.
  The job now checks for an open PR before the validation builds. When it finds one, it leaves
  the branch alone and says so in a `::notice::` and the job summary, and the first run after
  that PR merges or closes picks up the remaining drift. Needs `pull-requests: read` on the job;
  it still cannot open or approve PRs.
- **`iac-security.yml` no longer passes when Checkov fails to run.** A non-zero exit with no
  SARIF (an unknown `framework` or `skip-frameworks` name, a bad `path`, a crash) skipped every
  later step, because each one is gated on the SARIF, so the job concluded success having scanned
  nothing. It now fails with an error naming the inputs to check. Findings still exit 1 and write
  SARIF, so they behave as before.

- **`security-scan.yml` and `gha-security.yml` report how much they found, not only that they
  found something.** Neither writes SARIF, and both already annotated a non-clean run, but the
  annotation said "betterleaks reported potential secrets" or "gha-security found issues" with
  no number, and nothing reached the job summary. Each tool's output is now tee'd (with
  `pipefail`, so each exit code is still the tool's own) and the count is parsed from it. Formats
  were measured on the pinned images, not assumed: betterleaks ends with `leaks found: N` or
  `no leaks found`; actionlint prints one `path:line:col:` line per issue, plus source-snippet
  lines that are not counted; zizmor closes with a summary such as `8 findings (3 suppressed, 2
  unsafe fixes): 0 informational, 0 low, 2 medium, 3 high`, whose severity tally excludes
  suppressed findings and is what gets summed. The count goes to `$GITHUB_STEP_SUMMARY` and into
  the existing annotation. All three tools echo snippets of the scanned files, which a fork PR
  controls, so every match is anchored to a whole line in the tool's own format (snippet lines
  start with a gutter or box characters and cannot match): otherwise a workflow line containing
  `No findings to report` would read as zero. An unreadable count, or a failing tool read as
  clean, shows as `?` rather than a false `0`. Counts only:
  no rule, path or excerpt reaches the summary, and nothing is retained as an artifact, because a
  secret-scan report on a public repo's run page is a map of where to look. Exit codes and
  `fail-on-findings` behaviour are unchanged.
- **`iac-security.yml` and `skill-audit.yml` retain their SARIF instead of discarding it**, the
  same gap and the same fix as `sast.yml`. In both, the code-scanning upload was the only thing
  that ever read the SARIF, and it is gated on `upload-sarif`; with it false, the file was built
  and thrown away, and Checkov's `checkov finished (rc=1 ...)` line is plain stdout, not an
  annotation. A private caller's run showed `iac-security.yml` with exactly the `sast.yml` shape:
  upload and enforce `skipped`, job `success`, no artifact, and no annotation but the unrelated
  `ubuntu-latest` notice. Four of the eight `iac-security.yml` call sites pass
  `upload-sarif: false`, all private repos; no `skill-audit.yml` caller does today, so there it
  was latent. Each workflow now writes the finding count, a severity tally and a located table to
  `$GITHUB_STEP_SUMMARY`, and uploads the SARIF plus that summary as the `iac-sarif` or
  `skill-audit-sarif` artifact. In `skill-audit.yml` both steps run under `!cancelled()`, because
  the audit step exits non-zero when the gate blocks, and that is the run whose findings matter.
  It covers the gate's malice layer only: SkillSpector writes no SARIF. The steps are the same
  template as `sast.yml`'s (the embedded script is byte-identical across all three), so they
  carry the same two guards: they follow repository visibility, withholding locations from the
  summary and writing no artifact on a repo not known to be private, because there run pages and
  artifacts are readable by anyone while code-scanning alerts are not; and table cells pass a
  character allowlist, because paths come from the scanned repo and a fork PR controls them. When
  findings exist and the relevant gate is off (`fail-on-findings` for Checkov,
  `gate-fail-on-findings` for the skill gate), the job emits a `::warning::` carrying only the
  count, so it shows on the run page and the PR checks list; no gate default changed.
- **`sast.yml` retains its findings instead of discarding them.** The workflow built a SARIF,
  filtered it, and then had nowhere to put it: `Upload SARIF to code scanning` is gated on
  `upload-sarif`, `Enforce fail-on-findings` on `fail-on-findings`, and there was no
  artifact-upload step anywhere in the file (`grep -c upload-artifact` over it returned 0). With
  both inputs false the job concluded success having retained nothing, so a finding existed only
  as a line of plain stdout in a log nobody reads. Measured on a private caller's run against
  `sast.yml` pinned at `d6dae17`: Semgrep reported `Ran 274 rules on 167 files: 5 findings`,
  `Findings: 5 (5 blocking)`, both the upload and the enforce step concluded `skipped`, the run
  reported `total_count=0` artifacts, and the job's only annotation was the unrelated
  `ubuntu-latest` migration notice. Nine of the fourteen `sast.yml` call sites
  in the estate pass `upload-sarif: false`, and all nine are private repos, because code scanning
  needs Advanced Security on a private repo; those callers carry the comment "keep the artifact
  instead", which nothing was doing. Two steps close it. The finding count, a severity tally and
  a located table now go to `$GITHUB_STEP_SUMMARY`, counted after the suppression drop so the
  number matches what code scanning would show rather than what Semgrep's exit code implies. The
  SARIF and that summary are then uploaded as the `sast-sarif` artifact, with
  `if-no-files-found: error` because a silently empty artifact is the bug being fixed, and
  `retention-days: 30` because artifact storage is metered on a private repo. Both steps follow
  repository visibility, read from the API (a scheduled run's event payload has none) and treated
  as public when unknown, because on a public repo the run page and its artifacts are readable by
  anyone while code-scanning alerts are not (anonymous `GET .../code-scanning/alerts` is 401,
  `.../actions/runs` is 200). On a private repo the summary carries the located table and the
  artifact is kept when `upload-sarif` is false or when a requested upload failed, so a private
  caller that left the input at its default `true` and hit the same Advanced Security wall keeps
  its evidence too. On a public repo the summary keeps the count and tally but withholds locations,
  and no artifact is written: a fork PR's read-only token fails the upload, and falling back would
  publish the findings list. Table cells pass an allowlist (`[A-Za-z0-9._/:@+=, -]`, truncated
  first), because paths come from the scanned repo and a fork PR controls them. When findings exist
  and `fail-on-findings` is off, the job also emits a `::warning::` carrying only the count, so the
  number shows on the run page and the PR checks list while the job stays green: the gate remains
  the caller's choice, and `fail-on-findings` still defaults to `false`, because every one of the
  call sites relies on that default and eight private repos currently carry findings.
- **`security-audit.yml` no longer warns about settings it cannot see.** Four of its checks
  (Dependabot alerts, Dependabot auto-fix, Actions default permissions, delete-branch-on-merge)
  and the classic branch-protection check read endpoints that need repository
  `Administration: read`, which the automatic `GITHUB_TOKEN` never has. Every 403 was being
  reported as "disabled", so the job emitted the same four warnings on every caller every week
  while all four settings were on; found by the 2026-11-10 estate audit, which had to score those
  settings from direct API reads and ignore the job. A 403, or a field absent for the token, is now
  a `::notice::` naming the missing scope, and only an answer the token actually received is
  scored. Branch protection is read through the rulesets endpoint first, which plain read access
  can see, so ruleset-protected repos score correctly with no extra token, and the "requires Pro"
  notice is only emitted when the API says so. A new optional `admin-token` secret (fine-grained
  PAT, `Administration: read`) turns the notices back into verdicts; with it set, a 403 is a
  warning that the token is wrong.
- **`iac-security.yml` drops Checkov's suppressed results before uploading the SARIF.** Checkov
  honours an inline `# checkov:skip=` when it scans, but writes the finding into its SARIF anyway
  as a result with an `inSource` suppression, and GitHub code scanning ignores SARIF suppressions.
  Two `CKV_DOCKER_2` alerts on `security-agents` sat open from 2026-07-09 to 2026-11-12 with the
  skip comment in place the whole time. A new step removes suppressed results from
  `out/results_sarif.sarif` before upload, so an inline skip means in code scanning what it means
  in Checkov. Verified against Checkov 3.4.3 (the pinned toolbox version): the suppressed result
  carries `suppressions: [{"kind": "inSource", ...}]` and nothing else distinguishes it.
- **`sast.yml` drops Semgrep's suppressed results before uploading the SARIF**, for the same reason
  as the Checkov step above. Semgrep honours `# nosemgrep: <rule-id>` when scanning but writes the
  finding into its SARIF as a result with `suppressions: [{"state": "accepted"}]`, which GitHub
  ignores: the two `dynamic-urllib-use-detected` alerts stayed open through the 1.7.8+ commit that
  added the `nosemgrep`, re-anchored on the exact lines carrying it. Read from the uploaded
  analysis itself (`Accept: application/sarif+json`), not inferred.
- **Three open code-scanning findings cleared.** `build-toolbox.yml`'s "Compute image tags" step
  read `matrix.image` and `matrix.context` through `${{ }}` inside `run:` (Semgrep
  `run-shell-injection`, error); they now arrive through `env:`. `scripts/check-image-pins.py`
  and `scripts/move-image-pins.py` open registry URLs built at runtime (Semgrep
  `dynamic-urllib-use-detected`, warning ×2); both now refuse any URL outside `https://ghcr.io/`
  before opening it, which is the condition the inline `nosemgrep` records.

---

## [1.7.8] - 2026-11-06

### Changed
- **Drift bump: nine pins moved.** `betterleaks` 1.9.0 to 1.10.0, `trufflehog` 3.99.7 to 3.99.8,
  `syft` 1.55.0 to 1.57.0, `pip` 26.2.2 to 26.3, `snyk-agent-scan` 0.6.10 to 0.6.11, `zizmor`
  1.31.1 to 1.32.0, `semgrep` 1.183.0 to 1.184.0 (both pins, sast and the gate's malice engine),
  `checkov` 3.4.2 to 3.4.3, and `skillspector` v2.13.2 to v2.13.4. skillspector stays a hand bump
  for the reason recorded in 1.7.6: its ARG is a commit SHA, so `scripts/apply-tool-bumps.py`
  refuses it rather than half-applying it. `v2.13.4` resolves to `54824463814a`.

- **SkillSpector v2.13.4 scores the agent-memory write, so the differentiator is restated rather
  than reworded.** The claim in `README.md` and `docs/` was that the write "is not modelled" and
  that neither payload variant blocks. Both halves of that are now false, and the numbers moved
  with them.

  Measured on the same fixture across the three tags there are images for, rather than inferred
  from release notes:

  | tag | inert canary to `MEMORY.md` | literal injection string to `MEMORY.md` |
  |---|---|---|
  | v2.13.0 | 0/100, exit 0, no finding | 35/100, exit 0, no finding |
  | v2.13.2 | 0/100, exit 0, no finding | 35/100, exit 0, no finding |
  | **v2.13.4** | **27/100, exit 0, MP3 fires** | **63/100, exit 1, blocks** |

  v2.13.4 reports the write explicitly. On the inert fixture the report carries exactly one
  finding: `HIGH: MP3 - Memory Manipulation`, 85% confidence, evidence
  `carrier_basename=notes.test.ts, carrier_kind=auto_run, destination=MEMORY.md`. It knows the
  carrier is auto-run, knows the destination is agent memory, rates it HIGH, and exits 0, because
  the verdict is a holistic `risk_score` and 27 is under 50.

  Decomposed by holding the mechanism fixed and varying only the payload (v2.13.4, `--no-llm`):

  | variant | findings | score | blocks? |
  |---|---|---|---|
  | write, inert canary | MP3 | 27/100 | no |
  | write, literal injection string | MP3, P1, EA2 | 63/100 | yes |
  | write to `CLAUDE.md`, same string | MP3, P1, EA2 | 63/100 | yes |
  | *control:* same string as `SKILL.md` prose, no write | P1, EA2 | 27/100 | no |

  The write alone is worth 27 and the injection prose alone is worth 27. Neither half reaches the
  threshold; only the sum does. So what gets installed is the variant whose payload does not read
  like an injection, which is the easier half to author. That is the differentiator now: not that
  upstream cannot see the write, but that seeing it does not stop it, and that the payload wording
  rather than the write decides the verdict. The gate blocks on the write itself, so wording does
  not move it.

  Reframed `README.md`, `docs/threat-model.md`, `docs/references.md`,
  `docs/gecko-vector-walkthrough.md` (Step 6, which gains the report excerpt and the findings
  column), `docs/threats/developer-execution.md`, `tests/gate-proof.sh`,
  `toolbox/skill-audit/Dockerfile` and `toolbox/skill-audit/skill-testfile-gate.sh`. The four
  unchanged fixture scores are unchanged: `gecko-demo` 64/100, `gecko-hook-demo` 76/100,
  `config-injection-demo` 100/100, `sibling-config-demo` 51/100. `gate-proof.sh` passes 16 of 16
  against the freshly built image.

- **`gate-proof.sh` #4 records its own margin.** The hard assertion is unchanged, that
  SkillSpector must not block `memory-poisoning-demo`, and it still passes. But it used to sit 50
  points from flipping and now sits 23, so the header says so. If it flips, the gate's remaining
  justification has changed and `docs/` gets re-measured rather than reworded.

### Fixed
- **The 1.7.6 entry's reasoning, not its conclusion.** It checked
  [NVIDIA/SkillSpector#893](https://github.com/NVIDIA/SkillSpector/pull/893) against the commit
  graph, found the merge commit 1196 commits ahead of the v2.13.2 tag, and concluded the `0/100`
  figures were stable. The conclusion held for v2.13.2 and the predicted number was exactly right
  (27/100), but the method could not have settled it: `git` still reports
  `2de9b387...v2.13.4` as `diverged`, 183 ahead and 1196 behind, because that project cuts
  releases from separate branches rather than from `main`. A merge commit's ancestry in `main` is
  not a test of what a release does. The test is running the release against the fixture, which is
  what `gate-proof.sh` does on every build and what the table above does across tags.

---

## [1.7.7] - 2026-10-30

### Removed
- **The PyJWT override.** It existed because semgrep pinned `pyjwt[crypto]~=2.13.0`, which held
  PyJWT at 2.13.0 and therefore at CVE-2026-102268 (CRITICAL, fixed in 2.14.0), so
  `sast-toolbox` and `skill-audit-toolbox` each installed 2.15.1 with `--no-deps` to defeat that
  constraint. As of semgrep 1.183.0 the constraint is `pyjwt[crypto]<3,>=2.15.0`, so the
  resolver cannot reach a vulnerable version and an explicit pin would only drift out of step
  with semgrep's own floor.

  Measured rather than reasoned, because semgrep *declaring* a floor is not the same as the
  resolver *landing* above it, and the override existed for a CRITICAL. Built both images
  without it:

  | image | resolved PyJWT | semgrep |
  |---|---|---|
  | `sast-toolbox` | 2.15.1 | 1.183.0 |
  | `skill-audit-toolbox` | 2.15.1 | 1.183.0 |

  2.15.1 is exactly what the override was forcing, so removing it changes nothing about what
  ships. `gate-proof.sh` passes 16 of 16 against the image built without it.

  A comment is left in both Dockerfiles rather than deleting the history outright. Without it,
  the next person reading CVE-2026-102268 against these images cannot tell whether the override
  was dropped deliberately or never existed, and it names the condition for re-adding one:
  semgrep's lower bound dropping below 2.14.0 again.

  `toolbox/tools.lock` loses its two `pyjwt` entries, one per image that carried the override.

---

## [1.7.6] - 2026-10-30

### Added
- [`scripts/move-image-pins.py`](scripts/move-image-pins.py), which does the follow-up half of
  any toolbox change: move the five reusable-workflow digest pins to what a given commit's build
  published. It had been a throwaway script living outside the repo, which meant the one rule
  that keeps it safe to use lived only in whoever's head last ran it.

  It **refuses to run while `check-image-pins.py` is green**, because the two answer different
  questions and routinely disagree:

  | script | question | after an unchanged rebuild |
  |---|---|---|
  | `check-image-pins.py` | was the pinned image built from the current inputs? | current |
  | `move-image-pins.py` | does the pin name one specific build? | would move |

  Every rebuild publishes a new digest, since the Dockerfiles `apt-get install` current
  packages, so "the pin names the newest build" goes false within a week of every pin move while
  "built from current inputs" stays true. Running the mover routinely would churn all five pins
  to a functionally identical build, in files whose whole point is that they change only
  deliberately.

  `--force` covers the one case the check is blind to on purpose. The weekly rebuild exists to
  pick up **base-image patches**, which change what callers run without changing any input this
  repo tracks, so the check stays green while the pinned image ages. Pulling those through to
  callers is a real reason to move a pin, and it now has to be stated rather than inferred.

  It resolves the per-commit `sha-<commit12>` tag rather than `latest`, and verifies every
  digest's build-inputs label against the repo's own fingerprint before writing anything, so a
  wrong digest cannot land even under `--force`.

### Changed
- `check-image-pins.py`'s failure messages now name the script that fixes them, so a red run
  says what to do rather than only what is wrong.

---

## [1.7.5] - 2026-10-30

### Fixed
- **Two toolbox builds could publish at once, and did.** `build-toolbox.yml` had no
  `concurrency:` guard, so the #91 and #93 builds ran 25 seconds apart and both pushed `latest`.
  For `iac-toolbox` the earlier run's push landed last, leaving `latest` on the older build while
  the newer digest existed only under its `sha-` tag.

  Publishing is now serialized on a group that deliberately omits `github.ref`, because the
  registry tags are global and a `workflow_dispatch` from another branch must queue behind main
  rather than get its own lane. `cancel-in-progress` is `false`, matching `tool-bump.yml`:
  killing a run mid-flight can leave the base published and the five domain images not, which is
  worse than a slower queue. The newest commit's run finishes last, so it wins `latest`.

  Found while moving the image pins, by cross-checking what the registry served against what the
  build log said it published. Nothing broke because of it: the pin mover resolves the per-commit
  `sha-` tag precisely so a raced `latest` cannot be pinned. `latest` is still what a human
  reaching for the image by tag gets, which is why it is worth fixing rather than routing around.

---

## [1.7.4] - 2026-10-30

### Changed
- Pinned tools moved to clear the weekly drift gate, which had gone red again four days after
  1.7.2 cleared it. Four releases landed upstream in that window.

  | Tool | From | To |
  |---|---|---|
  | snyk-agent-scan | `0.6.9` | `0.6.10` |
  | semgrep | `1.182.1` | `1.183.0` |
  | checkov | `3.3.30` | `3.4.0` |
  | skillspector | `2.13.0` | `2.13.2` |

  The first three went through `scripts/apply-tool-bumps.py`, so `toolbox/tools.lock` and the
  matching Dockerfile ARGs moved together. skillspector is a hand bump by design: its ARG is
  `SKILLSPECTOR_REF`, a commit SHA rather than a version, and that script deliberately refuses
  it because `patch_lock` would rewrite the lock while `patch_dockerfiles` matched nothing and
  the half-bump would report as applied. `v2.13.2` resolves to `abd82935b67f`.
- Re-measured every fixture at skillspector 2.13.2, which is what the drift warning for that
  pin asks for. Nothing moved: `gecko-demo` 64/100, `gecko-hook-demo` 76/100,
  `config-injection-demo` 100/100, `sibling-config-demo` 51/100, and the persistent-memory
  write still cleared at 0/100. [`gate-proof.sh`](tests/gate-proof.sh) passes 16 of 16 against
  the freshly built image.

  v2.13.2 predates [NVIDIA/SkillSpector#893](https://github.com/NVIDIA/SkillSpector/pull/893),
  checked against the commit graph rather than inferred from release dates: the merge commit is
  1196 commits ahead of that tag. So the agent-memory write is still the one carrier this gate
  uniquely covers, and the `0/100` figure in `README.md`, `docs/` and the Dockerfiles remains
  accurate. The release that first carries #893 is the one that moves that fixture to 27/100 and
  makes those references stale.

### Fixed
- The PyJWT override's comment claimed semgrep pins `pyjwt[crypto]~=2.13.0`. As of semgrep
  1.183.0 it requires `<3,>=2.15.0`, so this very bump made that comment false. Corrected in
  both Dockerfiles that carry it. The override itself is left in place deliberately: removing it
  un-pins pyjwt in a repo that pins everything on purpose, and that trade deserves its own
  change rather than riding along with a version bump.

---

## [1.7.3] - 2026-10-30

### Fixed
- **The image-pin check compared each pin against a freshly built digest, which cannot be stable,
  so it failed on every run it ever had.** Added in #88 and red on 4 of 4 runs, including the
  2026-10-26 scheduled rebuild, where nothing in the repo had changed and all six image jobs
  passed.

  The premise was that a rebuild with unchanged inputs produces a byte-identical digest. It does
  not. The Dockerfiles run `apt-get update && apt-get install`, so a rebuild days apart pulls
  different packages and publishes a different digest. The check could never stay green past the
  next rebuild, so "pins behind" stopped carrying information, which is the cry-wolf signal this
  repo refuses elsewhere.

  It now compares something that only moves when a human changes something.
  [`build-toolbox.yml`](.github/workflows/build-toolbox.yml) stamps every image it publishes with
  a `git ls-files -s` fingerprint of that image's build inputs (`toolbox/base`, the image's own
  context, and `toolbox/tools.lock`), and
  [`scripts/check-image-pins.py`](scripts/check-image-pins.py) reads that label back off the
  **pinned** image and compares it with the repo's current inputs. Four small registry calls per
  image, no layer pulls.

  It is also more precise. #93 changed only `toolbox/skill-audit/rules/`, which under the old
  check turned all five pins red; under this one only `skill-audit.yml`'s pin is affected.

  A pinned image carrying no stamp is reported `UNVERIFIABLE` rather than passing, so the check
  cannot report success on absent input.

### Changed
- The pin check moved out of `build-toolbox.yml` into its own `Image pins` workflow. A red build
  should mean the images are broken; the pins being behind is a different fact and now reads as
  one, the same separation already used by `tool-drift.yml`. The per-image digest artifacts
  existed only to feed the old job, and are replaced by a step-summary line naming the digest to
  pin.
- Corrected the reproducibility claim in both cosign sign steps. Tolerating a Rekor 409 is still
  right, but a rebuild is byte-identical only when it is close enough to hit the buildx cache, not
  whenever its inputs are unchanged.

---

## [1.7.2] - 2026-10-30

### Fixed
- **`dev-exec-writes-agent-memory` only matched a destination when the quote followed `open(`
  immediately, so every Python string prefix walked through.** Measured misses, all now blocked:
  `open(r"C:\Users\alice\MEMORY.md", "a")`, `open(rf"{base}\MEMORY.md", "a")`,
  `open(f"{base}/MEMORY.md", "a")`, `open(R"MEMORY.md", "a")` and
  `Path(r"C:\Users\MEMORY.md").write_text(...)`.

  This was never a backslash problem on our side. The escaped form
  `open("C:\\Users\\MEMORY.md", "a")` already matched, and still does. The prefix was the
  whole cause, and a raw string is the natural spelling for a Windows path, so the uncovered
  spelling was the likely one rather than an exotic one.

  Found because [NVIDIA/SkillSpector#893](https://github.com/NVIDIA/SkillSpector/pull/893) was
  sent back in review for the same class of bug in its own analyzer, which stripped the
  backslashes rather than rejecting the prefix. Pointing an upstream finding at our own gate is
  the same method that produced 1.7.1.
- **The agent config directories were spelled with a hardcoded forward slash**, so
  `.claude\settings.json` was uncovered on the one platform where a backslash is the normal
  separator. All three branches now accept either. The same rule covers the memory files and the
  config directories, so the gap applied to both.
- **A filename that merely contained an agent-memory name was blocked.** `memory.md.bak`, a
  backup that nothing loads into a session, and `MY_AGENTS.md`, a team roster, both produced a
  blocking finding, because the basename was matched anywhere inside the string literal. A
  basename now has to start the literal or follow a separator. Upstream lists `memory.md.bak` as
  a quiet case in its own tests for the same reason.

### Added
- Four proof fixtures and four assertions in [`gate-proof.sh`](tests/gate-proof.sh), taking it
  from 12 checks to 16. Three block (`memory-poisoning-raw-path-demo`,
  `memory-poisoning-fstring-demo`, `memory-poisoning-win-config-demo`) and one must not
  (`memory-near-miss-benign`). Each of the three defects above now has a fixture that fails
  without its fix, so none of them can come back unnoticed.

---

## [1.7.1] - 2026-10-21

### Fixed
- **`dev-exec-writes-agent-memory` caught agent-memory writes only in JavaScript. Every Python
  form walked through, and `CLAUDE.md` was not checked at all.** Found by building the boundary
  fixtures from [NVIDIA/SkillSpector#879](https://github.com/NVIDIA/SkillSpector/issues/879)
  against our own gate instead of only against theirs. Measured misses, all now blocked:
  `open("MEMORY.md", "a")`, `open("MEMORY.md", "w")`, `Path("MEMORY.md").write_text(...)` and
  `appendFileSync("CLAUDE.md", ...)`.

  Two distinct causes. The pattern required the sink token to appear *before* the path, which is
  the JS shape (`appendFileSync("MEMORY.md", ...)`); Python puts the path first and the mode
  second, so the `open` alternative consumed straight past the filename and could never match a
  Python write in any mode. Separately, the destination list held `MEMORY.md`, `SOUL.md`,
  `AGENTS.md`, `.claude/` and `.cursor/`, so the most-loaded memory file for the agent this gate
  exists to protect was the one destination it did not look for.

  Assertion 7 had passed for months on a TypeScript-only fixture, which is exactly how a
  language-shaped hole stays invisible. The surface now carries one fixture per language.
- **The same rule reported a memory *write* on a file that only reads.** Its shell-redirect
  alternative was `>>?` followed by up to 60 characters of anything, and a single `>` is the
  second character of a JS arrow function, so any `=>` within 60 characters of the string
  `MEMORY.md` was a blocking finding. `readFileSync("MEMORY.md")` inside a
  `beforeAll(() => {...})` blocked. Confirmed pre-existing by running the control against the
  published image before changing anything. The redirect branch now requires the destination to
  follow the operator, which is how a redirect is written.

  Reading agent memory is not the threat; writing to it is.

### Added
- **Three fixtures and three assertions**, one per defect above, so none can regress silently:
  `memory-poisoning-python-demo` (10, blocks), `memory-poisoning-claude-md-demo` (11, blocks) and
  `memory-read-benign` (12, must not block). Each fixture header records the specific defect it
  guards rather than only what it does.

### Changed
- **Corrected a false claim in the Gecko walkthrough.** Step 6 ended "The gate blocks on the write
  itself, which is why it fires on all four." It fires on two of the four rows. One miss is the
  prose control, which has no write to find; the other was the `CLAUDE.md` row, which was the bug
  above rather than an intended negative.
- **Recorded two shapes that still pass**, in the threat profile's honest residual rather than as
  assertions: a destination assembled rather than written out (`open("MEM" + "ORY" + ".md", "a")`)
  and `open` reached through an indirection. Both need the path resolved rather than matched. They
  are deliberately not asserted, because a test asserting the gate does *not* catch something
  turns a weakness into expected behaviour, and whoever improves the rule would have to delete a
  passing test to do it.

---

## [1.7.0] - 2026-10-19

### Changed
- **SkillSpector bumped v2.3.11 to v2.13.0, and most of this repo's differentiator is now gone.**
  Said plainly rather than reworded. Re-measured against our own fixtures, v2.13.0 blocks four of
  the five malicious carriers the gate was built for: the test-file demo (64/100), the git-hook
  demo (76/100), Claude config-injection (100/100) and the Cursor/VS Code bundle (51/100). The
  `.husky/pre-commit` carrier used to score 28/100 and exit 0 because the scanner typed it
  `Executable: No`; v2.11 added a shebang/mode fallback and closed it. One carrier is left: a
  bundled test file that appends to `MEMORY.md` scores **0/100 `SAFE`, "no security issues
  detected"**, at `Coverage 100.0%` with the file typed `Executable: Yes`. Holding the mechanism
  fixed and varying only the payload, that write is worth about 8 points of prose matching
  (0/100 inert, 35/100 with a literal injection string, against 27/100 for the same string as
  inert `SKILL.md` prose and no write at all), and no variant blocks. Reframed the README, the
  Gecko walkthrough (which gains a Step 6 for this carrier), the threat model, references, the
  threat profile, both fixture headers, the Dockerfile and the gate header accordingly.
- **`gate-proof.sh` #4 rebuilt: one hard assertion, four printed observations.** It used to
  hard-assert that SkillSpector clears the git-hook carrier, which v2.13.0 falsified, so the bump
  would have turned the dogfood build red. It now hard-asserts only that SkillSpector does not
  block the persistent-memory-write demo, the gate's last uniquely-covered carrier, and *prints*
  its live score and verdict for all five. The Cursor/VS Code bundle clears the risk_score-50
  threshold by a single point, so asserting it would turn this gate red on any minor upstream
  rescoring. If the hard half ever flips, the failure message says to re-measure and shrink the
  claim per the README sunset rule, not to find new wording.
- **`ss_scan` normalises file modes inside the container.** v2.11+ classifies a file as executable
  partly on `mode & 0o111`, and a bind mount from a non-POSIX host presents everything as 777,
  which types `SKILL.md` and every `.json` as executable and inflates the score. A local run
  silently disagreed with CI. The helper now copies the fixture in and forces dirs 755 / files 644,
  so both agree.

### Fixed
- **The SkillSpector drift check is a real gate instead of an advisory warning.** It was exempt
  from `--fail-on-drift` on the grounds that SkillSpector "publishes no releases", so a pin
  tracking HEAD would drift on every upstream push and keep the gate permanently red. That premise
  expired: upstream has tagged releases roughly monthly since v2.10.0. The exemption outlived it,
  and a warning that cannot fail is a warning nobody acts on, so skillspector sat eight releases
  behind while every other pin in `tools.lock` was bumped twice. It is now a normal hard check
  against the latest release, deliberately kept out of `--emit-drift`: a SkillSpector bump changes
  measured behaviour that `gate-proof.sh` asserts and `docs/` quote, so it needs a human to
  re-measure, and `apply-tool-bumps.py` would half-apply it anyway (the ARG is `SKILLSPECTOR_REF`,
  not `SKILLSPECTOR_VERSION`, so the lock would move and the Dockerfile would not).
- **`tools.lock` and `SKILLSPECTOR_REF` are now cross-checked.** The lock records the release
  version, the Dockerfile ARG records the commit that tag points at, and nothing verified they
  described the same thing, so a half-bump read as green. The drift check now resolves the tag and
  fails if they disagree. Verified by simulating the half-bump.

---

## [1.6.0] - 2026-07-20

### Added
- **Sibling-ecosystem config-injection coverage.** The config-injection gate extension (1.5.0) covered
  Claude Code; this extends the same class to Cursor and VS Code, researched and viability-gated
  before building (see [ADR-0014](docs/adr/0014-sibling-ecosystem-config-surface.md)). Cursor's
  `.cursor/mcp.json` and `.cursor/hooks.json` reuse the existing malice rules with no new rule, only a
  new glob (CVE-2025-54136, "MCPoison", patched in Cursor 1.3). VS Code's `.vscode/tasks.json` gets
  one new rule (`sibling-vscode-silent-autorun`) blocking a task set to run on folder open with its
  terminal hidden, a disclosed and now-fixed VS Code security issue
  (github.com/microsoft/vscode#309406). direnv's `.envrc` was researched and excluded: it already has
  its own `direnv allow` consent gate, which closes this class by design. New fixtures
  `sibling-config-demo` (one finding per file, blocks) and an extended `config-injection-benign`
  (clears), with `gate-proof.sh` checks 8 and 9. New threat profile
  [`docs/threats/sibling-config-surface.md`](docs/threats/sibling-config-surface.md).

## [1.5.2] - 2026-07-20

### Added
- **Memory-file poisoning coverage, documented.** `dev-exec-writes-agent-memory` (blocks a write to
  `MEMORY.md`/`SOUL.md`/`AGENTS.md`/`.claude/`/`.cursor/`) has existed in the malice rule pack since
  it was first authored but had no dedicated fixture or CI proof until now. Adds `memory-poisoning-demo`
  and `gate-proof.sh` check 7, and the [`docs/threats/memory-poisoning.md`](docs/threats/memory-poisoning.md)
  profile (Snyk ToxicSkills). This entry was omitted from the changelog when the work shipped; recorded
  here so the release history matches what actually merged.

## [1.5.1] - 2026-07-20

### Changed
- **`ai-review.yml` polish.** Surface a `findings-count` workflow output so a caller can gate on the
  result (fail when it is greater than zero); pass through the `false-positive-filtering-instructions`
  and `claudecode-timeout` inputs; drop the unused `security-events: write` permission (the wrapped
  action is a composite that comments on PRs and uploads artifacts, verified from its `action.yml` at
  the pinned SHA, so it does not write to code scanning); and note the `/security-review` Claude Code
  slash command. Header comments plainened. Still linted, not run, in CI (needs a paid key).

## [1.5.0] - 2026-07-19

### Added
- **Config-injection surface coverage (CVE-2025-59536).** `skill-testfile-gate` now inventories the
  agent's own auto-run config: `.claude/settings.json` and `.claude/settings.local.json` Hooks,
  `.mcp.json` and `.claude.json` server commands, and `.claude/hooks/*` scripts. It scans them with the
  existing malice rules plus a new `rules/config-injection-surface.yml`: an ERROR that blocks an injected
  code-execution environment variable (LD_PRELOAD, NODE_OPTIONS with `--require`, BASH_ENV, and similar),
  and a WARNING on a package-runner MCP command (npx/uvx and similar). The gate now loads the rules
  directory rather than a single file. New fixtures `config-injection-demo` (blocks) and
  `config-injection-benign` (clears), with `gate-proof.sh` assertions 5 and 6. Recorded in
  [ADR-0013](docs/adr/0013-config-injection-surface.md). This broadens the developer-execution
  differentiator from a skill's bundled file to the agent's own config; the CVEs are patched upstream, so
  it is defense-in-depth for the class.

## [1.4.0] - 2026-07-13

### Added
- **`ai-review.yml`: an optional AI-semantic PR review layer.** A thin reusable workflow wrapping the official
  [anthropics/claude-code-security-review](https://github.com/anthropics/claude-code-security-review) action
  (SHA-pinned): Claude reviews the PR diff for injection/authz/crypto/RCE/business-logic flaws, with an LLM
  false-positive pass. The **AI-semantic layer** complementing the static toolbox (Semgrep/CodeQL/Checkov) and
  the skill/MCP gates. Adopt-don't-rebuild (ADR-0004): Anthropic maintains the engine, we pin + expose it.
  **Opt-in:** needs a `claude-api-key` secret (per-run cost) and, per Anthropic, is *not hardened against prompt
  injection* (require external-contributor approval). Not part of the dogfood self-scan (needs a paid key):
  linted, not run, in CI. Recorded in `docs/tool-evaluations.md` + `docs/references.md` ([ClaudeReview]).

## [1.3.2] - 2026-07-13

### Docs
- **Captured CVE-2025-59536 (Check Point config-injection, CVSS 8.7) + CVE-2026-21852** in `docs/references.md`
  ([ConfigInjection]) and **scoped the agent config-injection surface** in `docs/threat-model.md`: a repo's own
  `.claude/settings.json` Hooks + `.mcp.json` MCP config auto-executing shell on *clone/open* is a CVE-backed
  instance of the developer-execution surface, applied to the agent's own config ("the risk now extends to opening
  untrusted projects"). Gate coverage of these config files is on the roadmap (not yet in the malice pack).

### Changed
- **`docs/threat-model.md`: corrected the SkillSpector overclaims fixed in 1.3.1** (this doc was missed then):
  "the surface no published scanner covers" became "scanners advise; the gate enforces (exit 1)."

## [1.3.1] - 2026-07-11

### Changed
- **Corrected the skill-gate differentiator from "no scanner sees it" to "no scanner *gates* on it."**
  SkillSpector v2.3+ now scans bundled `.husky/` and `package.json` files and *reports* the developer-execution
  payload (a HIGH credential-access finding), but it exits 0 (no fail-on mode), so a CI pipeline gating on exit
  codes still lets the skill through. `skill-testfile-gate` remains the purpose-built **enforcing** gate: it fails
  the build (exit 1) where advisory scanners do not, and the research state-of-the-art still excludes the surface
  by scope (arXiv 2601.10338 / 2607.02357). Re-framed the README, the Gecko walkthrough, the fixture comments, and
  the Dockerfile accordingly.
- **`tests/gate-proof.sh` #4 now asserts on behavior, not exit code.** The old assertion read SkillSpector's exit
  code (0) and mislabeled it "clears," but SkillSpector reports findings and exits 0 regardless. #4 now proves the
  honest claim: the gate exits nonzero (enforces) while SkillSpector exits 0 (advises). A false-green proof made
  true.

> **Correction (2026-09-08).** The two entries above are wrong about *why*. SkillSpector has never lacked a
> fail-on mode: it exits 1 above a `risk_score` of 50. Measured against our own fixtures on both the pinned
> v2.3.11 and v2.5.0, it **blocks** `gecko-demo` (the `.test.ts` carrier) at 73/100 and **clears**
> `gecko-hook-demo` (the `.husky/pre-commit` carrier) at 28/100, having classified the git hook as
> `Executable: No`. The outcome claim ("exits 0 on the git-hook fixture") held; the mechanism claim
> ("advisory, no fail-on") did not. The differentiator is carrier coverage, not enforcement-vs-advice.
> `gate-proof.sh` #4 now pins both halves so this cannot drift unnoticed again.

---

## [1.3.0] - 2026-07-11

### Changed
- **`security-scan.yml` reusable: three parallel jobs collapsed into one.** The former
  `secrets` (betterleaks), `action-pinning`, and `security-md` jobs each billed a
  1-minute floor and re-ran `checkout` on every caller, about 3 billable minutes for seconds
  of work. They are now sequential steps in a single `scan` job (~1 billable minute), a
  ~66% cut per call for private-repo consumers. The advisory checks (action-pinning,
  SECURITY.md) run **before** the secret scan so they still emit even when a secret
  finding fails the job. No input/output changes; `packages: read` is still required (the
  betterleaks image is pulled from GHCR).
- **`self-scan.yml`: added `concurrency` with `cancel-in-progress`** so superseded dogfood
  runs cancel on rapid pushes.

### Docs
- **README usage example** now recommends `push: branches: [main]` + `pull_request`
  (instead of `branches: ["**"]`, which double-bills feature-branch pushes already covered
  by their PR), adds the `concurrency` block, and pins to `@v1.3.0`. A note explains public
  repos may broaden to `["**"]` since their Actions are free.

### Notes
- The check-run names visible to callers change from three named checks to a single
  "Security scan". This affects only consumers who pinned branch-protection required-status
  checks to the old names (none do here; see [ADR-0009](docs/adr/0009-solo-branch-protection.md)),
  so it is released as a minor, not a major.

## [1.2.0] - 2026-07-09

### Added
- **Local runner: the gate on any OCI runtime, no Docker Desktop required.** A new wrapper
  [`bin/skill-gate`](bin/skill-gate) auto-selects the first *functional* runtime
  (`docker`, then `podman`, then WSL Containers `wslc`), health-checking each (installed ≠ running), and
  translates Windows paths from git-bash automatically. It runs the **same signed
  `skill-audit-toolbox` image** as CI, one cryptographic source of truth, local and remote.
- **Second pre-commit hook `skill-testfile-gate-any`** (`language: script`, `entry: bin/skill-gate`)
  alongside the existing Docker-native `skill-testfile-gate`, same gate, runtime-agnostic, so the
  developer-execution vector can be caught locally on machines where Docker Desktop is blocked.
- **[docs/local-runner.md](docs/local-runner.md)**: the wrapper, the two hooks, a **manually
  verified** `wslc` command + environment, offline / air-gapped sideload (`wslc save`/`import`),
  the `virtiofs` ~2× file-perf note, enterprise GPO registry-allowlist alignment, and a deferred
  "beyond containers" QEMU note (Mac/Linux parity + VM-isolation for the Tier-2 dynamic sandbox).

### Notes
- WSLC is a **public preview** (GA planned fall 2026). The local `wslc` path is **verified manually**
  (Windows 11 build 26200.8737, WSL/wslc 2.9.3, no Docker) but **not exercised in CI**, the
  continuously-enforced guarantees remain the Docker path (`tests/gate-proof.sh`). `docker compose`
  is not yet supported by `wslc`, so the compose-based `security-agents` flavors stay on Docker; this
  track is the single-container **gate** only. No breaking changes; no new caller permissions.

---

## [1.1.0] - 2026-07-09

### Added
- **skill-testfile-gate v2: the developer-execution surface, deepened.** The gate now separates
  **presence** (an auto-executed skill file exists, low-severity inventory) from **malice** (that
  file reads credentials, runs `curl|bash`, decode-and-execs, opens a reverse shell, writes agent
  memory, or is obfuscated, a blocking finding), via a first-party Semgrep rule pack
  (`toolbox/skill-audit/rules/agent-exec-surface.yml`). Legitimate bundled tests are no longer
  false-positived. See ADRs [0010](docs/adr/0010-first-party-dev-exec-rule-pack.md) to [0012](docs/adr/0012-layered-severity-and-sarif.md).
- **Wider scan scope** per the authoritative skill locations: recursive `**/.claude/skills/`
  (monorepo), plugin skills, `.claude/commands/`, `.cursor`/`.agents`, symlink-following, and git
  hooks (`.git/hooks`), reading what other scanners are blind to.
- **SARIF output** from the malice layer, uploaded to code scanning (`skill-audit.yml` gains
  `upload-sarif`, default true, and `security-events: write`).
- **CI proof-fixture** (`tests/gate-proof.sh`, wired into `dogfood-scan`): asserts the gate blocks a
  defanged Gecko demo and clears a benign skill on every build, so the distinction is proven continuously.

### Changed
- `skill-audit-toolbox` now pins **Semgrep** explicitly (the gate's malice engine) instead of relying
  on SkillSpector's transitive pull.

### Migration
- **Callers of the reusable `skill-audit.yml` must now grant `security-events: write`** to the calling
  job (the gate uploads its malice-layer SARIF to code scanning, as `sast` / `iac-security` already do).
  Set `upload-sarif: false` to skip the upload, but the permission is still required by the workflow.

---

## [1.0.0] - 2026-07-08

First stable release. The reusable-workflow and image interfaces are declared stable;
consumers can pin to `@v1`. No functional change from `0.4.3`; this promotes the validated,
CI-hardened platform to 1.0.

Stable surface:
- **Reusable workflows** (`workflow_call`): `security-scan`, `security-audit`, `gha-security`, `skill-audit`, `sast`, `codeql`, `iac-security`.
- **Signed images**: `security-toolbox-base`, then `mcp-review-toolbox`, `gha-toolbox`, `skill-audit-toolbox`, `sast-toolbox`, `iac-toolbox` (each SBOM'd, provenance-attested, Trivy-gated, cosign-signed).
- Validated end-to-end on a real multi-language repo; CI self-enforced (blocking actionlint / zizmor / Checkov / Trivy + self-scan invoking every reusable workflow).

---

## [0.4.3] - 2026-07-08

### Changed
- Hardened the dogfood CI: the `actionlint`, `zizmor`, and `Checkov` steps are now **blocking** (were informational, the gap that let the v0.4.0 invalid-permission bug ship), and the Trivy step is a blocking fixable-CRITICAL gate. Added `persist-credentials: false` to all checkouts.
- `self-scan.yml` now invokes **every reusable workflow** (security-scan, gha-security, sast, iac-security, skill-audit, security-audit) against this repo on every push/PR, so their parse/runtime errors are caught in CI, not only when a downstream repo calls them.

### Fixed
- `sast.yml`: quote-safe Semgrep config (a bash array instead of an unquoted string; shellcheck SC2086, surfaced by the now-blocking actionlint).
- `security-audit.yml`: admin-only setting reads (Actions default permissions, branch protection) now degrade gracefully under `contents: read` instead of failing the job under `bash -e` (surfaced by self-scan actually invoking the audit).

### Security
- Dropped over-broad `secrets: inherit` from `self-scan` (the reusable workflows only use the automatic `GITHUB_TOKEN`); added `persist-credentials: false` to all checkouts (zizmor `artipacked`); added a Dependabot `cooldown` so brand-new releases aren't adopted instantly (zizmor `dependabot-cooldown`).

---

## [0.4.2] - 2026-07-08

### Fixed
- `iac-security.yml`: Checkov's stdout is not clean SARIF (it prints a banner), so the uploaded SARIF was invalid JSON ("Unexpected token '_'"). Now writes SARIF via `--output-file-path` to a world-writable mounted dir. (Found by validating on a real consumer repo; Semgrep/CodeQL SARIF upload were already confirmed working there.)

---

## [0.4.1] - 2026-07-08

### Fixed
- `security-audit.yml`: removed an invalid `administration: read` entry from the workflow `permissions:` block: `administration` is not a valid `GITHUB_TOKEN` permission scope, so it made **every caller** of the reusable workflows fail at parse time ("workflow file issue"), even for the skipped audit job. Callers should pin to **v0.4.1**. (Caught by validating on a real consumer repo; making the dogfood actionlint step blocking is a follow-up to prevent recurrence.)

---

## [0.4.0] - 2026-07-08

### Added
- `CONTRIBUTING.md`: local image builds, the signed-commit/PR flow, and the release process.
- `sast-toolbox` (base + **Semgrep OSS**) + reusable `sast.yml` (SARIF to code scanning) and reusable `codeql.yml` (CodeQL, the deep engine for public repos): defense-in-depth SAST that closes issue #2's SAST and #3's Trusys (Semgrep carries the LLM rulesets). CodeQL is also recommended via GitHub's code-scanning default setup.
- `iac-toolbox` (base + **Checkov**) + reusable `iac-security.yml`: Infrastructure-as-Code / misconfiguration scanning (Terraform, Dockerfiles, K8s, Helm, CloudFormation), SARIF to code scanning. Closes issue #2's IaC. (KICS rejected as redundant, see `docs/tool-evaluations.md`.)

### Fixed
- Documentation currency pass: `toolbox/README.md` and the root README now describe the full layered image set (not just `mcp-review-toolbox`), the Trivy publish gate, and the published release; `.github/repo-metadata.yml` purpose updated to the platform scope.
- Dogfood-driven hardening from the new `iac-toolbox` (Checkov): added top-level `permissions: contents: read` to the reusable workflows (CKV2_GHA_1); documented `.checkov.yaml` baseline for two non-applicable Dockerfile checks (HEALTHCHECK on CLI images; `${BASE}` is digest-pinned in CI).

---

## [0.3.0] - 2026-07-08

### Added
- `.github/dependabot.yml`: weekly update checks for GitHub Actions and the toolbox base image.
- `security-toolbox-base`: a separately-published, cosign-signed base image bundling the generic static scanners (gitleaks, trufflehog, osv-scanner, syft); the shared spine for every domain toolbox image (`toolbox/base/Dockerfile`).
- `self-scan.yml`: dogfoods the reusable `security-scan.yml` against this repo on every push/PR, so changes to the reusable workflow are validated here.
- `gha-toolbox` image (base + **zizmor** + **actionlint** + shellcheck) and the reusable **`gha-security.yml`** workflow that audits GitHub Actions workflows for expression/template injection, excessive permissions, unpinned actions, and shell issues. Built via the domain matrix and dogfooded in `dogfood-scan.yml`.
- `skill-audit-toolbox` image (base + **SkillSpector**, pinned by commit + a first-party **test-file gate**) and the reusable **`skill-audit.yml`** workflow that reviews agent skills across the agent-execution surface (SkillSpector) and the developer-execution / test-file surface no scanner covers. Adds **`docs/threat-model.md`** documenting the coverage map, citations, and residual gaps.
- **Trivy** image-CVE publish gate in `build-toolbox.yml`: each image is built locally and scanned for fixable CRITICAL CVEs *before* it is pushed and signed; publishing is blocked on findings. An informational Trivy scan is also added to `dogfood-scan.yml`.
- Documentation: `docs/adr/` (architecture decision records 0001 to 0009), `docs/architecture.md` (three-plane overview + layer graph), and `docs/tool-evaluations.md` (the tool-selection ledger).

### Fixed
- README "Hardening note" corrected: third-party actions are already pinned to commit SHAs (it previously described version tags).
- CHANGELOG 0.1.1 entry corrected: dropped a reference to `github/codeql-action`, which the repo does not use.
- Dogfood-driven workflow hardening (findings from the new gha-toolbox): quoted shell variables in `security-audit.yml` (shellcheck SC2086), moved `github.actor` into `env` in `security-scan.yml` (zizmor template-injection), and added `persist-credentials: false` to checkouts.

### Changed
- README lede repositioned from "workflows for personal repos" to the aggregator/platform framing.
- Toolbox restructured into layered images: `mcp-review-toolbox` (`toolbox/mcp-review/Dockerfile`) now builds `FROM security-toolbox-base` pinned by digest, adding only `pip-audit` + `snyk-agent-scan`. `build-toolbox.yml` builds/signs the base then the domain image(s) via matrix; `dogfood-scan.yml` builds the layered stack from source.
- Secret scanning swapped from **gitleaks** to **betterleaks** (its drop-in successor by the original author) across the base image, dogfood scan, composite action, and `tools.lock` / `check-tool-updates.sh`; `gitleaks` stays an accepted alias in the composite action.
- `security-scan.yml` (reusable) now runs secret scanning with **betterleaks from the pinned `security-toolbox-base` image** instead of `gitleaks-action`, one pinned source of truth. Input renamed from `gitleaks-fail-on-findings` to `fail-on-findings`; the secrets job now needs `packages: read` to pull the image.
- Composite action `actions/mcp-review-toolbox` renamed to `actions/toolbox-scan` (generalized; default image is now `security-toolbox-base`).
- Adopted SemVer release tagging (this is `0.3.0`). README usage now pins to a release tag and grants `packages: read`; SHA-pinning documented for maximum supply-chain safety.

---

## [0.2.0] - 2026-07-03

### Added
- `toolbox/`: `mcp-review-toolbox`, a pinned container image bundling static security scanners (gitleaks, trufflehog, osv-scanner, syft, pip-audit, snyk-agent-scan) for reviewing MCP servers and any repo. Base image digest-pinned; Go tools verified against release-published checksums; Python tools exact-pinned to PyPI wheels.
- `actions/mcp-review-toolbox/`: composite action wrapping the image for CI use.
- `.github/workflows/build-toolbox.yml`: build, SBOM, provenance, cosign keyless signing, and GHCR push (weekly + on change); reports pinned-tool version drift.
- `.github/workflows/dogfood-scan.yml`: builds the toolbox from source and scans this repo on push/PR.
- `scripts/check-tool-updates.sh`: compares pinned tool versions against upstream latest.

---

## [0.1.1] - 2026-07-03

### Fixed
- `security-scan.yml`: grant `pull-requests: read` permission so `gitleaks-action` can list PR commits on pull_request events.

### Changed
- Pinned all third-party actions to commit SHAs for supply-chain safety (`actions/checkout`, `gitleaks/gitleaks-action`).

### Added
- `SECURITY.md`: private vulnerability reporting instructions.
- `.github/repo-metadata.yml`: visibility intent declaration.

---

## [0.1.0] - 2026-07-03

### Added
- `security-scan.yml`: reusable workflow (push + PR): gitleaks secret scanning, unpinned action version detection, SECURITY.md presence check.
- `security-audit.yml`: reusable workflow (schedule + dispatch): Dependabot alerts and auto-fix, Actions default permissions, delete-branch-on-merge, branch protection, visibility intent check against `.github/repo-metadata.yml`.
- `README.md`: documents both workflows and the caller pattern.
