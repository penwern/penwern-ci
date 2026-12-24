# shellcheck shell=bash
# The bootstrap talks to the ephemeral Cells with `curl -k` and carries a minted
# admin PAT on every request. That is safe only against a throwaway loopback
# container, so the script enforces the loopback boundary instead of documenting
# it. The first cases cover that guard, the rest the bring-up itself.
_bc_compose="$(mktmp)/compose.yaml"
: > "$_bc_compose"
# Stubs from here on, so nothing reaches a real docker or a real server. Each accepts only the calls
# bootstrap-cells.sh should make; curl also logs method and path, and refuses a request without the PAT.
_bcd="$(mktmp)"; _bc_pat="pat-0123456789"
stub "$_bcd/bin" sleep ':'
# shellcheck disable=SC2016
stub "$_bcd/bin" docker '
[ "$1 $2 $3" = "compose -f $COMPOSE_FILE" ] || exit 64; shift 3
case "$*" in
  "ps cells --format {{.Health}}") echo "$FAKE_HEALTH" ;;
  "exec -T cells cells admin user token -u admin -e 2h -q") echo "$FAKE_PAT" ;;
  "logs cells") echo "the cells log" ;;
  *) echo "unexpected docker $*" >&2; exit 64 ;;
esac'
# Answers from FAKE_POST and FAKE_PUT: space-separated HTTP codes, one per call, the last one repeating.
# shellcheck disable=SC2016
stub "$_bcd/bin" curl '
case " $* " in *" Authorization: Bearer pat-0123456789 "*) ;; *) echo 401; exit ;; esac
while [ $# -gt 0 ]; do case "$1" in -X) m="$2" ;; https://*) u="$1" ;; esac; shift; done
echo "$m $u" >> "$BC_LOG"
case "$m" in POST) set -- $FAKE_POST ;; PUT) set -- $FAKE_PUT ;; *) exit 64 ;; esac
n="$(grep -c "^$m " "$BC_LOG")"; [ "$n" -gt $# ] && n=$#
printf "%s" "${!n}"'
_bc() { FAKE_HEALTH="" PATH="$_bcd/bin:$PATH" COMPOSE_FILE="$_bc_compose" CURATE_BASE_URL="$1" HEALTH_RETRIES=1 \
          bash scripts/bootstrap-cells.sh 2>&1; }

out="$(_bc https://cells.example.com)"; ec=$?
assert_exit "$ec" 2 "bootstrap: remote host refused (exit 2)"
assert_contains "$out" "refusing to bootstrap against" "bootstrap: refusal names the rejected target"

# A host that merely starts with the loopback name must not pass: the guard has to
# anchor on the authority ending, not on a prefix.
out="$(_bc https://localhost.example.com:8080)"; ec=$?
assert_exit "$ec" 2 "bootstrap: loopback-lookalike host refused (exit 2)"

out="$(_bc http://localhost:8080)"; ec=$?
assert_exit "$ec" 2 "bootstrap: plaintext loopback refused (exit 2)"

# Accepted forms get past the guard and fail later, at the health wait, which is
# what proves the guard let them through rather than short-circuiting.
for _u in https://localhost:8080 https://127.0.0.1:8080 "https://[::1]:8080"; do
  out="$(_bc "$_u")"
  assert_contains "$out" "waiting for 'cells' healthcheck" "bootstrap: loopback form '$_u' accepted by the guard"
done

# --- the bring-up: each step that does not come good must stop the job with exit 2 ---
_bcrun() {  # VAR=value ... -> exit code; stdout in $_bcd/out, stderr in $_bcd/err, requests in $_bcd/log
  : > "$_bcd/log"; : > "$_bcd/gh"
  env PATH="$_bcd/bin:$PATH" COMPOSE_FILE="$_bc_compose" BC_LOG="$_bcd/log" GITHUB_OUTPUT="$_bcd/gh" HEALTH_RETRIES=3 API_RETRIES=3 \
    FAKE_HEALTH=healthy FAKE_PAT="$_bc_pat" FAKE_POST=200 FAKE_PUT=200 "$@" bash scripts/bootstrap-cells.sh > "$_bcd/out" 2> "$_bcd/err"
  echo $?
}
_bc_url=https://localhost:48761

assert_eq "$(_bcrun)" "0" "bootstrap: healthy Cells exits 0"
assert_eq "$(cat "$_bcd/gh")" "token=$_bc_pat"$'\n'"base_url=$_bc_url" "bootstrap: hands the token and URL to the next step"
assert_eq "$(cat "$_bcd/log")" "POST $_bc_url/a/workspace"$'\n'"PUT $_bc_url/a/workspace/quarantine" "bootstrap: waits for the workspace service, then creates the workspace"
# The mask only covers what is printed after it
assert_eq "$(grep -m1 -F "$_bc_pat" "$_bcd/out")" "::add-mask::$_bc_pat" "bootstrap: the token is masked before it is first printed"
assert_eq "$(grep -cF "$_bc_pat" "$_bcd/err")" "0" "bootstrap: the token is not in the log messages"

assert_eq "$(_bcrun FAKE_HEALTH=starting)" "2" "bootstrap: Cells still starting when the wait ends exits 2"
assert_contains "$(cat "$_bcd/err")" "the cells log" "bootstrap: and prints the Cells log"
assert_eq "$(cat "$_bcd/log" "$_bcd/gh")" "" "bootstrap: and makes no request and hands over no token"
assert_eq "$(_bcrun FAKE_HEALTH=)" "2" "bootstrap: no health at all exits 2"

assert_eq "$(_bcrun FAKE_PAT=)" "2" "bootstrap: an empty token exits 2"
assert_contains "$(cat "$_bcd/err")" "failed to mint PAT" "bootstrap: and says the token is what failed"
assert_eq "$(_bcrun FAKE_POST=500)" "2" "bootstrap: a workspace service that never answers 200 exits 2"
assert_eq "$(grep -c '^PUT' "$_bcd/log")" "0" "bootstrap: and nothing is written to it"
assert_eq "$(_bcrun FAKE_POST='500 503 200')" "0" "bootstrap: a slow workspace service is waited for"
assert_eq "$(_bcrun FAKE_PUT='500 200')" "0" "bootstrap: a 5xx on workspace creation is retried"
assert_eq "$(_bcrun FAKE_PUT=500)" "2" "bootstrap: a workspace that is never created exits 2"
assert_eq "$(_bcrun FAKE_PUT=403)" "2" "bootstrap: a refused workspace exits 2"
assert_eq "$(cat "$_bcd/gh")" "" "bootstrap: and hands over no token"

assert_eq "$(_bcrun CREATE_WORKSPACE=false FAKE_PUT=500)" "0" "bootstrap: CREATE_WORKSPACE=false exits 0"
assert_eq "$(grep -c '^PUT' "$_bcd/log")" "0" "bootstrap: CREATE_WORKSPACE=false writes no workspace"

# The admin password in install-conf.yml is public, so nothing may listen beyond loopback
_ports="$(awk '/^    ports:/ {p=1; next} /^ *(#|$)/ {next} p && /^      - / {print $2} p && !/^      / {p=0}' ci/ephemeral-cells/docker-compose.yaml)"
assert_eq "$_ports" '"127.0.0.1:48761:48761"' "ephemeral Cells: the only published port is on loopback"
assert_eq "$(grep -cE 'network_mode|^ *ports: *[^ ]' ci/ephemeral-cells/docker-compose.yaml)" "0" "ephemeral Cells: no host networking or inline ports"
