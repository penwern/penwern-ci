# shellcheck shell=bash
# reusable-release.yml: the build steps, run as CI runs them, in a throwaway repo tagged v1.2.3
# whose branch has since moved on.
_rl="$(mktmp)"
_rlgit() { git -C "$_rl" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false -c tag.gpgsign=false "$@"; }
git -C "$_rl" init -q
printf 'module demo\n\ngo 1.21\n' > "$_rl/go.mod"
printf 'package main\n\nvar version = "none"\n\nfunc main() { println("demo", version) }\n' > "$_rl/main.go"
_rlgit add -A; _rlgit commit -qm one; _rlgit tag v1.2.3
echo later > "$_rl/later.txt"; _rlgit add -A; _rlgit commit -qm two

step_script reusable-release.yml "Build source tarball" > "$_rl/.git/source.sh"
( cd "$_rl" && REPO=demo REF=v1.2.3 bash -e .git/source.sh ) >/tmp/rl_src.out 2>&1; ec=$?
assert_exit "$ec" 0 "release source: builds"
assert_eq "$(ls "$_rl/dist" | paste -sd' ' -)" "demo-1.2.3.tar.gz demo-1.2.3.tar.gz.sha256" "release source: files are named after the tag, without the v"
assert_eq "$(tar -tzf "$_rl/dist/demo-1.2.3.tar.gz" | LC_ALL=C sort | paste -sd' ' -)" "demo-1.2.3/ demo-1.2.3/go.mod demo-1.2.3/main.go" "release source: holds the tagged commit, not the branch"
assert_eq "$( cd "$_rl/dist" && sha256sum -c --quiet demo-1.2.3.tar.gz.sha256 2>&1; echo $?)" "0" "release source: the checksum matches"
( cd "$_rl" && REPO=demo REF=v9.9.9 bash -e .git/source.sh ) >/dev/null 2>&1; ec=$?
assert_eq "$([ "$ec" -ne 0 ] && echo failed)" "failed" "release source: a tag that does not exist fails"

step_script reusable-release.yml "Build binary" > "$_rl/.git/binary.sh"
_rlbin() { ( cd "$_rl" && REPO=demo GOOS=linux GOARCH=amd64 CGO_ENABLED=0 PACKAGE=. LDFLAGS="$1" bash -e .git/binary.sh ) >/tmp/rl_bin.out 2>&1; }
_rlgit checkout -q v1.2.3; mv "$_rl/dist" "$_rl/.git/dist-source"
_rlbin "-X main.version=v1.2.3"; ec=$?
assert_exit "$ec" 0 "release binary: builds ($(tail -1 /tmp/rl_bin.out))"
assert_eq "$(ls "$_rl/dist" | paste -sd' ' -)" "demo-linux-amd64.tar.gz demo-linux-amd64.tar.gz.sha256" "release binary: only the tarball and its checksum are left to upload"
_rlout="$(mktmp)"; tar -xzf "$_rl/dist/demo-linux-amd64.tar.gz" -C "$_rlout"
assert_eq "$("$_rlout/demo" 2>&1)" "demo v1.2.3" "release binary: carries the version the caller stamps"
assert_eq "$( cd "$_rl/dist" && sha256sum -c --quiet demo-linux-amd64.tar.gz.sha256 2>&1; echo $?)" "0" "release binary: the checksum matches"
echo 'func broken() { x }' >> "$_rl/main.go"
_rlbin ""; ec=$?
assert_eq "$([ "$ec" -ne 0 ] && echo failed)" "failed" "release binary: a build error fails the step"

# A pre-release tag must not become the latest release
assert_eq "$(sed -n 's/^ *prerelease: //p' .github/workflows/reusable-release.yml)" \
  "\${{ contains(github.ref_name, '-pre') || contains(github.ref_name, '-alpha') || contains(github.ref_name, '-beta') || contains(github.ref_name, '-rc') }}" \
  "release: a -pre, -alpha, -beta or -rc tag is a pre-release"
