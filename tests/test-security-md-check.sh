#!/usr/bin/env bash
# Runs the real SECURITY.md steps out of security-scan.yml and security-audit.yml, under the
# runner's `bash -e`, against a fake `gh`.
#
# Why: every caller runs these two steps (22 repos at the time of writing), and both must give
# the same verdict. A repository passes with its own policy, or with the default one that GitHub
# takes from the owner's public `.github` repository. A mistake here either warns in every repo
# that relies on the default, or stays quiet in a repo that has no policy at all.
#
# Needs bash, jq and yq (all on ubuntu runners). Usage: bash tests/test-security-md-check.sh
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/runner"

script() {  # $1 = workflow file, $2 = step name -> its run: script
  yq -o=json '.' < ".github/workflows/$1" | jq -r "[.jobs[].steps[] | select(.name == \"$2\") | .run] | .[0]"
}
script security-scan.yml 'Check SECURITY.md exists' > "$tmp/scan.sh"
script security-audit.yml 'Check SECURITY.md' > "$tmp/audit.sh"
script security-audit.yml 'Define helpers' > "$tmp/helpers.sh"
for f in scan audit; do
  grep -q 'docs/SECURITY.md' "$tmp/$f.sh" || { echo "could not extract $f.sh"; exit 1; }
done
# The audit step sources the helpers that an earlier step writes to RUNNER_TEMP.
RUNNER_TEMP="$tmp/runner" bash -e "$tmp/helpers.sh" || { echo "could not run the audit helpers"; exit 1; }
[ -s "$tmp/runner/audit.sh" ] || { echo "the audit helpers wrote nothing"; exit 1; }

# Fake gh: the owner's `.github` repository as the case describes it.
#   REPO_CODE   status of GET repos/o/.github ("" = no response at all)
#   VISIBILITY  what that repository reports
#   HAS         space-separated paths that exist in it
#   FILE_CODE   status for a path that is not in HAS (default 404)
cat > "$tmp/bin/gh" <<'G'
#!/usr/bin/env bash
echo "$*" >> "$CALLS"
status() { [ -z "$1" ] && exit 1; echo "HTTP/2.0 $1"; [ "$1" = 200 ]; exit; }
case "$*" in
  "api repos/o/.github --jq .visibility") echo "${VISIBILITY:-}" ;;
  "api repos/o/.github -i") status "${REPO_CODE:-}" ;;
  "api repos/o/.github/contents/"*" -i")
    path=${2#repos/o/.github/contents/}
    for have in ${HAS:-}; do [ "$have" = "$path" ] && status 200; done
    status "${FILE_CODE:-404}" ;;
  *) echo "fake gh: unexpected call: $*" >&2; exit 2 ;;
esac
G
chmod +x "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH"

n=0
fails=0
t() {  # $1 = description, $2 = file to create in the repo ("" = none), $3 = expected output, $4 = "calls" or "quiet", rest = env
  local name=$1 file=$2 want=$3 calls=$4 f out rc work
  shift 4
  for f in scan audit; do
    n=$((n + 1))
    work="$tmp/work.$n"
    mkdir -p "$work"
    if [ -n "$file" ]; then mkdir -p "$work/$(dirname "$file")"; echo policy > "$work/$file"; fi
    export CALLS="$tmp/calls.$n"
    : > "$CALLS"
    out=$(cd "$work" && env GITHUB_REPOSITORY_OWNER=o GITHUB_REPOSITORY=o/r RUNNER_TEMP="$tmp/runner" "$@" bash -e "$tmp/$f.sh" 2>&1); rc=$?
    # A verdict is exactly one line: a plain one, a notice or a warning. Never an error, and
    # never a second line that contradicts the first.
    if [ "$rc" -eq 0 ] && [[ "$out" == *"$want"* ]] && [ "$(printf '%s\n' "$out" | wc -l)" -eq 1 ] \
       && { if [ "$calls" = quiet ]; then [ ! -s "$CALLS" ]; else [ -s "$CALLS" ]; fi; }; then
      echo "ok    $f: $name"
    else
      fails=$((fails + 1))
      echo "FAIL  $f: $name (exit $rc)"
      printf '%s\n' "$out" | sed 's/^/        /'
      sed 's/^/        call: /' "$CALLS"
    fi
  done
}

D=(REPO_CODE=200 VISIBILITY=public)
t 'own file in the root, no API call'        SECURITY.md         'SECURITY.md' quiet
t 'own file in .github/, no API call'        .github/SECURITY.md 'SECURITY.md' quiet
t 'own file in docs/, no API call'           docs/SECURITY.md    'SECURITY.md' quiet
t 'inherits the default (root)'              '' 'inherited from o/.github (SECURITY.md)'         calls "${D[@]}" HAS=SECURITY.md
t 'inherits the default (.github/)'          '' 'inherited from o/.github (.github/SECURITY.md)' calls "${D[@]}" HAS=.github/SECURITY.md
t 'inherits the default (docs/)'             '' 'inherited from o/.github (docs/SECURITY.md)'    calls "${D[@]}" HAS=docs/SECURITY.md
t 'no .github repository is a warning'       '' '::warning::SECURITY.md is missing'              calls REPO_CODE=404
t 'a default repo without a policy warns'    '' '::warning::SECURITY.md is missing'              calls "${D[@]}"
t 'a private default repo does not count'    '' '::warning::SECURITY.md: o/.github has one, but that repository is private' calls REPO_CODE=200 VISIBILITY=private HAS=SECURITY.md
t 'a 403 on the repo is a notice'            '' '::notice::SECURITY.md: none in this repository' calls REPO_CODE=403
t 'no response at all is a notice'           '' '::notice::SECURITY.md: none in this repository' calls
t 'a 403 on the files is a notice'           '' '::notice::SECURITY.md: none in this repository' calls "${D[@]}" FILE_CODE=403
t 'unknown visibility is a notice'           '' '::notice::SECURITY.md: none in this repository' calls REPO_CODE=200 HAS=SECURITY.md

# The two plain verdicts must not be dressed as annotations.
for f in scan audit; do
  if grep -E 'echo "SECURITY.md(:| found| inherited)' "$tmp/$f.sh" | grep -q '::'; then
    fails=$((fails + 1)); echo "FAIL  $f: a passing verdict is an annotation"
  fi
done

[ "$fails" -eq 0 ] || { echo "$fails of $n cases failed."; exit 1; }
echo "All $n cases passed."
