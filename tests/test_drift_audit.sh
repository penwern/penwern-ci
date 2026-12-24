# shellcheck shell=bash
# config-drift-audit.yml: the weekly audit step, run as CI runs it, against a fake fleet of one repo
# per shape. `gh repo clone` is a stub that copies a folder; a repo with no folder cannot be cloned.
_da="$(mktmp)"; mkdir "$_da/work"
ln -s "$PWD/scripts" "$PWD/configs" "$_da/work/"
step_script config-drift-audit.yml "Audit each registered repo" > "$_da/step.sh"
# shellcheck disable=SC2016
stub "$_da/bin" gh '[ "$1 $2 $5 $6 $7 $8" = "repo clone -- --depth 1 -q" ] || exit 64
cp -r "$FLEET/${3#penwern/}/." "$4/" 2>/dev/null'

_ruff="$(sed -n 's/^RUFF_VERSION=//p' configs/tool-versions.env)"
_da_reset() {
  local _r; _fl="$(mktmp)"
  mkdir -p "$_fl"/{au-go,au-py,au-vani,au-next,au-role/meta,au-deploy,au-tf}
  # Rules a repo adds below the canonical block are its own
  for _r in "$_fl"/*/; do { cat configs/gitattributes; echo 'docs/ export-ignore'; } > "$_r/.gitattributes"; done
  cp configs/golangci.yml "$_fl/au-go/.golangci.yml"
  { printf '[project]\nname = "x"\n\n[dependency-groups]\ndev = [\n    "ruff==%s",\n]\n\n' "$_ruff"
    sed -n '/^\[tool\.ruff/,$p' configs/ruff.pyproject-fragment.toml
    printf '\n[tool.pytest.ini_options]\naddopts = "-q"\n'; } > "$_fl/au-py/pyproject.toml"
  cp configs/eslint.vanilla.mjs "$_fl/au-vani/eslint.config.mjs"; cp configs/prettierrc.json "$_fl/au-vani/.prettierrc.json"
  cp configs/eslint.next.mjs "$_fl/au-next/eslint.config.mjs"; cp configs/prettierrc.json "$_fl/au-next/.prettierrc.json"
  : > "$_fl/au-role/meta/main.yml"; cp configs/ansible-lint.role.yml "$_fl/au-role/.ansible-lint"
  cp configs/ansible-lint.yml "$_fl/au-deploy/.ansible-lint"; cp configs/yamllint.yml "$_fl/au-deploy/.yamllint"
  # No newline after the last row: it must be audited all the same
  printf '# repo\tlanguage\tmode\nau-go\tgo\tgate\nau-py\tpython\tgate\nau-vani\tjs-vanilla\tgate\nau-next\tjs-next\tgate\nau-role\tansible\tgate\nau-deploy\tansible\tgate\nau-tf\tterraform\tgate' > "$_da/work/registry.tsv"
}
_da_run() { ( cd "$_da/work" && PATH="$_da/bin:$PATH" FLEET="$_fl" bash -e "$_da/step.sh" > "$_da/out" 2>&1; echo $? ); }
_da_drift() {  # repo message
  assert_eq "$(_da_run)" "1" "drift audit: $2 fails the audit"
  assert_eq "$(grep '^::error::' "$_da/out" | grep -oE 'au-[a-z]+' | sort -u)" "$1" "drift audit: $2 is reported against $1 alone"
}

_da_reset
assert_eq "$(_da_run)" "0" "drift audit: a fleet in sync passes ($(grep '^::error::' "$_da/out"))"
assert_eq "$(grep -c 'config in sync' "$_da/out")" "7" "drift audit: every registered repo is audited, the last row too"

for _r in au-go au-tf; do
  _da_reset; sed -i 's/^\* text=auto.*/* text=auto/' "$_fl/$_r/.gitattributes"; _da_drift $_r "an edited .gitattributes block ($_r)"
done
_da_reset; rm "${_fl:?}/au-py/.gitattributes"; _da_drift au-py "a missing .gitattributes"
_da_reset; echo '# mine' >> "$_fl/au-go/.golangci.yml"; _da_drift au-go "an edited .golangci.yml"
_da_reset; rm "${_fl:?}/au-go/.golangci.yml"; _da_drift au-go "a missing .golangci.yml"
_da_reset; sed -i 's/^line-length = .*/line-length = 1/' "$_fl/au-py/pyproject.toml"; _da_drift au-py "an edited ruff block"
_da_reset; rm "${_fl:?}/au-py/pyproject.toml"; _da_drift au-py "a missing pyproject.toml"
for _f in eslint.config.mjs .prettierrc.json; do
  for _r in au-vani au-next; do
    _da_reset; echo ' ' >> "$_fl/$_r/$_f"; _da_drift $_r "an edited $_f ($_r)"
    _da_reset; rm "${_fl:?}/$_r/$_f"; _da_drift $_r "a missing $_f ($_r)"
  done
done
_da_reset; cp configs/ansible-lint.yml "$_fl/au-role/.ansible-lint"; _da_drift au-role "a role with the deployment profile"
_da_reset; cp configs/ansible-lint.role.yml "$_fl/au-deploy/.ansible-lint"; _da_drift au-deploy "a deployment repo with the role profile"
_da_reset; rm "${_fl:?}/au-role/.ansible-lint"; _da_drift au-role "a missing .ansible-lint"
_da_reset; echo '# mine' >> "$_fl/au-deploy/.yamllint"; _da_drift au-deploy "an edited .yamllint"

# The ruff pin: CI's patch or a newer one of the same minor
_da_pin() { _da_reset; sed -i "s/\"ruff==.*\"/\"$1\"/" "$_fl/au-py/pyproject.toml"; }
_da_pin "ruff==${_ruff%.*}.99"; assert_eq "$(_da_run)" "0" "drift audit: a newer ruff patch passes"
_da_pin "ruff==0.1.99"; _da_drift au-py "a ruff pin of another minor"
_da_pin "ruff>=${_ruff}"; _da_drift au-py "a loose ruff pin"
if [ "${_ruff##*.}" -gt 0 ]; then _da_pin "ruff==${_ruff%.*}.0"; _da_drift au-py "an older ruff patch"; fi

# A repo that cannot be read is not a repo in sync
_da_reset; mv "$_fl/au-vani" "$_fl/gone"; _da_drift au-vani "a repo that cannot be cloned"
assert_contains "$(cat "$_da/out")" "UNAUDITED" "drift audit: and says it was not audited"
_fl="$(mktmp)"
assert_eq "$(_da_run)" "2" "drift audit: when nothing can be cloned the audit is void"
