# shellcheck shell=bash
# run-security.sh — orchestration/aggregation tests using STUB scanners on PATH.
# The real scanners (gitleaks/govulncheck/pip-audit/trivy/npm) are not needed: each
# stub ignores its args and exits with a code chosen via an env var, so we can drive
# every clean/findings/infra branch deterministically without installing anything.

# Build a stub bin dir; prepend to PATH so stubs shadow any real tool but coreutils
# (in /usr/bin) stay reachable.
_secbin="$(mktmp)/bin"; mkdir -p "$_secbin"
for _tool in gitleaks govulncheck pip-audit trivy npm uv; do
  _var="STUB_$(printf '%s' "$_tool" | tr 'a-z-' 'A-Z_')_RC"
  _log="${_var%_RC}_LOG"
  {
    echo '#!/usr/bin/env bash'
    # Optional arg log (STUB_<TOOL>_LOG=file) so tests can assert how a scanner was invoked.
    echo "if [ -n \"\${$_log:-}\" ]; then printf '%s\\n' \"\$*\" >> \"\$$_log\"; fi"
    echo "if [ -n \"\${$_log:-}\" ]; then echo \"\$PWD\" >> \"\$$_log.cwd\"; fi"
    echo "exit \${$_var:-0}"
  } > "$_secbin/$_tool"
  chmod +x "$_secbin/$_tool"
done
_secpath="$_secbin:$PATH"

# roots: go needs only an existing dir; python needs requirements.txt; js needs a lockfile
_sec_go="$(mktmp)/go"; mkdir -p "$_sec_go"
_sec_py="$(mktmp)/py"; mkdir -p "$_sec_py"; : > "$_sec_py/requirements.txt"
_sec_js="$(mktmp)/js"; mkdir -p "$_sec_js"; : > "$_sec_js/package-lock.json"

_rs() { PATH="$_secpath" bash scripts/run-security.sh "$@"; }

# all clean -> 0
( _rs go "$_sec_go" >/tmp/rs1.out 2>&1 ); ec=$?
assert_exit "$ec" 0 "run-security go: all scanners clean -> 0"

# gitleaks finds a leak (rc 1) -> findings -> 1
( STUB_GITLEAKS_RC=1 _rs go "$_sec_go" >/tmp/rs2.out 2>&1 ); ec=$?
assert_exit "$ec" 1 "run-security go: gitleaks leak -> 1"

# govulncheck vulns (rc 3) -> findings -> 1
( STUB_GOVULNCHECK_RC=3 _rs go "$_sec_go" >/tmp/rs3.out 2>&1 ); ec=$?
assert_exit "$ec" 1 "run-security go: govulncheck vulns (rc 3) -> 1"

# govulncheck unexpected exit (rc 99) -> infra -> 2
( STUB_GOVULNCHECK_RC=99 _rs go "$_sec_go" >/tmp/rs4.out 2>&1 ); ec=$?
assert_exit "$ec" 2 "run-security go: govulncheck unexpected rc -> infra 2"

# trivy misconfig (rc 1) -> findings -> 1
( STUB_TRIVY_RC=1 _rs go "$_sec_go" >/tmp/rs5.out 2>&1 ); ec=$?
assert_exit "$ec" 1 "run-security go: trivy misconfig -> 1"

# trivy unexpected exit (rc 2) -> infra -> 2
( STUB_TRIVY_RC=2 _rs go "$_sec_go" >/tmp/rs6.out 2>&1 ); ec=$?
assert_exit "$ec" 2 "run-security go: trivy unexpected rc -> infra 2"

# python: pip-audit vulns (rc 1) -> 1
( STUB_PIP_AUDIT_RC=1 _rs python "$_sec_py" >/tmp/rs7.out 2>&1 ); ec=$?
assert_exit "$ec" 1 "run-security python: pip-audit vulns -> 1"

# js: npm audit vulns (rc 1) -> 1
( STUB_NPM_RC=1 _rs js-vanilla "$_sec_js" >/tmp/rs8.out 2>&1 ); ec=$?
assert_exit "$ec" 1 "run-security js: npm audit vulns -> 1"

# js-spfx: runs npm audit like the other js languages
( STUB_NPM_RC=1 _rs js-spfx "$_sec_js" >/tmp/rs8b.out 2>&1 ); ec=$?
assert_exit "$ec" 1 "run-security js-spfx: npm audit vulns -> 1"
( _rs js-spfx "$_sec_js" >/tmp/rs8c.out 2>&1 ); ec=$?
assert_exit "$ec" 0 "run-security js-spfx: all clean -> 0"

# js-electron: runs npm audit like the other js languages
( STUB_NPM_RC=1 _rs js-electron "$_sec_js" >/tmp/rs8d.out 2>&1 ); ec=$?
assert_exit "$ec" 1 "run-security js-electron: npm audit vulns -> 1"
( _rs js-electron "$_sec_js" >/tmp/rs8e.out 2>&1 ); ec=$?
assert_exit "$ec" 0 "run-security js-electron: all clean -> 0"

# ansible: no dependency scanner, gitleaks + trivy only; all clean -> 0
( _rs ansible "$_sec_go" >/tmp/rs9.out 2>&1 ); ec=$?
assert_exit "$ec" 0 "run-security ansible: gitleaks+trivy only, clean -> 0"

# unsupported language -> infra 2
( _rs cobol "$_sec_go" >/tmp/rs10.out 2>&1 ); ec=$?
assert_exit "$ec" 2 "run-security: unsupported language -> infra 2"

# missing repo-root -> infra 2
( _rs go "$_sec_go/does-not-exist" >/tmp/rs11.out 2>&1 ); ec=$?
assert_exit "$ec" 2 "run-security: missing repo-root -> infra 2"

# --- python with uv.lock: audit the exported locked runtime deps ---
_sec_uv="$(mktmp)/uv"; mkdir -p "$_sec_uv"; : > "$_sec_uv/uv.lock"

( _rs python "$_sec_uv" >/tmp/rs12.out 2>&1 ); ec=$?
assert_exit "$ec" 0 "run-security python+uv.lock: clean -> 0"

( STUB_PIP_AUDIT_RC=1 _rs python "$_sec_uv" >/tmp/rs13.out 2>&1 ); ec=$?
assert_exit "$ec" 1 "run-security python+uv.lock: pip-audit vulns -> 1"

( STUB_UV_RC=1 _rs python "$_sec_uv" >/tmp/rs14.out 2>&1 ); ec=$?
assert_exit "$ec" 2 "run-security python+uv.lock: uv export failure -> infra 2"

# no uv on PATH (stub bin without uv, then coreutils only)
_secbin_nouv="$(mktmp)/bin"; mkdir -p "$_secbin_nouv"
for _t in gitleaks govulncheck pip-audit trivy npm; do cp "$_secbin/$_t" "$_secbin_nouv/$_t"; done
( PATH="$_secbin_nouv:/usr/bin:/bin" bash scripts/run-security.sh python "$_sec_uv" >/tmp/rs15.out 2>&1 ); ec=$?
assert_exit "$ec" 2 "run-security python+uv.lock: uv missing -> infra 2"

# uv path: uv export gets the locked-runtime flags, pip-audit runs with --disable-pip
_uvlog="$(mktmp)/uv.log"; _palog="$(mktmp)/pa.log"
( STUB_UV_LOG="$_uvlog" STUB_PIP_AUDIT_LOG="$_palog" _rs python "$_sec_uv" >/tmp/rs16.out 2>&1 ); ec=$?
assert_exit "$ec" 0 "run-security python+uv.lock: logged run -> 0"
assert_contains "$(cat "$_uvlog" 2>/dev/null)" "export --frozen --no-dev --no-emit-project --no-emit-local --format requirements-txt" "uv export flags"
assert_contains "$(cat "$_palog" 2>/dev/null)" "--disable-pip" "pip-audit gets --disable-pip with uv.lock"

# uv.lock wins over requirements.txt
: > "$_sec_uv/requirements.txt"
_palog2="$(mktmp)/pa2.log"
( STUB_PIP_AUDIT_LOG="$_palog2" _rs python "$_sec_uv" >/tmp/rs17.out 2>&1 ); ec=$?
assert_contains "$(cat "$_palog2" 2>/dev/null)" "--disable-pip" "uv.lock takes precedence over requirements.txt"

# without uv.lock the pip path is unchanged (no --disable-pip)
_palog3="$(mktmp)/pa3.log"
( STUB_PIP_AUDIT_LOG="$_palog3" _rs python "$_sec_py" >/tmp/rs18.out 2>&1 ); ec=$?
assert_eq "$(cat "$_palog3" 2>/dev/null)" "-r requirements.txt" "no uv.lock: pip-audit -r requirements.txt unchanged"

# gitleaks prints only rule, file, line and fingerprint per finding, via a fixed template.
# Not CSV or -v: both print Match, and --redact masks only the captured group inside it.
_gllog="$(mktmp)/gl.log"
( STUB_GITLEAKS_LOG="$_gllog" _rs go "$_sec_go" >/tmp/rs19.out 2>&1 ); ec=$?
assert_eq "$(cat "$_gllog" 2>/dev/null)" "detect --no-git --no-banner --redact --report-format template --report-template $PWD/configs/gitleaks-findings.tmpl --report-path - --source ." "gitleaks: location-only template report to stdout"

# every scanner scans the caller's repo, and each is told to fail on what it finds
_cwdlog="$(mktmp)"
( STUB_GITLEAKS_LOG="$_cwdlog/gl" STUB_TRIVY_LOG="$_cwdlog/tv" STUB_NPM_LOG="$_cwdlog/npm" _rs js-vanilla "$_sec_js" >/tmp/rs20.out 2>&1 ); ec=$?
assert_exit "$ec" 0 "run-security js: logged run -> 0"
assert_eq "$(cat "$_cwdlog"/*.cwd | sort | uniq -c | tr -s ' ')" " 3 $_sec_js" "run-security: gitleaks, npm audit and trivy all run in the caller's repo"
assert_eq "$(cat "$_cwdlog/tv")" "config --quiet --exit-code 1 ." "trivy: findings give a non-zero exit"
assert_eq "$(cat "$_cwdlog/npm")" "audit --audit-level=high" "npm audit: high and critical fail"

# any other exit code from any scanner is infra 2, even when another scanner has findings
while read -r _tool _lang _root; do
  _var="STUB_$(printf '%s' "$_tool" | tr 'a-z-' 'A-Z_')_RC"
  for _rc in 2 127; do
    ( [ "$_tool" = trivy ] || export STUB_TRIVY_RC=1; export "$_var=$_rc"; _rs "$_lang" "$_root" >/tmp/rs21.out 2>&1 ); ec=$?
    assert_exit "$ec" 2 "run-security $_lang: $_tool exit $_rc -> infra 2"
  done
  # and a scanner that is not installed is infra 2, not a skipped scan
  _nopath="$(tools_dir)"
  for _t in "$_secbin"/*; do [ "${_t##*/}" = "$_tool" ] || cp "$_t" "$_nopath/"; done
  ( PATH="$_nopath" bash scripts/run-security.sh "$_lang" "$_root" >/tmp/rs22.out 2>&1 ); ec=$?
  assert_exit "$ec" 2 "run-security $_lang: $_tool missing -> infra 2"
  assert_contains "$(cat /tmp/rs22.out)" "$_tool not on PATH" "run-security $_lang: names the missing $_tool"
done <<ROWS
gitleaks terraform $_sec_go
govulncheck go $_sec_go
pip-audit python $_sec_py
npm js-vanilla $_sec_js
trivy terraform $_sec_go
ROWS

( _rs js-vanilla "$_sec_go" >/tmp/rs23.out 2>&1 ); ec=$?
assert_exit "$ec" 2 "run-security js: no package-lock.json -> infra 2"
