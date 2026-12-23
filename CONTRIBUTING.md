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
2. Merge that PR with a merge commit, not a squash: `gh pr merge <number> --merge`.
3. Tag the PR's last commit, annotated and signed: `git tag -s vX.Y.Z -m vX.Y.Z <commit>`. Move the
   major tag (`git tag -f vN vX.Y.Z`).
4. Push tags, then `gh release create vX.Y.Z --notes-file <that CHANGELOG section>`.

The merge commit keeps the release commit from being the newest one on `main`. That matters to callers
that pin a commit and let Dependabot move the pin:

- A pin to a commit without a version tag follows `main`.
- A pin to a release commit moves only to the next release. If that commit were the newest one on
  `main`, callers that follow `main` would land on it and miss every change until the next release.
- Dependabot counts a caller's `cooldown` from the newest release. For that long after a release, it
  moves no pin to this repo.

## Design docs

[`docs/architecture.md`](docs/architecture.md) · [`docs/adr/`](docs/adr/) ·
[`docs/threat-model.md`](docs/threat-model.md). Read these before proposing structural
changes.
