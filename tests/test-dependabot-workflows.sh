#!/usr/bin/env bash
# Runs the real scripts out of dependabot-automerge.yml and dependabot-keep-current.yml, start to
# finish, under the runner's `bash -e`, against a fake `gh`.
#
# Why end to end: the guard inside both scripts was once tested only on its own, without errexit.
# It gave the right answers, but its final `[ -n "$why" ] && ...` returned 1 when a workflow
# PASSED, so `why=$(check ...)` ended the real script with no message, in every repo, on every run.
#
# Needs bash, jq and yq (all on ubuntu runners). Usage: bash tests/test-dependabot-workflows.sh
# ONLY=text runs just the cases whose name contains it.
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
  "issue list"*)  # ISSUES_LATER: a freeze that opens once the runs are dispatched
    if [ -n "${ISSUES_LATER:-}" ] && grep -q '^workflow run' "$CALLS"; then answer "$ISSUES_LATER"; else answer "${ISSUES:-[]}"; fi ;;
  "pr list"*)  # PRS on the first read of the queue, PRS2 on the second, then nothing
    echo x >> "$CALLS.lists"
    case "$(wc -l < "$CALLS.lists" | tr -d ' ')" in 1) answer "${PRS:-[]}" ;; 2) answer "${PRS2:-[]}" ;; *) answer '[]' ;; esac ;;
  "pr view"*)
    # MOVED: what the head becomes once the results have been read.
    if [ -n "${MOVED:-}" ] && [ -e "$CALLS.jobs" ]; then answer "{\"headRefOid\": \"$MOVED\"}"
    else answer "{\"headRefOid\": \"${LIVE_HEAD:-aaa}\"}"; fi ;;
  "pr merge"* | "workflow run"* | *"/update-branch"* | "api -X POST"*"/statuses/"*) echo "$*" >> "$CALLS" ;;
  *"/actions/runs?"*)  # RUNS already there, plus one completed run per dispatch
    [[ "$*" == *"event=workflow_dispatch"* ]] || { echo "fake gh: only dispatched runs may be read" >&2; exit 2; }
    d=$(sed -n 's/^workflow run \([^ ]*\) .*/\1/p' "$CALLS" | jq -Rsc --arg s "${RUN_STATUS:-completed}" \
          'split("\n") | map(select(. != "")) | to_entries | map({id: (100 + .key), path: ".github/workflows/\(.value)", status: $s})')
    answer "$(jq -c --argjson d "$d" '{workflow_runs: (. + $d)}' <<<"${RUNS:-[]}")" ;;
  *"/actions/runs/"*"/jobs"*) : > "$CALLS.jobs"; answer "{\"jobs\": ${JOBS:-[]}}" ;;
  *"/status?"*) answer "{\"statuses\": ${STATUSES:-[]}}" ;;
  *"/commits/"*) answer "{\"author\": {\"login\": \"${AUTHOR:-dependabot[bot]}\"}, \"parents\": [{}, {}]}" ;;
  *"/contents/"*)
    f=${2##*/}; f=$FILES/${f%%\?*}
    [ -f "$f" ] || exit 1
    answer "{\"content\": \"$(base64 < "$f" | tr -d '\r\n')\"}" ;;
  *"/files"*) answer "[{\"filename\": \".github/workflows/$CHANGED\", \"patch\": \"+      - uses: actions/checkout@v7\"}]" ;;
  *"/rules/branches/"*) answer '[{"type": "required_status_checks"}]' ;;
  *"/branches/"*) answer "{\"protection\": {\"required_status_checks\": {\"checks\": ${REQUIRED:-[]}}}}" ;;
  "api repos/"*) answer '{"default_branch": "main", "allow_squash_merge": true}' ;;
  *) echo "fake gh: unexpected call: $*" >&2; exit 2 ;;
esac
G
chmod +x "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH" FILES="$tmp/files"

n=0
t() {  # starts a case in the background; report() prints them in order
  [[ "$1" == *"${ONLY:-}"* ]] || return 0
  n=$((n + 1))
  run_case "$tmp/case.$(printf %02d "$n")" "$@" &
}
run_case() {  # $1 = result file, $2 = description, $3 = script, $4 = exit code, $5 = expected output, $6 = expected call ("" = none), rest = env
  local res=$1 name=$2 file=$3 code=$4 want=$5 call=$6 not='' out rc a
  shift 6
  for a in "$@"; do case "$a" in NOT=*) not=${a#NOT=} ;; esac; done
  export CALLS="$res.calls"
  : > "$CALLS"
  out=$(env "$@" bash -e "$tmp/$file" 2>&1); rc=$?
  if [ "$rc" -eq "$code" ] && [[ "$out" == *"$want"* ]] \
     && { if [ -n "$call" ]; then grep -qF -- "$call" "$CALLS"; else [ ! -s "$CALLS" ]; fi; }; then
    echo "ok    $name" > "$res.txt"
    # NOT = a call that must not have been made
    if [ -n "$not" ] && grep -qF -- "$not" "$CALLS"; then echo "FAIL  $name (made the call: $not)" > "$res.txt"; fi
  else
    { echo "FAIL  $name (exit $rc, wanted $code)"; echo "$out" | sed 's/^/        /'; sed 's/^/        call: /' "$CALLS"; } > "$res.txt"
  fi
}

K=(REPO=o/r SETTLE_SECONDS=0 POLL_SECONDS=0 MAX_MINUTES=1 DISPATCH=safe.yml
   'REQUIRED=[{"context": "scan / S", "app_id": 15368}, {"context": "CodeQL", "app_id": 57789}]')
ok_job='{"name": "scan / S", "conclusion": "success", "html_url": "u1"}'
armed='"number": 7, "autoMergeRequest": {}, "createdAt": "2026-01-01", "headRefName": "dep/x", "headRefOid": "aaa", "statusCheckRollup": []'
behind="[{$armed, \"mergeStateStatus\": \"BEHIND\"}]"
blocked="[{$armed, \"mergeStateStatus\": \"BLOCKED\"}]"
done_run='[{"id": 5, "path": ".github/workflows/safe.yml", "status": "completed"}, {"id": 6, "path": ".github/workflows/unrelated.yml", "status": "in_progress"}]'
posted_ok='statuses/bbb -f state=success -f context=scan / S -f target_url=u1'
posted_bad='statuses/bbb -f state=failure -f context=scan / S -f target_url=u1'
t 'keep-current: safe caller, empty queue'       keep.sh 0 'No auto-merge PR is behind' '' "${K[@]}"
t 'keep-current: safe workflow with no callees'  keep.sh 0 'No auto-merge PR is behind' '' "${K[@]}" DISPATCH=plain.yml
t 'keep-current: updates and dispatches'         keep.sh 0 '#7 updated' 'workflow run safe.yml' "${K[@]}" LIVE_HEAD=bbb PRS="$behind" JOBS="[$ok_job]"
t 'keep-current: reports a pass on the new head' keep.sh 0 'reported on bbb' "$posted_ok" "${K[@]}" LIVE_HEAD=bbb PRS="$behind" JOBS="[$ok_job]" NOT=context=CodeQL
t 'keep-current: reports a failure as one'       keep.sh 0 'scan / S = failure' "$posted_bad" "${K[@]}" LIVE_HEAD=bbb PRS="$behind" JOBS="[${ok_job/success/failure}]" NOT=state=success
t 'keep-current: a skipped job is not a pass'    keep.sh 0 'scan / S = skipped' "$posted_bad" "${K[@]}" LIVE_HEAD=bbb PRS="$behind" JOBS="[${ok_job/success/skipped}]" NOT=state=success
t 'keep-current: one bad job of two is a fail'   keep.sh 0 'scan / S = cancelled' "$posted_bad" "${K[@]}" LIVE_HEAD=bbb PRS="$behind" JOBS="[$ok_job, ${ok_job/success/cancelled}]" NOT=state=success
t 'keep-current: does not report other jobs'     keep.sh 0 'reports the required check(s) scan / S' 'workflow run' "${K[@]}" LIVE_HEAD=bbb PRS="$behind" JOBS="[${ok_job/scan/other}]" NOT=/statuses/
t 'keep-current: does not report on a moved head' keep.sh 0 'its head moved' 'workflow run' "${K[@]}" LIVE_HEAD=bbb MOVED=ccc PRS="$behind" JOBS="[$ok_job]" NOT=/statuses/
t 'keep-current: gives up waiting, reports none' keep.sh 0 'still running' 'workflow run' "${K[@]}" MAX_MINUTES=0 LIVE_HEAD=bbb PRS="$behind" RUN_STATUS=in_progress NOT=/statuses/
t 'keep-current: finishes an earlier update'     keep.sh 0 'reported on aaa' 'statuses/aaa -f state=success' "${K[@]}" AUTHOR='github-actions[bot]' PRS="$blocked" RUNS="$done_run" JOBS="[$ok_job]" NOT='workflow run'
t 'keep-current: re-dispatches a lost run'       keep.sh 0 'reported on aaa' 'workflow run safe.yml' "${K[@]}" AUTHOR='github-actions[bot]' PRS="$blocked" JOBS="[$ok_job]"
t 'keep-current: leaves a Dependabot head alone' keep.sh 0 'Waiting: #7' '' "${K[@]}" PRS="$blocked" RUNS="$done_run" JOBS="[$ok_job]"
t 'keep-current: does not repeat a status'       keep.sh 0 'reported on aaa' '' "${K[@]}" AUTHOR='github-actions[bot]' PRS="$blocked" RUNS="$done_run" JOBS="[$ok_job]" STATUSES='[{"context": "scan / S", "state": "success"}]'
t 'keep-current: takes the next PR in one run'   keep.sh 0 '#8 updated' 'pulls/8/update-branch' "${K[@]}" LIVE_HEAD=bbb PRS="$behind" PRS2="[{${armed/7/8}, \"mergeStateStatus\": \"BEHIND\"}]" JOBS="[$ok_job]"
t 'keep-current: updates a PR once per run'      keep.sh 0 'No auto-merge PR is behind' 'pulls/7/update-branch' "${K[@]}" LIVE_HEAD=bbb PRS="$behind" PRS2="$behind" JOBS="[$ok_job]"
t 'keep-current: refuses a secret'               keep.sh 1 'secrets context' '' "${K[@]}" DISPATCH=secret.yml
t 'keep-current: refuses a callee environment'   keep.sh 1 'uses an environment' '' "${K[@]}" DISPATCH=env-caller.yml
t 'keep-current: refuses an unreadable workflow' keep.sh 1 'cannot read or parse' '' "${K[@]}" DISPATCH=missing.yml
t 'keep-current: a freeze disarms'               keep.sh 0 'switched off' '--disable-auto' "${K[@]}" ISSUES='[{"number": 9}]' PRS="[{$armed, \"mergeStateStatus\": \"BLOCKED\"}]"
t 'keep-current: a freeze stops the wait'         keep.sh 0 'switched off' 'pr merge 7' "${K[@]}" LIVE_HEAD=bbb PRS="$behind" PRS2="$behind" JOBS="[$ok_job]" ISSUES_LATER='[{"number": 9}]' NOT=/statuses/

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
