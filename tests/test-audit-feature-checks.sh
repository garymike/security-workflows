#!/usr/bin/env bash
# Runs the real wiki and private-vulnerability-reporting steps out of security-audit.yml, under
# the runner's `bash -e`, against a fake `gh`.
#
# Why: every caller runs the audit weekly. A check that warns where nothing is wrong is read
# nowhere, and one that stays quiet hides the setting it exists to watch. Each case here is one
# line of verdict: plain when the setting is right, a warning when it is wrong, a notice when
# the token could not see it.
#
# Needs bash, jq and yq (all on ubuntu runners). Usage: bash tests/test-audit-feature-checks.sh
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/runner"

script() {  # $1 = step name -> its run: script
  yq -o=json '.' < .github/workflows/security-audit.yml | jq -r "[.jobs[].steps[] | select(.name == \"$1\") | .run] | .[0]"
}
script 'Check the wiki is off or declared' > "$tmp/wiki.sh"
script 'Check private vulnerability reporting' > "$tmp/pvr.sh"
script 'Define helpers' > "$tmp/helpers.sh"
grep -q 'has_wiki' "$tmp/wiki.sh" || { echo "could not extract wiki.sh"; exit 1; }
grep -q 'private-vulnerability-reporting' "$tmp/pvr.sh" || { echo "could not extract pvr.sh"; exit 1; }
RUNNER_TEMP="$tmp/runner" bash -e "$tmp/helpers.sh" || { echo "could not run the audit helpers"; exit 1; }

# Fake gh: one repository, as the case describes it.
#   HAS_WIKI    what the repository reports for has_wiki ("" = the call fails)
#   VISIBILITY  what it reports for visibility ("" = the call fails)
#   PVR_CODE    status of the private-vulnerability-reporting GET ("" = no response at all)
#   PVR         its `enabled` value
cat > "$tmp/bin/gh" <<'G'
#!/usr/bin/env bash
value() { [ -z "$1" ] && exit 1; echo "$1"; }
case "$*" in
  "api repos/o/r --jq .has_wiki")   value "${HAS_WIKI:-}" ;;
  "api repos/o/r --jq .visibility") value "${VISIBILITY:-}" ;;
  "api repos/o/r/private-vulnerability-reporting -i")
    [ -z "${PVR_CODE:-}" ] && exit 1
    echo "HTTP/2.0 $PVR_CODE"; [ "$PVR_CODE" = 200 ] ;;
  "api repos/o/r/private-vulnerability-reporting --jq .enabled") value "${PVR:-}" ;;
  *) echo "fake gh: unexpected call: $*" >&2; exit 2 ;;
esac
G
chmod +x "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH"

n=0
fails=0
t() {  # $1 = description, $2 = script, $3 = repo-metadata.yml content ("" = no file), $4 = expected output, rest = env
  local name=$1 file=$2 meta=$3 want=$4 out rc work
  shift 4
  n=$((n + 1))
  work="$tmp/work.$n"
  mkdir -p "$work/.github"
  [ -n "$meta" ] && printf '%s\n' "$meta" > "$work/.github/repo-metadata.yml"
  out=$(cd "$work" && env GITHUB_REPOSITORY=o/r RUNNER_TEMP="$tmp/runner" HAS_ADMIN_TOKEN=false "$@" bash -e "$tmp/$file" 2>&1); rc=$?
  # Exactly one line, starting with the expected text, and never an error annotation: these
  # checks report on a setting, they do not fail a caller's run.
  if [ "$rc" -eq 0 ] && [[ "$out" == "$want"* ]] && [ "$(printf '%s\n' "$out" | wc -l)" -eq 1 ] && [[ "$out" != *"::error::"* ]]; then
    echo "ok    $name"
  else
    fails=$((fails + 1))
    echo "FAIL  $name (exit $rc)"
    printf '%s\n' "$out" | sed 's/^/        /'
  fi
}

M='visibility: public'
t 'wiki: off and not declared passes'        wiki.sh "$M"                      'Wiki: disabled'                      HAS_WIKI=false
t 'wiki: off with no metadata file passes'   wiki.sh ''                        'Wiki: disabled'                      HAS_WIKI=false
t 'wiki: on and declared passes'             wiki.sh "$M"$'\n''wiki: enabled'  'Wiki: enabled, and'                  HAS_WIKI=true
t 'wiki: a quoted declaration counts'        wiki.sh "$M"$'\n''wiki: "enabled"' 'Wiki: enabled, and'                 HAS_WIKI=true
t 'wiki: on and not declared warns'          wiki.sh "$M"                      '::warning::The wiki is enabled but'  HAS_WIKI=true
t 'wiki: on with no metadata file warns'     wiki.sh ''                        '::warning::The wiki is enabled but'  HAS_WIKI=true
t 'wiki: on and declared disabled warns'     wiki.sh "$M"$'\n''wiki: disabled' '::warning::The wiki is enabled but'  HAS_WIKI=true
t 'wiki: an indented key is not a declaration' wiki.sh "$M"$'\n''  wiki: enabled' '::warning::The wiki is enabled but' HAS_WIKI=true
t 'wiki: declared but off warns'             wiki.sh "$M"$'\n''wiki: enabled'  "::warning::.github/repo-metadata.yml declares 'wiki: enabled' but the wiki is off" HAS_WIKI=false
t 'wiki: no answer is a notice'              wiki.sh "$M"                      '::notice::Wiki: no usable answer'

P=(VISIBILITY=public)
t 'pvr: on passes'                           pvr.sh '' 'Private vulnerability reporting: enabled'                  "${P[@]}" PVR_CODE=200 PVR=true
t 'pvr: off on a public repo warns'          pvr.sh '' '::warning::Private vulnerability reporting is off'        "${P[@]}" PVR_CODE=200 PVR=false
t 'pvr: a private repo is not scored'        pvr.sh '' 'Private vulnerability reporting: not applicable (private repository)'   VISIBILITY=private PVR_CODE=404
t 'pvr: an internal repo is not scored'      pvr.sh '' 'Private vulnerability reporting: not applicable (internal repository)'  VISIBILITY=internal
t 'pvr: a 403 is a notice'                   pvr.sh '' '::notice::Private vulnerability reporting: not visible to this token (HTTP 403)' "${P[@]}" PVR_CODE=403
t 'pvr: a 404 on a public repo is a notice'  pvr.sh '' '::notice::Private vulnerability reporting: not visible to this token (HTTP 404)' "${P[@]}" PVR_CODE=404
t 'pvr: no response is a notice'             pvr.sh '' '::notice::Private vulnerability reporting: no usable answer' "${P[@]}"
t 'pvr: an unreadable body is a notice'      pvr.sh '' '::notice::Private vulnerability reporting: no usable answer' "${P[@]}" PVR_CODE=200
t 'pvr: unknown visibility is a notice'      pvr.sh '' '::notice::Private vulnerability reporting: no usable answer'

[ "$fails" -eq 0 ] || { echo "$fails of $n cases failed."; exit 1; }
echo "All $n cases passed."
