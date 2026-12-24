# shellcheck shell=bash
# The reusable workflows run in every other repo at once, so what callers and the runner rely on
# is checked here by reading the YAML. actionlint (self-test.yml) covers syntax and types.
_wd=.github/workflows

# --- the gate steps: run them with a fake entry script, so its arguments and exit code are seen ---
for _tier in lint:"Lint (mode" test:"Run tests (mode" security:"Security scan (mode"; do
  _name="${_tier%%:*}"; _ws="$(mktmp)"
  step_script "reusable-$_name.yml" "${_tier#*:}" > "$_ws/step.sh"
  # shellcheck disable=SC2016
  stub "$_ws/penwern-ci/scripts" "$_name-entry.sh" 'printf "%s\n" "$PENWERN_CI_ROOT" "$@"; exit "$FAKE_RC"'
  for _rc in 0 1 2; do
    out="$(FAKE_RC=$_rc GITHUB_WORKSPACE="$_ws" GITHUB_REPOSITORY=acme/demo LANGUAGE=go bash -e "$_ws/step.sh")"; ec=$?
    assert_exit "$ec" "$_rc" "reusable-$_name: the step exits with the gate's own code $_rc"
    assert_eq "$out" "$_ws/penwern-ci"$'\ndemo\ngo\n'"$_ws/target" "reusable-$_name: repo name, language and checkout reach the gate"
  done
done
assert_eq "$(grep -lE 'continue-on-error' $_wd/*.yml)" "" "workflows: no step may fail quietly"

# --- who may do what ---
_perms() { awk '/^permissions:/ {p=1; next} p && /^  / {print $1 $2; next} {p=0}' "$1" | paste -sd' ' -; }
for _w in "$_wd"/*.yml; do
  case "$_w" in
    */reusable-release.yml) _want="contents:write" ;;
    */reusable-dependabot-automerge.yml) _want="checks:read contents:write pull-requests:write" ;;
    *) _want="contents:read" ;;
  esac
  assert_eq "$(_perms "$_w")" "$_want" "${_w##*/}: token permissions"
done
assert_eq "$(grep -nE '^ +permissions:|pull_request_target|secrets: inherit' $_wd/*.yml)" "" "workflows: no job widens its permissions, and none runs PR code with secrets"
_mints="$(grep -c 'uses: actions/create-github-app-token@' $_wd/*.yml | awk -F: '{n += $2} END {print n}')"
assert_eq "$(grep -hE '^ +permission-' $_wd/*.yml | sort | uniq -c | tr -s ' ')" " $_mints permission-contents: read" "workflows: every App token is read-only"

# --- where jobs run: Dependabot's new third-party code never reaches the self-hosted runner ---
_opt="runs-on: \${{ (vars.CI_RUNNER == 'campc' && github.actor != 'dependabot[bot]' && !startsWith(github.head_ref, 'dependabot/')) && 'campc' || "
for _w in "$_wd"/*.yml; do
  while IFS= read -r _line; do
    case "$_line" in
      *"runs-on: ubuntu-latest" | *"${_opt}inputs.runner }}" | *"${_opt}'ubuntu-latest' }}") _ok=y ;;
      *) _ok="$_line" ;;
    esac
    assert_eq "$_ok" "y" "${_w##*/}: runner is hosted, or self-hosted with both Dependabot exclusions"
  done < <(grep 'runs-on:' "$_w")
done

# --- pins ---
assert_eq "$(grep -hE '^ *(- )?uses: ' $_wd/*.yml | sed -E 's/.*uses: //' | grep -vE '^actions/[a-z-]+@v[0-9]+$|^[^@]+@[0-9a-f]{40}( |$)')" "" \
  "workflows: every third-party action is pinned to a full commit"
_engine="$(grep -hA1 'repository: penwern/penwern-ci' $_wd/*.yml | grep -c 'ref: v1$')"
assert_eq "$(grep -h 'repository: penwern/penwern-ci' $_wd/*.yml | grep -c .)" "$_engine" "workflows: every caller gets the released engine (v1)"
for _v in $(grep -ohE '\b[A-Z_]+_VERSION\b' $_wd/*.yml scripts/*.sh | sort -u); do
  case "$_v" in PYTHON_VERSION) continue ;; esac  # an input of reusable-e2e, not a pin
  assert_eq "$(grep -c "^$_v=." configs/tool-versions.env)" "1" "tool-versions.env: $_v is used, so it must be pinned"
done
# With the wrapper, terraform's exit code 3 (needs formatting) does not reach the gate
assert_eq "$(grep -h 'uses: hashicorp/setup-terraform@' $_wd/*.yml | grep -c .)" "$(grep -hE '^ +terraform_wrapper: false' $_wd/*.yml | grep -c .)" "workflows: setup-terraform never wraps the binary"

# --- the interface: a renamed input, or a new required one, breaks every caller on its next run ---
_iface() {  # inputs|secrets file -> "name" or "name!" when required
  awk -v s="    $1:" '$0 == s {on=1; next} /^[^ ]/ || /^  [^ ]/ || /^    [^ ]/ {on=0}
    on && /^      [^ #]/ {n=$1; sub(":", "", n); print n}
    on && /^        required: true/ {print n "!"}' "$2" | paste -sd' ' -
}
for _w in lint test security; do
  assert_eq "$(_iface inputs $_wd/reusable-$_w.yml)" "language language! runner" "reusable-$_w: inputs"
done
for _w in lint test security e2e ansible-wiring; do
  assert_eq "$(_iface secrets $_wd/reusable-$_w.yml)" "PENWERN_CI_APP_CLIENT_ID PENWERN_CI_APP_CLIENT_ID! PENWERN_CI_APP_PRIVATE_KEY PENWERN_CI_APP_PRIVATE_KEY!" "reusable-$_w: secrets"
done
for _w in "release mode cgo apt-packages package ldflags" "e2e workspace-slug create-workspace setup-command requirements-path" "dependabot-automerge deny-dependencies"; do
  # shellcheck disable=SC2086
  set -- $_w; _have=" $(_iface inputs "$_wd/reusable-$1.yml") "; _f="$1"; shift
  for _i in "$@"; do assert_contains "$_have" " $_i " "reusable-$_f: input $_i is still there"; done
  assert_eq "$(grep -o '!' <<<"$_have")" "" "reusable-$_f: no input is required"
done

# --- the Dependabot merge job starts only for a finished, green PR run on a dependabot/ branch ---
_if="$(awk '/^    if: >-/ {p=1; next} p && /^      / {sub(/^ +/, ""); print; next} {p=0}' $_wd/reusable-dependabot-automerge.yml | paste -sd' ' -)"
assert_eq "$_if" "github.event_name == 'workflow_run' && github.event.workflow_run.event == 'pull_request' && github.event.workflow_run.conclusion == 'success' && startsWith(github.event.workflow_run.head_branch, 'dependabot/')" \
  "reusable-dependabot-automerge: job condition"

# --- the ephemeral Cells is always taken down, also after a failed or cancelled suite ---
assert_contains "$(grep -A2 'name: Tear down ephemeral Cells' $_wd/reusable-e2e.yml)" "if: always()" "reusable-e2e: teardown always runs"

# --- self-test runs this suite, and nothing hides its result ---
assert_eq "$(grep -A1 'name: Run the bash test suite' $_wd/self-test.yml | tail -1 | sed 's/^ *//')" "run: bash tests/run.sh" "self-test: runs the whole suite"
