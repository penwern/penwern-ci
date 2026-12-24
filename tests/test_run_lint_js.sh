# shellcheck shell=bash
# run-lint.sh JS arm: dispatch, and how it reads each tool's exit code. npm and npx are stubs,
# so nothing is downloaded and the real eslint and prettier are not run here.

# bad language -> exit 2
bash scripts/run-lint.sh js-bad-lang /tmp >/tmp/rljsbad.out 2>&1; ec=$?
assert_exit "$ec" 2 "run-lint js: unsupported language exits 2"

# js-vanilla: missing package.json -> exit 2
_js_nopkg="$(mktmp)"
bash scripts/run-lint.sh js-vanilla "$_js_nopkg" >/tmp/rljs_nopkg.out 2>&1; ec=$?
assert_exit "$ec" 2 "run-lint js-vanilla: missing package.json exits 2"
assert_contains "$(cat /tmp/rljs_nopkg.out)" "package.json" "run-lint js-vanilla: missing package.json message mentions package.json"

# js-next: missing package.json -> exit 2
_jsn_nopkg="$(mktmp)"
bash scripts/run-lint.sh js-next "$_jsn_nopkg" >/tmp/rljsn_nopkg.out 2>&1; ec=$?
assert_exit "$ec" 2 "run-lint js-next: missing package.json exits 2"

# Both js-vanilla and js-next: missing repo-root -> exit 2 (caught before package.json check)
bash scripts/run-lint.sh js-vanilla fixtures/js-does-not-exist >/tmp/rljs_noroot.out 2>&1; ec=$?
assert_exit "$ec" 2 "run-lint js-vanilla: missing repo-root exits 2"

bash scripts/run-lint.sh js-next fixtures/js-does-not-exist >/tmp/rljsn_noroot.out 2>&1; ec=$?
assert_exit "$ec" 2 "run-lint js-next: missing repo-root exits 2"

# The canonical pins must be present: the JS arm installs eslint/prettier at the
# pinned versions rather than using the repo's own copies, so an unset variable is
# an infra error (exit 2), never a silent fall-back to whatever the repo shipped.
_js_pkg="$(mktmp)"; printf '{"name":"t","version":"1.0.0"}\n' > "$_js_pkg/package.json"

( unset ESLINT_VERSION; PRETTIER_VERSION=3.9.8 bash scripts/run-lint.sh js-vanilla "$_js_pkg" ) >/tmp/rljs_noesl.out 2>&1; ec=$?
assert_exit "$ec" 2 "run-lint js: unset ESLINT_VERSION exits 2"
assert_contains "$(cat /tmp/rljs_noesl.out)" "ESLINT_VERSION" "run-lint js: unset ESLINT_VERSION names the variable"

( unset PRETTIER_VERSION; ESLINT_VERSION=9.39.4 bash scripts/run-lint.sh js-vanilla "$_js_pkg" ) >/tmp/rljs_nopret.out 2>&1; ec=$?
assert_exit "$ec" 2 "run-lint js: unset PRETTIER_VERSION exits 2"
assert_contains "$(cat /tmp/rljs_nopret.out)" "PRETTIER_VERSION" "run-lint js: unset PRETTIER_VERSION names the variable"

# The js arm must not reach for the repo's own linters any more. Strip comments
# first: the code comment explaining WHY the flag was dropped names it too.
assert_eq "$(sed 's/#.*//' scripts/run-lint.sh | grep -c -- '--no-install')" "0" \
  "run-lint js: no --no-install on an executable line (pins would be bypassed)"

# ...and it must invoke the pinned versions, not bare tool names. The single quotes
# are deliberate: these are literal grep patterns, not expansions.
# shellcheck disable=SC2016
assert_eq "$(sed 's/#.*//' scripts/run-lint.sh | grep -c -- 'eslint@\$ESLINT_VERSION')" "1" \
  "run-lint js: eslint invoked at the pinned version"
# shellcheck disable=SC2016
assert_eq "$(sed 's/#.*//' scripts/run-lint.sh | grep -c -- 'prettier@\$PRETTIER_VERSION')" "1" \
  "run-lint js: prettier invoked at the pinned version"

# Each tool's exit code decides the verdict. The stubs accept only the exact calls the gate should make.
_js_bin="$(mktmp)"
# shellcheck disable=SC2016
stub "$_js_bin" npm '[ "$*" = ci ] && [ -f package.json ] && exit "${NPM_RC:-0}"; echo "unexpected npm $*" >&2; exit 64'
# shellcheck disable=SC2016
stub "$_js_bin" npx '[ -f package.json ] || exit 64
case "$*" in
  "--yes eslint@9.0.1 .") exit "${ESLINT_RC:-0}" ;;
  "--yes prettier@3.0.1 --check .") exit "${PRETTIER_RC:-0}" ;;
esac
echo "unexpected npx $*" >&2; exit 64'
_jsrun() { PATH="$_js_bin:$PATH" ESLINT_VERSION=9.0.1 PRETTIER_VERSION=3.0.1 bash scripts/run-lint.sh "$1" "$_js_pkg" >/tmp/rljs_rc.out 2>&1; echo $?; }
for _lang in js-vanilla js-next; do
  assert_eq "$(_jsrun $_lang)" "0" "run-lint $_lang: eslint and prettier clean -> 0"
  assert_eq "$(ESLINT_RC=1 _jsrun $_lang)" "1" "run-lint $_lang: eslint findings -> 1"
  assert_eq "$(PRETTIER_RC=1 _jsrun $_lang)" "1" "run-lint $_lang: prettier findings -> 1"
  assert_eq "$(ESLINT_RC=2 _jsrun $_lang)" "2" "run-lint $_lang: eslint crash -> infra 2"
  assert_eq "$(PRETTIER_RC=2 _jsrun $_lang)" "2" "run-lint $_lang: prettier crash -> infra 2"
  assert_eq "$(ESLINT_RC=1 PRETTIER_RC=2 _jsrun $_lang)" "2" "run-lint $_lang: a crash is not hidden by the other tool's findings"
  assert_eq "$(NPM_RC=1 _jsrun $_lang)" "2" "run-lint $_lang: failed npm ci -> infra 2"
done

# js-spfx: lint is owned by the SPFx gulp toolchain, so run-lint is an explicit no-op
# (exit 0) that must not need package.json, npm or the eslint/prettier pins.
_spfx_root="$(mktmp)"
( unset ESLINT_VERSION PRETTIER_VERSION; bash scripts/run-lint.sh js-spfx "$_spfx_root" ) >/tmp/rljs_spfx.out 2>&1; ec=$?
assert_exit "$ec" 0 "run-lint js-spfx: toolchain-owned, exits 0 without running anything"
assert_contains "$(cat /tmp/rljs_spfx.out)" "toolchain" "run-lint js-spfx: says lint is toolchain-owned"
bash scripts/run-lint.sh js-spfx fixtures/js-does-not-exist >/tmp/rljs_spfx_noroot.out 2>&1; ec=$?
assert_exit "$ec" 2 "run-lint js-spfx: missing repo-root still exits 2"

# js-electron: lint runs in the repo's own Windows workflow, so run-lint is an explicit no-op
_el_root="$(mktmp)"
( unset ESLINT_VERSION PRETTIER_VERSION; bash scripts/run-lint.sh js-electron "$_el_root" ) >/tmp/rljs_el.out 2>&1; ec=$?
assert_exit "$ec" 0 "run-lint js-electron: owned by the repo workflow, exits 0 without running anything"
assert_contains "$(cat /tmp/rljs_el.out)" "own Windows workflow" "run-lint js-electron: says where lint runs"
