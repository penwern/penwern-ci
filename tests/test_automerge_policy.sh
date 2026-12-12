# shellcheck shell=bash
# shellcheck disable=SC2028 # the \n in these JSON fixtures is meant literally, for jq to decode
_ap_dir="$(mktmp)"
_ap_reg="$_ap_dir/reg.tsv"
printf '# repo\tlanguage\tmode\towner\ttest-mode\tsecurity-mode\n' > "$_ap_reg"
printf 'ap-gate\tpython\tgate\tt\tgate\tgate\n'  >> "$_ap_reg"
printf 'ap-none\tpython\tgate\tt\tnone\tgate\n'  >> "$_ap_reg"

# Commit message in Dependabot's own format: one metadata entry per update type given
_ap_msg() {  # file dep-name update-type [dep-name update-type ...]
  local f="$1"; shift
  { echo "chore(deps): bump the group"; echo; echo "---"; echo "updated-dependencies:"
    while [ $# -gt 0 ]; do
      printf -- '- dependency-name: %s\n  dependency-version: 1.2.3\n  update-type: version-update:semver-%s\n' "$1" "$2"
      shift 2
    done
    echo "..."; } > "$f"
}
_ap_green="$_ap_dir/green.tsv"
printf 'lint / lint\tcompleted\tsuccess\ntest / test\tcompleted\tsuccess\nsecurity / security\tcompleted\tsuccess\ne2e / e2e\tcompleted\tskipped\n' > "$_ap_green"
# repo msg files [checks]: checks default to all green
_ap() { PENWERN_REGISTRY="$_ap_reg" AUTOMERGE_DENY="ansible-core" bash scripts/automerge-policy.sh "$1" "$2" "$3" "${4:-$_ap_green}" 2>&1; }

_ap_lock="$_ap_dir/lock.jsonl"
echo '{"filename":"uv.lock","patch":"-version = \"0.28.1\"\n+version = \"0.29.0\""}' > "$_ap_lock"

_ap_msg "$_ap_dir/minor.txt" httpx minor fastapi patch
out="$(_ap ap-gate "$_ap_dir/minor.txt" "$_ap_lock")"; ec=$?
assert_eq "$out" "merge" "policy: grouped minor+patch in a test-gated repo merges"
assert_exit "$ec" 0 "policy: merge exits 0"

_ap_msg "$_ap_dir/major.txt" httpx minor fastapi major
out="$(_ap ap-gate "$_ap_dir/major.txt" "$_ap_lock")"
assert_contains "$out" "skip: includes a major update" "policy: any major in the group waits"

out="$(_ap ap-none "$_ap_dir/minor.txt" "$_ap_lock")"
assert_contains "$out" "skip: test-mode is none" "policy: repo whose tests do not gate waits"

out="$(_ap not-registered "$_ap_dir/minor.txt" "$_ap_lock")"
assert_contains "$out" "skip: could not read test-mode" "policy: unregistered repo waits"

echo "chore(deps): hand-written" > "$_ap_dir/nometa.txt"
out="$(_ap ap-gate "$_ap_dir/nometa.txt" "$_ap_lock")"
assert_contains "$out" "skip: no Dependabot update metadata" "policy: commit without metadata waits"

_ap_msg "$_ap_dir/deny.txt" ansible-core patch
out="$(_ap ap-gate "$_ap_dir/deny.txt" "$_ap_lock")"
assert_contains "$out" "skip: updates ansible-core" "policy: deny-listed dependency waits"

_ap_msg "$_ap_dir/deny-prefix.txt" ansible-core-extras patch
out="$(_ap ap-gate "$_ap_dir/deny-prefix.txt" "$_ap_lock")"
assert_eq "$out" "merge" "policy: deny list matches whole names only"

echo '{"filename":"go.mod","patch":"-go 1.26.4\n+go 1.27.0\n-require x v1.0.0"}' > "$_ap_dir/gomod.jsonl"
out="$(_ap ap-gate "$_ap_dir/minor.txt" "$_ap_dir/gomod.jsonl")"
assert_contains "$out" "skip: changes a language or toolchain version" "policy: go directive change waits"

echo '{"filename":"go.mod","patch":"-toolchain go1.26.4\n+toolchain go1.27.0"}' > "$_ap_dir/tc.jsonl"
out="$(_ap ap-gate "$_ap_dir/minor.txt" "$_ap_dir/tc.jsonl")"
assert_contains "$out" "skip: changes a language or toolchain version" "policy: toolchain directive change waits"

echo '{"filename":"go.mod","patch":" go 1.26.4\n-\tgolang.org/x/net v0.40.0\n+\tgolang.org/x/net v0.41.0"}' > "$_ap_dir/gomod-ok.jsonl"
out="$(_ap ap-gate "$_ap_dir/minor.txt" "$_ap_dir/gomod-ok.jsonl")"
assert_eq "$out" "merge" "policy: unchanged go directive as context line still merges"

echo '{"filename":"pyproject.toml","patch":"-requires-python = \">=3.12\"\n+requires-python = \">=3.13\""}' > "$_ap_dir/py.jsonl"
out="$(_ap ap-gate "$_ap_dir/minor.txt" "$_ap_dir/py.jsonl")"
assert_contains "$out" "skip: changes a language or toolchain version" "policy: Python floor change waits"

echo '{"filename":"docker/Dockerfile","patch":"-FROM python:3.12\n+FROM python:3.13"}' > "$_ap_dir/docker.jsonl"
out="$(_ap ap-gate "$_ap_dir/minor.txt" "$_ap_dir/docker.jsonl")"
assert_contains "$out" "skip: changes a runtime or base image file" "policy: Dockerfile change waits"

out="$(_ap ap-gate "$_ap_dir/missing.txt" "$_ap_lock")"; ec=$?
assert_exit "$ec" 2 "policy: missing input file is an error, not a verdict"

# --- checks gate ---
printf 'lint / lint\tcompleted\tsuccess\ntest / test\tin_progress\t\nsecurity / security\tcompleted\tsuccess\n' > "$_ap_dir/running.tsv"
out="$(_ap ap-gate "$_ap_dir/minor.txt" "$_ap_lock" "$_ap_dir/running.tsv")"
assert_contains "$out" "skip: checks still running (test / test)" "policy: running check holds the merge"

printf 'lint / lint\tcompleted\tsuccess\ntest / test\tcompleted\tfailure\nsecurity / security\tcompleted\tsuccess\n' > "$_ap_dir/failed.tsv"
out="$(_ap ap-gate "$_ap_dir/minor.txt" "$_ap_lock" "$_ap_dir/failed.tsv")"
assert_contains "$out" "skip: checks did not pass (test / test)" "policy: failed check holds the merge"

printf 'lint / lint\tcompleted\tsuccess\nsecurity / security\tcompleted\tsuccess\n' > "$_ap_dir/notest.tsv"
out="$(_ap ap-gate "$_ap_dir/minor.txt" "$_ap_lock" "$_ap_dir/notest.tsv")"
assert_contains "$out" "skip: no passing test check yet" "policy: absent test check holds the merge"

printf 'lint / lint\tcompleted\tsuccess\ntest / test\tcompleted\tsuccess\n' > "$_ap_dir/nosec.tsv"
out="$(_ap ap-gate "$_ap_dir/minor.txt" "$_ap_lock" "$_ap_dir/nosec.tsv")"
assert_contains "$out" "skip: no passing security check yet" "policy: absent security check holds the merge where security runs"

printf 'lint / lint\tcompleted\tsuccess\ntest / test\tcompleted\tskipped\nsecurity / security\tcompleted\tsuccess\n' > "$_ap_dir/skiptest.tsv"
out="$(_ap ap-gate "$_ap_dir/minor.txt" "$_ap_lock" "$_ap_dir/skiptest.tsv")"
assert_contains "$out" "skip: no passing test check yet" "policy: a skipped test check is not a pass"

: > "$_ap_dir/empty.tsv"
out="$(_ap ap-gate "$_ap_dir/minor.txt" "$_ap_lock" "$_ap_dir/empty.tsv")"
assert_contains "$out" "skip: no passing lint check yet" "policy: no checks at all holds the merge"

printf 'linter / x\tcompleted\tsuccess\ntest / test\tcompleted\tsuccess\nsecurity / security\tcompleted\tsuccess\n' > "$_ap_dir/prefix.tsv"
out="$(_ap ap-gate "$_ap_dir/minor.txt" "$_ap_lock" "$_ap_dir/prefix.tsv")"
assert_contains "$out" "skip: no passing lint check yet" "policy: check names match the tier exactly, not by prefix"

# --- metadata completeness ---
{ echo "---"; echo "updated-dependencies:"; echo "- dependency-name: a"; echo "  update-type: version-update:semver-patch"
  echo "- dependency-name: b"; echo "  dependency-type: direct:production"; echo "..."; } > "$_ap_dir/notype.txt"
out="$(_ap ap-gate "$_ap_dir/notype.txt" "$_ap_lock")"
assert_contains "$out" "skip: an update has no update-type" "policy: entry without update-type waits"

# --- fail closed on what cannot be read ---
echo '{"filename":"go.mod","patch":null}' > "$_ap_dir/nopatch.jsonl"
out="$(_ap ap-gate "$_ap_dir/minor.txt" "$_ap_dir/nopatch.jsonl")"
assert_contains "$out" "skip: a manifest diff is too large" "policy: manifest without a patch waits"

echo '{"filename":"uv.lock"}' > "$_ap_dir/lock-nopatch.jsonl"
out="$(_ap ap-gate "$_ap_dir/minor.txt" "$_ap_dir/lock-nopatch.jsonl")"
assert_eq "$out" "merge" "policy: a lockfile without a patch still merges"

echo 'not json' > "$_ap_dir/bad.jsonl"
out="$(_ap ap-gate "$_ap_dir/minor.txt" "$_ap_dir/bad.jsonl")"; ec=$?
assert_exit "$ec" 2 "policy: unreadable files list is an error, not a merge"

: > "$_ap_dir/nofiles.jsonl"
out="$(_ap ap-gate "$_ap_dir/minor.txt" "$_ap_dir/nofiles.jsonl")"; ec=$?
assert_exit "$ec" 2 "policy: empty files list is an error, not a merge"
