#!/usr/bin/env bash
# Runs the real scripts out of dependabot-automerge.yml and dependabot-keep-current.yml, start to
# finish, under the runner's `bash -e`, against a fake `gh`.
#
# Why end to end: the guard inside both scripts was once tested only on its own, without errexit.
# It gave the right answers, but its final `[ -n "$why" ] && ...` returned 1 when a workflow
# PASSED, so `why=$(check ...)` ended the real script with no message, in every repo, on every run.
#
# Needs bash, jq and yq (all on ubuntu runners). Usage: bash tests/test-dependabot-workflows.sh
set -uo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/files"

script() {  # $1 = workflow file, $2 = step name -> its run: script
  yq -o=json '.' < ".github/workflows/$1" | jq -r "[.jobs[].steps[] | select(.name == \"$2\") | .run] | .[0]"
}
script dependabot-keep-current.yml 'Update the oldest auto-merge PR that is behind' > "$tmp/keep.sh"
step=$(yq -o=json '.' < .github/workflows/dependabot-automerge.yml \
  | jq -r '[.jobs[].steps[] | select((.run // "") | contains("check()")) | .name] | .[0]')
script dependabot-automerge.yml "$step" > "$tmp/auto.sh"
for f in keep auto; do
  grep -q 'check()' "$tmp/$f.sh" || { echo "could not extract $f.sh"; exit 1; }
done

# Fixtures: what the fake GitHub serves.
cat > "$tmp/files/safe.yml" <<'Y'
on: {workflow_dispatch: }
permissions: {contents: read}
jobs:
  scan: {uses: other/repo/.github/workflows/callee.yml@main}
Y
cat > "$tmp/files/callee.yml" <<'Y'
on: {workflow_call: }
jobs:
  scan: {runs-on: ubuntu-latest, steps: [{run: 'true'}]}
Y
cat > "$tmp/files/plain.yml" <<'Y'
on: {workflow_dispatch: }
permissions: {contents: read}
jobs:
  test: {runs-on: ubuntu-latest, steps: [{run: 'true'}]}
Y
cat > "$tmp/files/secret.yml" <<'Y'
on: {workflow_dispatch: }
permissions: {contents: read}
jobs:
  sign: {runs-on: ubuntu-latest, steps: [{run: 'true', env: {KEY: '${{ secrets.SIGNING_KEY }}'}}]}
Y
cat > "$tmp/files/env-caller.yml" <<'Y'
on: {workflow_dispatch: }
permissions: {contents: read}
jobs:
  deploy: {uses: other/repo/.github/workflows/env-callee.yml@main}
Y
cat > "$tmp/files/env-callee.yml" <<'Y'
on: {workflow_call: }
jobs:
  deploy: {runs-on: ubuntu-latest, environment: production, steps: [{run: 'true'}]}
Y
echo 'automerge: scanned' > "$tmp/files/repo-metadata.yml"

cat > "$tmp/bin/gh" <<'G'
#!/usr/bin/env bash
# Fake gh: canned answers, and a log of every call that would change something.
filter=.; args=("$@")
for ((i = 0; i < $#; i++)); do [ "${args[i]}" = --jq ] && filter=${args[i+1]}; done
answer() { printf '%s' "$1" | jq -r "$filter"; }
case "$*" in
  "issue list"*) answer "${ISSUES:-[]}" ;;
  "pr list"*) answer "${PRS:-[]}" ;;
  "pr view"*) answer "{\"headRefOid\": \"${LIVE_HEAD:-aaa}\"}" ;;
  "pr merge"* | "workflow run"* | *"/update-branch"*) echo "$*" >> "$CALLS" ;;
  *"/contents/"*)
    f=${2##*/}; f=$FILES/${f%%\?*}
    [ -f "$f" ] || exit 1
    answer "{\"content\": \"$(base64 < "$f" | tr -d '\r\n')\"}" ;;
  *"/files"*) answer "[{\"filename\": \".github/workflows/$CHANGED\", \"patch\": \"+      - uses: actions/checkout@v7\"}]" ;;
  *"/rules/branches/"*) answer '[{"type": "required_status_checks"}]' ;;
  *"/branches/"*) answer '{}' ;;
  "api repos/"*) answer '{"default_branch": "main", "allow_squash_merge": true}' ;;
  *) echo "fake gh: unexpected call: $*" >&2; exit 2 ;;
esac
G
chmod +x "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH" FILES="$tmp/files"

n=0
t() {  # starts a case in the background; report() prints them in order
  n=$((n + 1))
  run_case "$tmp/case.$(printf %02d "$n")" "$@" &
}
run_case() {  # $1 = result file, $2 = description, $3 = script, $4 = exit code, $5 = expected output, $6 = expected call ("" = none), rest = env
  local res=$1 name=$2 file=$3 code=$4 want=$5 call=$6 out rc
  shift 6
  export CALLS="$res.calls"
  : > "$CALLS"
  out=$(env "$@" bash -e "$tmp/$file" 2>&1); rc=$?
  if [ "$rc" -eq "$code" ] && [[ "$out" == *"$want"* ]] \
     && { if [ -n "$call" ]; then grep -qF -- "$call" "$CALLS"; else [ ! -s "$CALLS" ]; fi; }; then
    echo "ok    $name" > "$res.txt"
  else
    { echo "FAIL  $name (exit $rc, wanted $code)"; echo "$out" | sed 's/^/        /'; sed 's/^/        call: /' "$CALLS"; } > "$res.txt"
  fi
}

K=(REPO=o/r SETTLE_SECONDS=0 DISPATCH=safe.yml)
armed='"number": 7, "autoMergeRequest": {}, "createdAt": "2026-01-01", "headRefName": "dep/x", "headRefOid": "aaa", "statusCheckRollup": []'
t 'keep-current: safe caller, empty queue'       keep.sh 0 'No auto-merge PR is behind' '' "${K[@]}"
t 'keep-current: safe workflow with no callees'  keep.sh 0 'No auto-merge PR is behind' '' "${K[@]}" DISPATCH=plain.yml
t 'keep-current: updates and dispatches'         keep.sh 0 '#7 updated' 'workflow run safe.yml' "${K[@]}" LIVE_HEAD=bbb PRS="[{$armed, \"mergeStateStatus\": \"BEHIND\"}]"
t 'keep-current: refuses a secret'               keep.sh 1 'secrets context' '' "${K[@]}" DISPATCH=secret.yml
t 'keep-current: refuses a callee environment'   keep.sh 1 'uses an environment' '' "${K[@]}" DISPATCH=env-caller.yml
t 'keep-current: refuses an unreadable workflow' keep.sh 1 'cannot read or parse' '' "${K[@]}" DISPATCH=missing.yml
t 'keep-current: a freeze disarms'               keep.sh 0 'switched off' '--disable-auto' "${K[@]}" ISSUES='[{"number": 9}]' PRS="[{$armed, \"mergeStateStatus\": \"BLOCKED\"}]"

A=(REPO=o/r PR_NUMBER=7 PR_URL=u HEAD_SHA=aaa BASE_SHA=base BASE_REF=main ECOSYSTEM=github_actions GROUP=g
   UPDATE_TYPE=version-update:semver-minor CHANGED=safe.yml
   'DEPS_JSON=[{"dependencyName": "actions/checkout", "updateType": "version-update:semver-minor", "prevVersion": "7.0.0"}]')
t 'automerge: approves a safe caller'            auto.sh 0 'Auto-merge enabled' 'pr merge --auto --squash' "${A[@]}"
t 'automerge: approves a workflow w/o callees'   auto.sh 0 'Auto-merge enabled' 'pr merge --auto --squash' "${A[@]}" CHANGED=plain.yml
t 'automerge: holds a secret'                    auto.sh 0 'can reach a secret' '' "${A[@]}" CHANGED=secret.yml
t 'automerge: holds a callee environment'        auto.sh 0 'uses an environment' '' "${A[@]}" CHANGED=env-caller.yml
t 'automerge: holds when frozen'                 auto.sh 0 'frozen by #9' '' "${A[@]}" ISSUES='[{"number": 9}]'
t 'automerge: holds when the head moved'         auto.sh 0 'the head moved' '' "${A[@]}" LIVE_HEAD=bbb

wait
cat "$tmp"/case.*.txt
[ "$(cat "$tmp"/case.*.txt | grep -c '^ok ')" -eq "$n" ] || { echo "Some cases failed."; exit 1; }
echo "All $n cases passed."
