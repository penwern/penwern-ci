#!/usr/bin/env bash
set -u
cd "$(dirname "$0")/.." || { echo "run.sh: cannot cd to repo root" >&2; exit 1; }
TESTS_RUN=0
TESTS_FAILED=0
. tests/helpers.sh
# NOTE: test files are SOURCED — never call `exit` in a test file (it kills the runner); use `return` instead.
_finished=0
trap '[ "$_finished" = 1 ] || { echo "run.sh: $_test_file stopped the run before the end"; exit 1; }' EXIT
for _test_file in tests/test_*.sh; do
  echo "== $_test_file =="
  bash -n "$_test_file" || { _pcfail "$_test_file does not parse"; continue; }
  _before="$TESTS_RUN"
  # shellcheck disable=SC1090
  . "$_test_file"
  # A file that returns at the top would otherwise leave the suite green
  [ "$TESTS_RUN" -gt "$_before" ] || _pcfail "$_test_file ran no assertions"
done
_finished=1
echo "---"
echo "Ran $TESTS_RUN assertions, $TESTS_FAILED failed"
[ "$TESTS_FAILED" -eq 0 ]
