# shellcheck shell=bash
# reusable-ansible-wiring.yml: assembling the deploy repo with every role, run as CI runs it, with a fake git.
_ww=.github/workflows/reusable-ansible-wiring.yml
_wr="$(sed -n 's/^  ROLE_NAMES: //p' $_ww)"
# Every role repo in the registry is wired in and readable by the App token
for _r in $(awk -F'\t' '$1 ~ /^ansible-/ {print $1}' registry.tsv); do
  assert_contains " $_wr " " ${_r#ansible-} " "wiring: $_r is in ROLE_NAMES"
  assert_eq "$(grep -cx "            $_r" $_ww)" "1" "wiring: the App token covers $_r"
done

_wire() {  # caller repo -> assembles into $_wt, exit code printed
  _wt="$(mktmp)"; mkdir "$_wt/target"; echo caller > "$_wt/target/from"
  step_script reusable-ansible-wiring.yml "Assemble deploy repo and roles" > "$_wt/step.sh"
  # shellcheck disable=SC2016
  stub "$_wt/bin" git '
[ "$1" = -c ] && [ "$3 $4 $5 $6 $7 $8" = "clone --quiet --depth 1 --branch main" ] || exit 64
case "$9" in *"/penwern/$FAIL_REPO.git") exit 128 ;; esac
mkdir -p "${10}"; echo "$9" > "${10}/from"'
  ( cd "$_wt" && PATH="$_wt/bin:$PATH" FAIL_REPO="${2:-none}" GH_TOKEN=tok-1 GITHUB_WORKSPACE="$_wt" GITHUB_REPOSITORY="penwern/$1" \
    DEPLOY_REPO=curate-ansible-deployment ROLE_NAMES="$_wr" bash -e step.sh > out 2>&1; echo $? > ec )
}
_wire ansible-cells
assert_eq "$(cat "$_wt/ec")" "0" "wiring: a role PR assembles"
assert_eq "$(cat "$_wt/deploy/from")" "https://github.com/penwern/curate-ansible-deployment.git" "wiring: a role PR gets the deploy repo at main"
for _n in $_wr; do
  _want="https://github.com/penwern/ansible-$_n.git"; [ "$_n" = cells ] && _want=caller
  assert_eq "$(cat "$_wt/deploy/roles/penwern.$_n/from")" "$_want" "wiring: penwern.$_n comes from $_want"
done
_wauth="$(printf 'x-access-token:tok-1' | base64 -w0)"
assert_eq "$(grep -F -e "$_wauth" -e tok-1 "$_wt/out")" "::add-mask::$_wauth" "wiring: the clone credential is masked and printed nowhere else"

_wire curate-ansible-deployment
assert_eq "$(cat "$_wt/ec") $(cat "$_wt/deploy/from")" "0 caller" "wiring: a deploy repo PR is checked itself, not main"
assert_eq "$(cat "$_wt/deploy/roles/penwern.nats/from")" "https://github.com/penwern/ansible-nats.git" "wiring: a deploy repo PR gets the roles at main"

_wire ansible-cells ansible-nats
assert_eq "$([ "$(cat "$_wt/ec")" -ne 0 ] && echo failed)" "failed" "wiring: a role that cannot be cloned fails the job"

# The checks themselves: both playbooks parse, and the tag check's exit code is the step's
_wc="$(mktmp)"; step_script reusable-ansible-wiring.yml "Syntax-check the playbooks" > "$_wc/step.sh"
# shellcheck disable=SC2016
stub "$_wc/bin" ansible-playbook '[ "$2" = --syntax-check ] || exit 64; [ "$1" != "$BAD" ]'
for _p in none curate.yml monitoring.yml; do
  BAD=$_p PATH="$_wc/bin:$PATH" bash -e "$_wc/step.sh"; ec=$?
  assert_eq "$([ "$ec" -eq 0 ] && echo none || echo $_p)" "$_p" "wiring: a syntax error in $_p fails the step"
done
assert_eq "$(sed -n '/name: Check documented tags exist/{n;s/^ *//p}' $_ww)" 'run: bash penwern-ci/scripts/check-ansible-tags.sh "$GITHUB_WORKSPACE/deploy"' "wiring: the tag check runs on the assembled repo"
