# shellcheck shell=bash
_rm() { bash scripts/resolve-mode.sh "$1" 2>&1; }

out="$(_rm curate-preservation-core)"; ec=$?
assert_eq "$out" "gate" "resolve: known gate repo"
assert_exit "$ec" 0 "resolve: known repo exits 0"

# Advisory branch — exercised via a temp registry so the test doesn't depend on
# the real registry having an advisory row (all 14 repos are now in gate).
_adv_reg="$(mktmp)/adv-reg.tsv"
printf '# repo\tlanguage\tmode\towner\n' > "$_adv_reg"
printf 'fake-advisory-repo\tgo\tadvisory\tplatform\n' >> "$_adv_reg"
out="$(PENWERN_REGISTRY="$_adv_reg" bash scripts/resolve-mode.sh fake-advisory-repo 2>&1)"; ec=$?
assert_eq "$out" "advisory" "resolve: advisory mode returned for advisory row"
assert_exit "$ec" 0 "resolve: advisory repo exits 0"

out="$(_rm not-a-real-repo)"; ec=$?
assert_exit "$ec" 3 "resolve: unknown repo fails loud (exit 3)"
assert_contains "$out" "not registered" "resolve: unknown repo message"

# --- test-mode (kind=test, reads column 5) ---
_tm_reg="$(mktmp)/tm-reg.tsv"
printf '# repo\tlanguage\tmode\towner\ttest-mode\n' > "$_tm_reg"
printf 'tm-gate\tpython\tgate\tt\tgate\n'      >> "$_tm_reg"
printf 'tm-adv\tpython\tgate\tt\tadvisory\n'   >> "$_tm_reg"
printf 'tm-none\tpython\tgate\tt\tnone\n'      >> "$_tm_reg"
printf 'tm-bad\tpython\tgate\tt\tgarbage\n'    >> "$_tm_reg"

out="$(PENWERN_REGISTRY="$_tm_reg" bash scripts/resolve-mode.sh tm-gate test 2>&1)"; ec=$?
assert_eq "$out" "gate" "resolve test: gate"
assert_exit "$ec" 0 "resolve test: gate exit 0"

out="$(PENWERN_REGISTRY="$_tm_reg" bash scripts/resolve-mode.sh tm-adv test 2>&1)"; ec=$?
assert_eq "$out" "advisory" "resolve test: advisory"
assert_exit "$ec" 0 "resolve test: advisory exit 0"

out="$(PENWERN_REGISTRY="$_tm_reg" bash scripts/resolve-mode.sh tm-none test 2>&1)"; ec=$?
assert_eq "$out" "none" "resolve test: none is valid"
assert_exit "$ec" 0 "resolve test: none exit 0"

out="$(PENWERN_REGISTRY="$_tm_reg" bash scripts/resolve-mode.sh tm-bad test 2>&1)"; ec=$?
assert_exit "$ec" 4 "resolve test: invalid test-mode exit 4"

# lint kind still reads column 3 (explicit kind)
out="$(PENWERN_REGISTRY="$_tm_reg" bash scripts/resolve-mode.sh tm-gate lint 2>&1)"
assert_eq "$out" "gate" "resolve lint: explicit lint kind reads col 3"

# real registry: format-reporting test-mode is gate
out="$(bash scripts/resolve-mode.sh curate-format-reporting test 2>&1)"
assert_eq "$out" "gate" "resolve test: format-reporting gate in real registry"

# --- security-mode (kind=security, reads column 6) ---
_sm_reg="$(mktmp)/sm-reg.tsv"
printf '# repo\tlanguage\tmode\towner\ttest-mode\tsecurity-mode\n' > "$_sm_reg"
printf 'sm-gate\tpython\tgate\tt\tnone\tgate\n'      >> "$_sm_reg"
printf 'sm-adv\tpython\tgate\tt\tnone\tadvisory\n'   >> "$_sm_reg"
printf 'sm-none\tpython\tgate\tt\tnone\tnone\n'      >> "$_sm_reg"
printf 'sm-bad\tpython\tgate\tt\tnone\tgarbage\n'    >> "$_sm_reg"

out="$(PENWERN_REGISTRY="$_sm_reg" bash scripts/resolve-mode.sh sm-gate security 2>&1)"; ec=$?
assert_eq "$out" "gate" "resolve security: gate"
assert_exit "$ec" 0 "resolve security: gate exit 0"

out="$(PENWERN_REGISTRY="$_sm_reg" bash scripts/resolve-mode.sh sm-adv security 2>&1)"
assert_eq "$out" "advisory" "resolve security: advisory"

out="$(PENWERN_REGISTRY="$_sm_reg" bash scripts/resolve-mode.sh sm-none security 2>&1)"
assert_eq "$out" "none" "resolve security: none is valid"

out="$(PENWERN_REGISTRY="$_sm_reg" bash scripts/resolve-mode.sh sm-bad security 2>&1)"; ec=$?
assert_exit "$ec" 4 "resolve security: invalid security-mode exit 4"

# security kind does not bleed into test/lint columns: sm-gate has test-mode=none, lint mode=gate
out="$(PENWERN_REGISTRY="$_sm_reg" bash scripts/resolve-mode.sh sm-gate test 2>&1)"
assert_eq "$out" "none" "resolve security: kind=test still reads col 5 (none)"

# NOTE: security-mode resolution is asserted above against "$_sm_reg" (gate /
# advisory / none / garbage), NOT against the real registry. Two assertions that
# pinned curate-preservation-core to advisory and curate-ansible-deployment to
# none used to live here; they broke the suite the moment those repos were flipped,
# while adding no coverage the temp registry does not already provide. Same reason
# the advisory-branch exemplars were moved to temp registries earlier — a mode flip
# in registry.tsv must never break the self-tests.

# invalid kind argument -> exit 2 (usage/infra)
out="$(bash scripts/resolve-mode.sh curate-format-reporting bad-kind 2>&1)"; ec=$?
assert_exit "$ec" 2 "resolve: invalid kind exits 2"
assert_contains "$out" "invalid kind" "resolve: invalid kind message"

# --- damaged registry lines fail loud, for every kind ---
_dm_reg="$(mktmp)/dm-reg.tsv"
{
  printf '# repo\tlanguage\tmode\towner\ttest-mode\tsecurity-mode\n'
  printf '#dm-off\tgo\tgate\tt\tgate\tgate\n'      # commented out
  printf 'dm-longer\tgo\tgate\tt\tgate\tgate\n'     # another repo whose name starts the same
  printf 'dm-spaces  go  gate  t  gate  gate\n'      # spaces, not tabs
  printf 'dm-short\tgo\n'                            # columns missing
  printf 'dm-empty\tgo\t\tt\t\t\n'                  # columns empty
  printf 'dm-none\tgo\tnone\tt\tgate\tgate\n'       # none is not a lint mode
  printf 'dm-crlf\tgo\tgate\tt\tgate\tgate\r\n'     # saved with Windows line endings
} > "$_dm_reg"
_dm() { PENWERN_REGISTRY="$_dm_reg" bash scripts/resolve-mode.sh "$1" "$2" 2>/dev/null; echo "$?"; }
for _k in lint test security; do
  for _r in dm-off '#dm-off' dm dm-spaces; do
    assert_eq "$(_dm "$_r" $_k)" "3" "resolve $_k: '$_r' is not registered -> 3, no mode printed"
  done
  for _r in dm-short dm-empty; do
    assert_eq "$(_dm $_r $_k)" "4" "resolve $_k: $_r has no mode -> 4, no mode printed"
  done
done
assert_eq "$(_dm dm-none lint)" "4" "resolve lint: none is not a valid lint mode -> 4"
assert_eq "$(_dm dm-crlf security)" "4" "resolve security: a CRLF line -> 4"
out="$(PENWERN_REGISTRY=/nonexistent/reg.tsv bash scripts/resolve-mode.sh dm-longer 2>/dev/null)"; ec=$?
assert_eq "$ec$out" "2" "resolve: missing registry -> 2, no mode printed"

# --- the real registry: the shape every gate relies on. No repo's mode is pinned here. ---
_reg_bad="$(grep -v '^#' registry.tsv | awk -F'\t' 'NF != 6 || seen[$1]++ {print $1}')"
assert_eq "$_reg_bad" "" "registry.tsv: every row has 6 tab-separated columns and is listed once"
_empty="$(mktmp)"
while read -r _r _ || [ -n "$_r" ]; do
  case "$_r" in '#'*) continue ;; esac
  for _k in lint test security; do
    bash scripts/resolve-mode.sh "$_r" $_k >/dev/null 2>&1; ec=$?
    assert_exit "$ec" 0 "registry.tsv: $_r has a valid $_k mode"
  done
  out="$(bash scripts/sync-config.sh "$_r" "$_empty" --check 2>&1)"
  assert_eq "$(grep -cE 'not implemented|not registered' <<<"$out")" "0" "registry.tsv: $_r has a known language"
done < registry.tsv
