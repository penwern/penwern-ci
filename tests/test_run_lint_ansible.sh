# shellcheck shell=bash
# run-lint.sh ansible arm — shape/dispatch tests plus runtime smoke tests
# against fixtures when ansible-lint is locally installed.

# bad language -> exit 2 (catches the unsupported-language fallback)
bash scripts/run-lint.sh ansible-bad-lang /tmp >/tmp/rlans_bad.out 2>&1; ec=$?
assert_exit "$ec" 2 "run-lint ansible: unsupported language exits 2"

# ansible: missing repo-root -> exit 2 (caught before ansible-lint invocation)
bash scripts/run-lint.sh ansible fixtures/ansible-does-not-exist >/tmp/rlans_noroot.out 2>&1; ec=$?
assert_exit "$ec" 2 "run-lint ansible: missing repo-root exits 2"

# ansible-lint not on PATH -> exit 2
# We simulate absence by constructing a PATH that excludes ansible-lint's real location.
# The run-lint.sh ansible arm guards with: command -v ansible-lint || die "..." 2
# If ansible-lint is not installed locally, this test exercises the guard directly.
# If it is installed, we strip its parent directory from PATH to expose the guard.
_ans_root="$(mktmp)"
cp fixtures/ansible-clean/.ansible-lint "$_ans_root/.ansible-lint"
cp fixtures/ansible-clean/.yamllint     "$_ans_root/.yamllint"
mkdir -p "$_ans_root/tasks"
cp fixtures/ansible-clean/tasks/main.yml "$_ans_root/tasks/main.yml"
_ansible_bin_dir="$(dirname "$(command -v ansible-lint 2>/dev/null || echo /nonexistent/ansible-lint)")"
_stripped_path="$(printf '%s' "$PATH" | tr ':' '\n' | grep -v "^${_ansible_bin_dir}$" | tr '\n' ':' | sed 's/:$//')"
PATH="$_stripped_path" bash scripts/run-lint.sh ansible "$_ans_root" >/tmp/rlans_nopath.out 2>&1; ec=$?
assert_exit "$ec" 2 "run-lint ansible: ansible-lint not on PATH exits 2"
assert_contains "$(cat /tmp/rlans_nopath.out)" "ansible-lint" "run-lint ansible: not-on-PATH message mentions ansible-lint"

# Both tools gate, each with its own exit codes. The stubs accept only the calls the gate should make.
_ans_repo="$(mktmp)"; git -C "$_ans_repo" init -q; mkdir "$_ans_repo/tasks"
printf 'a: 1\n' | tee "$_ans_repo/top.yml" "$_ans_repo/tasks/main.yaml" > "$_ans_repo/untracked.yml"
git -C "$_ans_repo" add top.yml tasks
_ans_bin="$(mktmp)"
# shellcheck disable=SC2016
stub "$_ans_bin" yamllint 'echo "yamllint $*"; exit "${YL_RC:-0}"'
# shellcheck disable=SC2016
stub "$_ans_bin" ansible-lint '[ "$*" = . ] && [ -f top.yml ] && [ -s "$ANSIBLE_VAULT_PASSWORD_FILE" ] && exit "${AL_RC:-0}"; exit 64'
_ansrun() { PATH="$_ans_bin:$PATH" bash scripts/run-lint.sh ansible "$_ans_repo" >/tmp/rlans_rc.out 2>&1; echo $?; }
assert_eq "$(_ansrun)" "0" "run-lint ansible: both tools clean -> 0"
assert_contains "$(cat /tmp/rlans_rc.out)" "yamllint -c $PWD/configs/yamllint.yml tasks/main.yaml top.yml" \
  "run-lint ansible: yamllint gets the canonical config and every tracked .yml and .yaml"
assert_eq "$(YL_RC=1 _ansrun)" "1" "run-lint ansible: yamllint errors alone fail the gate"
assert_eq "$(AL_RC=2 _ansrun)" "1" "run-lint ansible: ansible-lint violations alone fail the gate"
for _rc in 1 3 4 127; do
  assert_eq "$(AL_RC=$_rc _ansrun)" "2" "run-lint ansible: ansible-lint exit $_rc is a crash, not a verdict -> infra 2"
done
_ans_path="$(tools_dir git xargs mktemp rm)"; cp "$_ans_bin/ansible-lint" "$_ans_path/"
PATH="$_ans_path" bash scripts/run-lint.sh ansible "$_ans_repo" >/tmp/rlans_noyl.out 2>&1; ec=$?
assert_exit "$ec" 2 "run-lint ansible: yamllint not on PATH exits 2"
assert_contains "$(cat /tmp/rlans_noyl.out)" "yamllint not on PATH" "run-lint ansible: names the missing yamllint"

if command -v yamllint >/dev/null 2>&1; then
  # The real yamllint with the canonical config: trailing spaces are an error, not a warning
  _ans_al="$(mktmp)"; cp "$_ans_bin/ansible-lint" "$_ans_al/"
  printf -- '---\na: 1   \n' > "$_ans_repo/top.yml"
  PATH="$_ans_al:$PATH" bash scripts/run-lint.sh ansible "$_ans_repo" >/tmp/rlans_ylreal.out 2>&1; ec=$?
  assert_exit "$ec" 1 "run-lint ansible: the canonical yamllint config fails trailing spaces"
fi

# Runtime smoke tests — only when ansible-lint is locally installed (skip otherwise)
if command -v ansible-lint >/dev/null 2>&1; then
  # Vault fixture: playbook references a vault-encrypted host_vars file. Without the
  # dummy ANSIBLE_VAULT_PASSWORD_FILE stub in run-lint.sh, ansible-lint exits 2 (infra)
  # complaining about missing vault credentials. With the stub, the encrypted content
  # is treated as opaque-but-syntactically-valid and the lint passes.
  PENWERN_CI_ROOT="$PWD" bash scripts/run-lint.sh ansible fixtures/ansible-vault-clean >/tmp/rlans_vault.out 2>&1; ec=$?
  assert_exit "$ec" 0 "run-lint ansible: vault-encrypted host_vars do not crash the lint (stub provides dummy vault password)"

  # Clean fixture: no yamllint or ansible-lint findings -> exit 0.
  PENWERN_CI_ROOT="$PWD" bash scripts/run-lint.sh ansible fixtures/ansible-clean >/tmp/rlans_clean.out 2>&1; ec=$?
  assert_exit "$ec" 0 "run-lint ansible: clean fixture passes"

  # Dirty fixture (`- command: ls`): ansible-lint violations, yamllint-clean. ansible-lint is
  # ENFORCED, so this must fail the gate (exit 1), not pass as it would under advisory mode.
  PENWERN_CI_ROOT="$PWD" bash scripts/run-lint.sh ansible fixtures/ansible-dirty >/tmp/rlans_dirty.out 2>&1; ec=$?
  assert_exit "$ec" 1 "run-lint ansible: ansible-lint findings fail the gate (enforced, not advisory)"
fi
