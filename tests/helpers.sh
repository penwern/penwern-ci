# shellcheck shell=bash
# Pure-bash assertion harness. Sourced by tests/run.sh; test files share counters.
# Test files are sourced by run.sh and share TESTS_RUN/TESTS_FAILED — use `return`, never `exit`, inside test files.
set -u
: "${TESTS_RUN:=0}"
: "${TESTS_FAILED:=0}"

# _pcfail records a failure but is not itself a counted assertion (TESTS_RUN is not incremented here);
# callers (assert_*) increment TESTS_RUN before calling _pcfail, so "Ran N" may be less than total checks by design.
_pcfail() { echo "  FAIL: $1"; TESTS_FAILED=$((TESTS_FAILED + 1)); }

assert_eq() {  # actual expected [msg]
  TESTS_RUN=$((TESTS_RUN + 1))
  [ "$1" = "$2" ] || _pcfail "${3:-assert_eq}: expected [$2] got [$1]"
}

assert_contains() {  # haystack needle [msg]
  TESTS_RUN=$((TESTS_RUN + 1))
  case "$1" in
    *"$2"*) : ;;
    *) _pcfail "${3:-assert_contains}: [$1] does not contain [$2]" ;;
  esac
}

assert_exit() {  # actual_code expected_code [msg]
  TESTS_RUN=$((TESTS_RUN + 1))
  [ "$1" = "$2" ] || _pcfail "${3:-assert_exit}: expected exit $2 got $1"
}

mktmp() { mktemp -d 2>/dev/null || mktemp -d -t penwernci; }

# stub <dir> <name> <body>: write a fake tool. Give an unexpected call its own exit code, so a changed command shows.
stub() { mkdir -p "$1"; printf '#!/usr/bin/env bash\n%s\n' "$3" > "$1/$2"; chmod +x "$1/$2"; }

# tools_dir <tool...>: a folder holding only these real tools. As the whole PATH it proves what happens
# when some other tool is missing.
tools_dir() {
  local d t; d="$(mktmp)"
  for t in bash env dirname "$@"; do ln -s "$(command -v "$t")" "$d/$t"; done
  echo "$d"
}

# tree_sum <dir>: name and checksum of every file, to show that a command changed nothing
tree_sum() { ( cd "$1" && find . -type f -exec sha256sum {} + | LC_ALL=C sort ); }

# step_script <workflow file> <step name>: the step's `run: |` script, so a test runs what CI runs
step_script() {
  awk -v want="      - name: $2" '
    /^      - / { on = (index($0, want) == 1); body = 0; next }
    body && (/^          / || /^$/) { print substr($0, 11); next }
    { body = 0 }
    on && /^        run: \|$/ { body = 1 }' ".github/workflows/$1"
}
