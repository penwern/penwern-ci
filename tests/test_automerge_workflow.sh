# shellcheck shell=bash
# reusable-dependabot-automerge.yml: its merge step, run as CI runs it, against a fake GitHub.
# The policy script trusts the step to have checked who wrote the PR and which commit is meant.
_aw="$(mktmp)"; mkdir "$_aw/api"; ln -s "$PWD" "$_aw/penwern-ci"
step_script reusable-dependabot-automerge.yml "Merge if every check passed" > "$_aw/step.sh"
printf 'demo\tpython\tgate\tt\tgate\tgate\n' > "$_aw/reg.tsv"
# Answers only the exact paths below, from $GH_API/<name>.json, through the caller's own --jq. PUTs are logged.
# shellcheck disable=SC2016
stub "$_aw/bin" gh '
[ "$1" = api ] || exit 64; shift
if [ "$1" = -X ]; then echo "$*" >> "$GH_API/../merged"; exit 0; fi
[ "$1" = --paginate ] && shift
case "$1" in
  "repos/acme/demo/pulls?state=open&head=acme:dependabot/uv/x") f=pr ;;
  repos/acme/demo/pulls/7/commits) f=commits ;;
  repos/acme/demo/commits/abc/check-runs) f=checks ;;
  repos/acme/demo/commits/abc) f=commit ;;
  repos/acme/demo/pulls/7/files) f=files ;;
  *) echo "unexpected gh api $*" >&2; exit 64 ;;
esac
[ "$2" = --jq ] || exit 64
exec jq -rc "$3" "$GH_API/$f.json"'

_aw_check() { printf '{"name":"%s","status":"completed","conclusion":"%s","app":{"slug":"%s"}}' "$1" "$2" "${3:-github-actions}"; }
_aw_reset() {
  rm -f "$_aw/merged"
  echo '[{"number":7,"user":{"login":"dependabot[bot]"},"head":{"sha":"abc"}}]' > "$_aw/api/pr.json"
  echo '[{"sha":"abc","author":{"login":"dependabot[bot]"}}]' > "$_aw/api/commits.json"
  echo "{\"check_runs\":[$(_aw_check 'lint / lint' success),$(_aw_check 'test / test' success),$(_aw_check 'security / security' success)]}" > "$_aw/api/checks.json"
  _aw_commit minor
  echo '[{"filename":"uv.lock","patch":"+version"}]' > "$_aw/api/files.json"
}
_aw_commit() { jq -n --arg t "$1" '{commit: {message: ("bump x\n\n---\nupdated-dependencies:\n- dependency-name: x\n  update-type: version-update:semver-" + $t + "\n...\n")}}' > "$_aw/api/commit.json"; }
# Runs the step; prints what it merged ("" for nothing). Exit code in $_aw/ec, output in $_aw/out.
_aw_run() {
  ( cd "$_aw" && PATH="$_aw/bin:$PATH" GH_API="$_aw/api" GITHUB_STEP_SUMMARY=/dev/null PENWERN_REGISTRY="$_aw/reg.tsv" \
    REPO=acme/demo HEAD_SHA=abc HEAD_BRANCH=dependabot/uv/x AUTOMERGE_DENY=ansible-core bash -e step.sh > out 2>&1; echo $? > ec )
  cat "$_aw/merged" 2>/dev/null
}
_aw_held() {  # reason message
  assert_eq "$(_aw_run)" "" "automerge step: $2 is not merged"
  assert_contains "$(cat "$_aw/out")" "$1" "automerge step: $2 says why"
  assert_eq "$(cat "$_aw/ec")" "0" "automerge step: $2 is a normal outcome"
}

_aw_reset
assert_eq "$(_aw_run)" "-X PUT repos/acme/demo/pulls/7/merge -f merge_method=squash -f sha=abc" \
  "automerge step: a green minor update is squash-merged, pinned to the checked commit"

_aw_reset; echo '[]' > "$_aw/api/pr.json"
_aw_held "no open PR" "a branch with no open PR"
_aw_reset; sed -i 's/dependabot\[bot\]/someone/' "$_aw/api/pr.json"
_aw_held "was not opened by Dependabot" "a PR from anyone else"
_aw_reset; sed -i 's/abc/def/' "$_aw/api/pr.json"
_aw_held "has moved on" "a PR whose head is not the checked commit"
_aw_reset; echo '[{"sha":"a1","author":{"login":"dependabot[bot]"}},{"sha":"abc","author":{"login":"someone"}}]' > "$_aw/api/commits.json"
_aw_held "commits from someone other" "a PR with another person's commit on it"
_aw_reset; echo '[{"sha":"abc","author":null}]' > "$_aw/api/commits.json"
_aw_held "commits from someone other" "a PR with a commit GitHub cannot attribute"
_aw_reset; _aw_commit major
_aw_held "includes a major update" "a major update"

_aw_reset; echo "{\"check_runs\":[$(_aw_check 'lint / lint' success),$(_aw_check 'test / test' success),$(_aw_check 'security / security' success),$(_aw_check scan failure other-app)]}" > "$_aw/api/checks.json"
_aw_held "checks did not pass (scan)" "a PR failing another app's check"
sed -i 's/other-app/coderabbitai/' "$_aw/api/checks.json"
assert_contains "$(_aw_run)" "pulls/7/merge" "automerge step: CodeRabbit is advisory and does not hold a merge"

# A failed API call or unreadable input must fail the job, never fall through to the merge
for _f in pr commits checks commit files; do
  _aw_reset; echo 'not json' > "$_aw/api/$_f.json"
  assert_eq "$(_aw_run)" "" "automerge step: an unreadable $_f answer is not merged"
  assert_eq "$([ "$(cat "$_aw/ec")" -ne 0 ] && echo failed)" "failed" "automerge step: an unreadable $_f answer fails the job"
done
