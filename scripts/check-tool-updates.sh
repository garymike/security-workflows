#!/usr/bin/env bash
# Compare the tool versions pinned in toolbox/tools.lock against the latest
# available upstream, once that has been out for a week.
#
# These tools are pinned by download URL and commit SHA, not by a package
# manifest, so Dependabot cannot see any of them. This script is the only thing
# that can. It ran weekly and non-blocking for months while nine of eleven pins
# drifted, until one of them (a CVE in a vendored Go binary) broke the build:
# a warning on a green job reads exactly like no warning at all.
#
# So it now has two modes. Default stays advisory for local use. --fail-on-drift
# exits 3 when anything is behind, which is what CI runs, and it writes a table
# to $GITHUB_STEP_SUMMARY so the state is legible without opening a log.
#
# Requires: gh (with GH_TOKEN), curl, python3 — all present on GitHub runners.
set -uo pipefail

FAIL_ON_DRIFT=0
EMIT_DRIFT=""
while [ $# -gt 0 ]; do
  case "$1" in
    --fail-on-drift) FAIL_ON_DRIFT=1 ;;
    # Machine-readable drift for scripts/apply-tool-bumps.py: one
    # "name<TAB>pinned<TAB>latest" row per behind tool. Separate from the human
    # output on purpose, so the bump automation never has to parse a log.
    --emit-drift)
      EMIT_DRIFT="${2:-}"
      [ -n "$EMIT_DRIFT" ] || { echo "--emit-drift needs a file path" >&2; exit 2; }
      shift
      ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
  shift
done
# How many days a release has to be out before it counts here. Most malicious releases are found
# and withdrawn within that time, and these tools run in every repo that calls this one. It is the
# wait those repos also set for Dependabot. For a fix that cannot wait, set it to 0.
MIN_RELEASE_AGE_DAYS="${MIN_RELEASE_AGE_DAYS:-7}"
[[ "$MIN_RELEASE_AGE_DAYS" =~ ^[0-9]+$ ]] || {
  echo "MIN_RELEASE_AGE_DAYS must be a whole number of days, not '$MIN_RELEASE_AGE_DAYS'" >&2
  exit 2
}

# Truncate up front so a run that finds no drift leaves an empty file rather
# than yesterday's rows.
[ -n "$EMIT_DRIFT" ] && : > "$EMIT_DRIFT"
DRIFTED=0
SUMMARY="${GITHUB_STEP_SUMMARY:-}"
[ -n "$SUMMARY" ] && {
  echo "## Pinned tool drift" >> "$SUMMARY"
  echo "" >> "$SUMMARY"
  echo "A release counts once it has been out for $MIN_RELEASE_AGE_DAYS days." >> "$SUMMARY"
  echo "" >> "$SUMMARY"
  echo "| Tool | Pinned | Latest | Status |" >> "$SUMMARY"
  echo "|---|---|---|---|" >> "$SUMMARY"
}
row() { [ -n "$SUMMARY" ] && echo "| $1 | \`$2\` | \`$3\` | $4 |" >> "$SUMMARY"; }

lock="$(dirname "$0")/../toolbox/tools.lock"

# A tool can be listed once per image that ships it (semgrep appears under both
# skill-audit and sast), so collapse to unique values. Two DIFFERENT versions for
# one tool is itself a defect, and is reported rather than silently taking one.
pinned() {
  local vals; vals="$(grep -E "^$1[[:space:]]" "$lock" | awk '{print $2}' | sort -u)"
  if [ "$(printf '%s
' "$vals" | grep -c .)" -gt 1 ]; then
    echo "::error::$1 is pinned to more than one version in tools.lock: $(printf '%s' "$vals" | tr '
' ' ')" >&2
    DRIFTED=1
  fi
  printf '%s
' "$vals" | head -1
}

# Both take the name upstream and the pinned version. They print the newest version that counts
# and, after a tab, a newer one that is still waiting. GitHub is asked for 50 releases because one
# major version can bring dozens of release candidates (betterleaks 2.0.0 had 23).
gh_newest() { gh api "repos/$1/releases?per_page=50" 2>/dev/null | newest "$2"; }
pypi_newest() {
  curl -fsSL -H 'Accept: application/vnd.pypi.simple.v1+json' "https://pypi.org/simple/$1/" 2>/dev/null \
    | newest "$2"
}
newest() { python3 "$(dirname "$0")/newest-release.py" "$1" "$MIN_RELEASE_AGE_DAYS"; }

check() { # name, gh_newest or pypi_newest, what it is called there
  local name="$1" cur latest waiting
  cur="$(pinned "$name")"
  IFS=$'\t' read -r latest waiting <<< "$("$2" "$3" "$cur")"
  waiting="${waiting:+; $waiting is waiting}"
  if [ -z "$latest" ]; then
    # Unresolvable upstream is not drift, but it is not a clean check either:
    # say so loudly rather than letting a network blip read as "up to date".
    echo "::warning::$name: could not resolve the latest version upstream (check skipped, NOT verified current)."
    row "$name" "$cur" "?" "could not resolve"
  elif [ "$cur" != "$latest" ]; then
    echo "::warning::$name pinned at $cur but $latest is available — bump toolbox/tools.lock and the matching Dockerfile ARG."
    row "$name" "$cur" "$latest" "**behind**$waiting"
    [ -n "$EMIT_DRIFT" ] && printf '%s\t%s\t%s\n' "$name" "$cur" "$latest" >> "$EMIT_DRIFT"
    DRIFTED=1
  else
    echo "  $name: up to date ($cur)$waiting"
    row "$name" "$cur" "$latest" "current$waiting"
  fi
}

echo "Checking pinned tool versions against upstream..."
check betterleaks     gh_newest   betterleaks/betterleaks
check trufflehog      gh_newest   trufflesecurity/trufflehog
check osv-scanner     gh_newest   google/osv-scanner
check syft            gh_newest   anchore/syft
check pip             pypi_newest pip
check pip-audit       pypi_newest pip-audit
check snyk-agent-scan pypi_newest snyk-agent-scan
check zizmor          pypi_newest zizmor
check actionlint      gh_newest   rhysd/actionlint
check semgrep         pypi_newest semgrep
check checkov         pypi_newest checkov
check trivy           gh_newest   aquasecurity/trivy

# SkillSpector: a hard check, like every other tool, against the latest RELEASE.
#
# This used to be advisory. The old reasoning was that SkillSpector "publishes no
# releases", so the pin tracked HEAD and moved on every upstream push; failing on
# that would have kept this gate permanently red no matter what anyone did. That
# premise expired — upstream has tagged releases roughly monthly since v2.10.0 —
# and the exemption outlived it. A warning that cannot fail is a warning nobody
# acts on: skillspector sat eight releases behind while every other pin in this
# file was bumped twice.
#
# Deliberately NOT written to --emit-drift. That file is the auto-bump queue, and a
# SkillSpector bump is not mechanical: it changes measured scanner behaviour that
# tests/gate-proof.sh hard-asserts and that docs/ quote by number, so a human has to
# re-measure the fixtures first. apply-tool-bumps.py would also half-apply it — the
# ARG is SKILLSPECTOR_REF, not SKILLSPECTOR_VERSION, so patch_lock() would rewrite
# tools.lock, patch_dockerfiles() would match nothing, and the bump would report
# success while the image still installed the old commit.
ss_pinned="$(pinned skillspector)"
IFS=$'\t' read -r ss_latest ss_waiting <<< "$(gh_newest NVIDIA/SkillSpector "$ss_pinned")"
ss_waiting="${ss_waiting:+; $ss_waiting is waiting}"
if [ -z "$ss_latest" ]; then
  echo "::warning::skillspector: could not resolve the latest release upstream (check skipped, NOT verified current)."
  row "skillspector" "$ss_pinned" "?" "could not resolve"
elif [ "$ss_pinned" != "$ss_latest" ]; then
  echo "::warning::skillspector pinned at $ss_pinned but $ss_latest is available — bump tools.lock and SKILLSPECTOR_REF together, then re-measure tests/fixtures (docs/threats/developer-execution.md)."
  row "skillspector" "$ss_pinned" "$ss_latest" "**behind** (bump by hand)$ss_waiting"
  DRIFTED=1
else
  echo "  skillspector: up to date ($ss_pinned)$ss_waiting"
  row "skillspector" "$ss_pinned" "$ss_latest" "current$ss_waiting"
fi

# The lock records the version, the Dockerfile ARG records the bytes, and nothing
# else checks that they still describe the same commit. A half-bump reads as green.
ss_ref="$(sed -n 's/^ARG SKILLSPECTOR_REF=\([0-9a-f]\{40\}\).*/\1/p' \
  "$(dirname "$0")/../toolbox/skill-audit/Dockerfile" | head -1)"
ss_tag_sha="$(gh api "repos/NVIDIA/SkillSpector/commits/v${ss_pinned}" --jq '.sha' 2>/dev/null)"
if [ -z "$ss_ref" ]; then
  echo "::warning::skillspector: could not read SKILLSPECTOR_REF from toolbox/skill-audit/Dockerfile (lock/ARG agreement NOT verified)."
elif [ -z "$ss_tag_sha" ]; then
  echo "::warning::skillspector: could not resolve tag v${ss_pinned} upstream (lock/ARG agreement NOT verified)."
elif [ "$ss_ref" != "$ss_tag_sha" ]; then
  echo "::error::skillspector: tools.lock says ${ss_pinned} (v${ss_pinned} = ${ss_tag_sha:0:12}) but SKILLSPECTOR_REF is ${ss_ref:0:12}. The record and the installed bytes disagree."
  DRIFTED=1
fi

if [ "$DRIFTED" -eq 1 ] && [ "$FAIL_ON_DRIFT" -eq 1 ]; then
  [ -n "$SUMMARY" ] && {
    echo "" >> "$SUMMARY"
    echo "Bump \`toolbox/tools.lock\` and the matching Dockerfile ARG together, then let the build gate rebuild and rescan." >> "$SUMMARY"
  }
  echo "::error::pinned tools have drifted from upstream (see the table above)."
  exit 3
fi
exit 0
