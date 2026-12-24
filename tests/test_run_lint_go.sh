# shellcheck shell=bash
bash scripts/run-lint.sh go fixtures/go-clean >/tmp/rl_clean.out 2>&1; ec_clean=$?
assert_exit "$ec_clean" 0 "run-lint go: clean fixture passes ($(tail -1 /tmp/rl_clean.out))"

bash scripts/run-lint.sh go fixtures/go-dirty >/tmp/rl_dirty.out 2>&1; ec_dirty=$?
assert_exit "$ec_dirty" 1 "run-lint go: dirty fixture reports findings"

bash scripts/run-lint.sh go fixtures/does-not-exist >/tmp/rl_missing.out 2>&1; ec_missing=$?
assert_exit "$ec_missing" 2 "run-lint go: missing repo-root is an infra error (exit 2)"

# infra: a broken canonical config must be exit 2 (spec §6), NOT 1 (findings)
_bad_root="$(mktmp)"; mkdir -p "$_bad_root/configs"
printf 'version: "2"\nlinters:\n  enable: [not_a_real_linter_xyz]\n' > "$_bad_root/configs/golangci.yml"
PENWERN_CI_ROOT="$_bad_root" bash scripts/run-lint.sh go fixtures/go-clean >/tmp/rl_badcfg.out 2>&1; ec_bad=$?
assert_exit "$ec_bad" 2 "run-lint go: broken canonical config = infra error (exit 2), not findings"
assert_contains "$(cat /tmp/rl_badcfg.out)" "ERROR" "run-lint go: broken config emits error"

# go.mod tidiness: an untidy go.mod is a finding (exit 1), independent of golangci-lint
bash scripts/run-lint.sh go fixtures/go-untidy >/tmp/rl_untidy.out 2>&1; ec_untidy=$?
assert_exit "$ec_untidy" 1 "run-lint go: untidy go.mod reports findings"
assert_contains "$(cat /tmp/rl_untidy.out)" "not tidy" "run-lint go: untidy go.mod says how to fix it"

# infra: a go.mod that does not parse is exit 2, not a tidiness finding
_broken="$(mktmp)"; printf 'not a go.mod\n' > "$_broken/go.mod"; cp fixtures/go-clean/main.go "$_broken/"
bash scripts/run-lint.sh go "$_broken" >/tmp/rl_brokenmod.out 2>&1; ec_broken=$?
assert_exit "$ec_broken" 2 "run-lint go: unparseable go.mod = infra error (exit 2), not findings"

# regression: go prints "go: downloading ..." to stderr before the diff; that must still be a
# finding (exit 1), not an infra error. A stub go on PATH reproduces the ordering offline.
_stub="$(mktmp)"
cat > "$_stub/go" <<'STUB'
#!/usr/bin/env bash
if [ "$1" = mod ]; then echo "go: downloading example.com/x v1.0.0" >&2; echo "diff current/go.mod tidy/go.mod"; exit 1; fi
exec "$REAL_GO" "$@"
STUB
chmod +x "$_stub/go"
REAL_GO="$(command -v go)" PATH="$_stub:$PATH" bash scripts/run-lint.sh go fixtures/go-clean >/tmp/rl_dl.out 2>&1; ec_dl=$?
assert_exit "$ec_dl" 1 "run-lint go: stderr download lines before the diff still report findings"

# infra: no golangci-lint, no go, or no canonical config is exit 2, never a pass
PATH="$(tools_dir go)" bash scripts/run-lint.sh go fixtures/go-clean >/tmp/rl_nogcl.out 2>&1; ec=$?
assert_exit "$ec" 2 "run-lint go: golangci-lint not on PATH exits 2"
assert_contains "$(cat /tmp/rl_nogcl.out)" "golangci-lint not installed" "run-lint go: names the missing golangci-lint"
_nogo="$(tools_dir)"; stub "$_nogo" golangci-lint 'exit 0'
PATH="$_nogo" bash scripts/run-lint.sh go fixtures/go-clean >/tmp/rl_nogo.out 2>&1; ec=$?
assert_exit "$ec" 2 "run-lint go: go not on PATH exits 2"
PATH="$_nogo:$PATH" PENWERN_CI_ROOT="$(mktmp)" bash scripts/run-lint.sh go fixtures/go-clean >/tmp/rl_nocfg.out 2>&1; ec=$?
assert_exit "$ec" 2 "run-lint go: missing canonical config exits 2"

# golangci-lint runs with the canonical config, and its findings fail the gate when go.mod is tidy
_gcl="$(mktmp)"
# shellcheck disable=SC2016
stub "$_gcl" golangci-lint '[ "$*" = "run ./... --config $WANT_CFG" ] || exit 64; exit "${GCL_RC:-0}"'
_glrun() { PATH="$_gcl:$PATH" WANT_CFG="$PWD/configs/golangci.yml" bash scripts/run-lint.sh go fixtures/go-clean >/tmp/rl_gcl.out 2>&1; echo $?; }
assert_eq "$(_glrun)" "0" "run-lint go: golangci-lint gets the canonical config"
assert_eq "$(GCL_RC=1 _glrun)" "1" "run-lint go: golangci-lint findings alone fail the gate"
assert_eq "$(GCL_RC=3 _glrun)" "2" "run-lint go: golangci-lint exit 3 is infra 2"
