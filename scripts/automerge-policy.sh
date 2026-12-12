#!/usr/bin/env bash
# Usage: automerge-policy.sh <repo-slug> <commit-message-file> <pr-files.jsonl> <checks.tsv>
#   commit-message-file: the Dependabot PR head commit message (its updated-dependencies block)
#   pr-files.jsonl:      one {"filename","patch"} object per changed file (GET pulls/N/files)
#   checks.tsv:          name<TAB>status<TAB>conclusion per check run on the head commit
# Env: AUTOMERGE_DENY = space-separated dependency names that always wait for review.
# Prints "merge" or "skip: <reason>" and exits 0 for either; exit 2 on bad input.
# The caller has already checked that the PR and all its commits are Dependabot's.
set -u
. "$(dirname "$0")/lib.sh"

usage="usage: automerge-policy.sh <repo-slug> <commit-message-file> <pr-files.jsonl> <checks.tsv>"
repo="${1:?$usage}"; msg="${2:?$usage}"; files="${3:?$usage}"; checks="${4:?$usage}"
for f in "$msg" "$files" "$checks"; do [ -f "$f" ] || die "input file not found: $f" 2; done

skip() { echo "skip: $1"; exit 0; }
mode() { bash "$(dirname "$0")/resolve-mode.sh" "$repo" "$1" 2>/dev/null; }

# Green CI only means something where tests gate; lint-only repos wait for a human
test_mode="$(mode test)" || skip "could not read test-mode for $repo from registry.tsv"
[ "$test_mode" = gate ] || skip "test-mode is $test_mode; only repos whose tests gate merge unreviewed"

# Every check finished and green, and each tier the registry runs is among them: a check
# GitHub has not created yet is absent, not running, so absence must hold the merge too
running="$(awk -F'\t' '$2 != "completed" {print $1}' "$checks" | paste -sd, -)"
[ -z "$running" ] || skip "checks still running ($running); the last to finish triggers another run"
failed="$(awk -F'\t' '$3 !~ /^(success|skipped|neutral)$/ {print $1}' "$checks" | paste -sd, -)"
[ -z "$failed" ] || skip "checks did not pass ($failed)"
required="lint test"
[ "$(mode security)" = none ] || required="$required security"
for tier in $required; do
  awk -F'\t' -v t="$tier" '($1 == t || index($1, t " ") == 1) && $3 == "success" {f=1} END {exit !f}' "$checks" ||
    skip "no passing $tier check yet"
done

# Grouped PRs list one update-type per dependency; every one must be there and be minor or patch
names="$(grep -cE '^- dependency-name: ' "$msg")"
types="$(grep -oE 'update-type: version-update:semver-[a-z]+' "$msg")"
[ "$names" -gt 0 ] || skip "no Dependabot update metadata in the commit message"
[ "$(grep -c . <<<"$types")" -eq "$names" ] || skip "an update has no update-type, so its size is unknown"
if grep -qvE 'semver-(minor|patch)$' <<<"$types"; then skip "includes a major update"; fi

for dep in ${AUTOMERGE_DENY:-}; do
  if grep -qxF -- "- dependency-name: $dep" "$msg"; then skip "updates $dep, which is pinned on purpose"; fi
done

# Runtime and toolchain moves are never routine: a .0 toolchain carries the most open
# advisories, and a raised Python floor can pass CI yet fail to install on a fleet host
jq -e '.filename' "$files" > /dev/null 2>&1 || die "PR files list is not valid JSON lines: $files" 2
# GitHub omits the patch on very large diffs; an unseen manifest diff cannot be cleared
if jq -r 'select(.patch == null) | .filename' "$files" |
  grep -qE '(^|/)(go\.mod|package\.json|pyproject\.toml|setup\.cfg|setup\.py)$'; then
  skip "a manifest diff is too large for GitHub to show, so its toolchain lines cannot be checked"
fi
if jq -r '.filename' "$files" |
  grep -qE '(^|/)(\.python-version|\.nvmrc|\.node-version|\.tool-versions|Dockerfile[^/]*)$'; then
  skip "changes a runtime or base image file"
fi
if jq -r '.patch // empty' "$files" |
  grep -qE '^[+-](go|toolchain) |^[+-].*requires-python|^[+-][[:space:]]*"node"[[:space:]]*:'; then
  skip "changes a language or toolchain version"
fi

echo merge
