# shellcheck shell=bash
assert_eq "a" "a" "harness: eq matches"
assert_contains "hello world" "lo wo" "harness: contains matches"
assert_exit 0 0 "harness: exit matches"
_harness_tmp="$(mktmp)"; [ -d "$_harness_tmp" ] && assert_eq "dir" "dir" "harness: mktmp made a dir" || _pcfail "mktmp failed"
rm -rf "$_harness_tmp"
unset _harness_tmp

# run.sh itself: a test file that never ran its assertions must fail the suite, not vanish from it
_hr="$(mktmp)"; mkdir "$_hr/tests"; cp tests/run.sh tests/helpers.sh "$_hr/tests/"
_hr_run() { printf '%s\n' "$1" > "$_hr/tests/test_a.sh"; bash "$_hr/tests/run.sh" >/dev/null 2>&1; echo $?; }
assert_eq "$(_hr_run 'assert_eq a a')" "0" "harness: a passing file passes the suite"
assert_eq "$(_hr_run 'assert_eq a b')" "1" "harness: a failing file fails the suite"
assert_eq "$(_hr_run 'assert_eq a a; exit 0')" "1" "harness: a file that exits early fails the suite"
assert_eq "$(_hr_run $'assert_eq a a\nif then')" "1" "harness: a file that does not parse fails the suite"
assert_eq "$(_hr_run 'return 0')" "1" "harness: a file with no assertions fails the suite"
rm "$_hr/tests/test_a.sh"; bash "$_hr/tests/run.sh" >/dev/null 2>&1; ec=$?
assert_exit "$ec" 1 "harness: a suite with no test files fails"

# Several files skip their real-tool assertions when the tool is missing. That is for laptops, not CI.
if [ "${GITHUB_ACTIONS:-}" = true ]; then
  for _t in go golangci-lint ruff pytest ansible-lint yamllint terraform jq; do
    assert_exit "$(command -v "$_t" >/dev/null; echo $?)" 0 "harness: $_t is installed in CI, so its assertions run"
  done
fi
