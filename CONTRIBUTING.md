# Contributing

This is a small, security-focused platform; the bar is pinned, signed, and dogfooded.
A few conventions keep it that way.

## Local development

Build the layered images (base first, then any domain image `FROM` the local base):

```bash
docker build -t security-toolbox-base:ci ./toolbox/base
docker build --build-arg BASE=security-toolbox-base:ci -t gha-toolbox:ci ./toolbox/gha
# run a scanner
docker run --rm -v "$PWD:/src:ro" -w /src gha-toolbox:ci actionlint -color
```

`dogfood-scan.yml` runs this whole flow in CI on every PR. If it builds and passes
locally, it'll pass there.

## Adding or updating a scanner

This repo is an aggregator, not a fork
([ADR-0004](docs/adr/0004-aggregator-not-a-fork.md)): pin an upstream tool as an artifact;
never vendor its source. To add or bump one:

1. Update the tool's `ARG` in the relevant `toolbox/*/Dockerfile` and its line in
   [`toolbox/tools.lock`](toolbox/tools.lock).
2. Keep `scripts/check-tool-updates.sh` in sync with `toolbox/tools.lock`. The weekly
   `tool-drift.yml` runs it with `--fail-on-drift` and fails when a pin is behind, so a
   new tool that is not listed there is a tool nothing is watching. Run it locally with
   no flag for an advisory pass.
3. Record the selection decision in [`docs/tool-evaluations.md`](docs/tool-evaluations.md).
4. First-party code is only for a documented gap with no upstream answer, and carries a
   sunset rule (see `skill-testfile-gate`).

A new release counts once it has been out for 7 days (`MIN_RELEASE_AGE_DAYS` in
`scripts/check-tool-updates.sh`), because most malicious releases are found and withdrawn within
that time. From then on the weekly `tool-bump.yml` proposes it, and `tool-drift.yml` goes red while
the pin is behind.

- **For a security fix that cannot wait**, change that tool's pin yourself, as above. A pin that
  moved early does not fail the drift check.
- **The packages that pip installs along with a tool wait as well.** They aren't pinned: every build
  takes the newest versions that have been out for 7 days (`--uploaded-prior-to P7D` in the
  Dockerfiles). To let a fix for one of them in early, add it with its exact version to both
  `pip install` commands, and take it out again once that release is a week old. The image build
  shows when this is needed: Trivy blocks the publish while a critical fix is out but not in the
  image.

## Change flow

`main` is protected ([ADR-0009](docs/adr/0009-solo-branch-protection.md)): every change
goes through a PR with a signed commit and must pass the CI gate before merge.

- **Sign your commits.** Configure SSH commit signing and register the key on GitHub as a
  *Signing Key*; `main` requires verified signatures.
- Branch, open a PR, get CI (`dogfood-scan`) green, then merge. No direct pushes to `main`.

## Releases

SemVer, mirroring the process documented for `garymike/skills`:

1. In a release PR, roll `CHANGELOG.md` `[Unreleased]` to `[X.Y.Z]` with a date, and move the `rev:`
   examples in `README.md`, `docs/local-runner.md` and `.pre-commit-hooks.yaml` to `vX.Y.Z`.
2. Merge it, then tag the commit it left on `main`, annotated and signed:
   `git tag -s vX.Y.Z -m vX.Y.Z <commit>`. Move the major tag (`git tag -f vN vX.Y.Z`).
3. Push tags, then `gh release create vX.Y.Z --notes-file <that CHANGELOG section>`.
4. Merge another PR within 7 days, so the release is no longer the newest commit on `main`. The weekly
   tool bump usually does this.

Step 4 is for callers that pin a commit and let Dependabot move the pin:

- A pin to a commit without a version tag follows `main`.
- A pin to a release commit moves only to the next release. A caller that follows `main` and lands on a
  release misses every change until the next one.
- Dependabot counts a caller's `cooldown` (7 days in the live repos) from the newest release. Until it
  ends, Dependabot moves no pin to this repo.

## Design docs

[`docs/architecture.md`](docs/architecture.md) · [`docs/adr/`](docs/adr/) ·
[`docs/threat-model.md`](docs/threat-model.md). Read these before proposing structural
changes.
