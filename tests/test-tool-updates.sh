#!/usr/bin/env bash
# Runs the real scripts/check-tool-updates.sh against a fake GitHub and a fake PyPI.
#
# Why: this script decides which release of a scanner is proposed for the images that every caller
# runs. If it takes one too early, a malicious release gets in before anybody has noticed it. If it
# never takes one, the pins go stale behind a green check. Neither mistake shows by itself.
#
# Needs bash and python3. Usage: bash tests/test-tool-updates.sh
# ONLY=text runs just the cases whose line contains it, for example ONLY=zizmor.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/repo/toolbox/skill-audit"
cp -r scripts "$tmp/repo/scripts"
export SHA=0123456789012345678901234567890123456789
echo "ARG SKILLSPECTOR_REF=$SHA" > "$tmp/repo/toolbox/skill-audit/Dockerfile"

# What upstream has, in the shape the real APIs return it. RELEASES lists "version:age in days",
# with an optional third field:
#   pre       marked as a pre-release (GitHub)
#   yanked    all its files are withdrawn (PyPI)
#   new-file  one of its files was added or replaced an hour ago
export UPSTREAM="$tmp/upstream.py"
cat > "$UPSTREAM" <<'P'
import datetime, json, os, sys

def ago(days):
    then = datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(days=days)
    return then.strftime("%Y-%m-%dT%H:%M:%SZ")

github, pypi = [], []
for entry in os.environ["RELEASES"].split():
    version, age, what = (entry + ":").split(":")[:3]
    first = ago(int(age))
    last = ago(1 / 24) if what == "new-file" else first
    github.append({"tag_name": "v" + version, "prerelease": what == "pre",
                   "published_at": first, "assets": [{"updated_at": first}, {"updated_at": last}]})
    for name, date in (("tool-%s-py3-none-any.whl", first), ("tool-%s.tar.gz", last)):
        pypi.append({"filename": name % version, "upload-time": date,
                     "yanked": "withdrawn" if what == "yanked" else False})
if not github:
    sys.exit(1)
# A kind of file the script does not read. Its name must not be taken for a version either.
pypi.append({"filename": "tool-20.10.30.zip", "upload-time": ago(90), "yanked": False})
print(json.dumps(github if sys.argv[1] == "github" else {"files": pypi}))
P

# Only the tool under test gets an answer. The others read as "could not resolve".
cat > "$tmp/bin/gh" <<'G'
#!/usr/bin/env bash
case "$TOOL $*" in
  "trufflehog api repos/trufflesecurity/trufflehog/releases?per_page=50") exec python3 "$UPSTREAM" github ;;
  "skillspector api repos/NVIDIA/SkillSpector/releases?per_page=50") exec python3 "$UPSTREAM" github ;;
  "skillspector api repos/NVIDIA/SkillSpector/commits/v"*) echo "$SHA" ;;
  *) exit 1 ;;
esac
G
cat > "$tmp/bin/curl" <<'C'
#!/usr/bin/env bash
case "$TOOL $*" in
  "zizmor -fsSL -H Accept: application/vnd.pypi.simple.v1+json https://pypi.org/simple/zizmor/") exec python3 "$UPSTREAM" pypi ;;
  *) exit 22 ;;
esac
C
chmod +x "$tmp/bin/gh" "$tmp/bin/curl"

n=0
fails=0
t() {  # $1 = description, $2 = tool, $3 = its pin, $4 = releases, $5 = exit code, $6 = version in the bump queue ("" = none), rest = env
  local name=$1 tool=$2 pin=$3 releases=$4 want_rc=$5 want=$6 rc
  shift 6
  ran=0
  [[ "$tool: $name" == *"${ONLY:-}"* ]] || return 0
  ran=1
  n=$((n + 1))
  printf '%s  %s  test\n' "$tool" "$pin" > "$tmp/repo/toolbox/tools.lock"
  : > "$tmp/summary.md"
  rm -f "$tmp/drift.tsv"
  out=$(env PATH="$tmp/bin:$PATH" TOOL="$tool" RELEASES="$releases" GITHUB_STEP_SUMMARY="$tmp/summary.md" "$@" \
    bash "$tmp/repo/scripts/check-tool-updates.sh" --fail-on-drift --emit-drift "$tmp/drift.tsv" 2>&1); rc=$?
  [ -z "$want" ] || want=$(printf '%s\t%s\t%s' "$tool" "$pin" "$want")
  if [ "$rc" -eq "$want_rc" ] && [ "$(cat "$tmp/drift.tsv" 2>/dev/null)" = "$want" ]; then
    echo "ok    $tool: $name"
  else
    fails=$((fails + 1))
    echo "FAIL  $tool: $name (exit $rc, queue: '$(cat "$tmp/drift.tsv" 2>/dev/null)')"
    printf '%s\n' "$out" | grep -vE 'could not resolve|^Checking' | sed 's/^/        /'
  fi
}
says() {  # $1 = text that the last case must have in its log and in its run summary
  [ "$ran" -eq 1 ] || return 0
  n=$((n + 1))
  if [[ "$out" == *"$1"* ]] && grep -qF -- "$1" "$tmp/summary.md"; then
    echo "ok      and says so: $1"
  else
    fails=$((fails + 1))
    echo "FAIL    does not say in both places: $1"
  fi
}

for tool in trufflehog zizmor; do  # one from GitHub, one from PyPI
  t 'a release that is 8 days old is proposed'         $tool 1.0.0 '1.0.0:90 1.1.0:8' 3 1.1.0
  t 'a release that is 6 days old waits'               $tool 1.0.0 '1.0.0:90 1.1.0:6' 0 ''
  says "1.1.0 ($(python3 -c 'import datetime as d; print((d.datetime.now(d.timezone.utc) - d.timedelta(days=6)).date())' | tr -d '\r')) is waiting"
  t 'the one before it is proposed meanwhile'          $tool 1.0.0 '1.0.0:90 1.1.0:8 1.2.0:1' 3 1.1.0
  t 'a file added or replaced later restarts the wait' $tool 1.0.0 '1.0.0:90 1.1.0:30:new-file' 0 ''
  t 'a young release that is pinned already is fine'   $tool 1.1.0 '1.0.0:90 1.1.0:2' 0 ''
  t 'a pinned release that upstream withdrew is not'   $tool 1.1.0 '1.0.0:90' 3 1.0.0
  t 'a release candidate is never proposed'            $tool 1.0.0 '1.0.0:90 1.1.0rc1:30' 0 ''
  t 'the highest version wins, not the latest date'    $tool 1.0.0 '1.0.0:90 1.10.0:20 1.9.1:8' 3 1.10.0
  t 'with a wait of 0, a release from today counts'    $tool 1.0.0 '1.0.0:90 1.1.0:0' 3 1.1.0 MIN_RELEASE_AGE_DAYS=0
  t 'an empty wait (a scheduled run) is the normal one' $tool 1.0.0 '1.0.0:90 1.1.0:6' 0 '' MIN_RELEASE_AGE_DAYS=
  t 'no answer from upstream is not "current"'         $tool 1.0.0 '' 0 ''
  says 'could not resolve'
done
t 'a pre-release by its flag is never proposed'        trufflehog 1.0.0 '1.0.0:90 1.1.0:30:pre' 0 ''
t 'a yanked release is never proposed'                 zizmor     1.0.0 '1.0.0:90 1.1.0:30:yanked' 0 ''
t 'a wait that is not a number stops the run'          zizmor     1.0.0 '1.0.0:90 1.1.0:8' 2 '' MIN_RELEASE_AGE_DAYS=soon
# SkillSpector is bumped by hand, so it goes red but never enters the queue.
t 'waits like the others'                              skillspector 1.0.0 '1.0.0:90 1.1.0:6' 0 ''
t 'goes red after the wait'                            skillspector 1.0.0 '1.0.0:90 1.1.0:8' 3 ''

[ "$fails" -eq 0 ] || { echo "$fails of $n checks failed."; exit 1; }
echo "All $n checks passed."
