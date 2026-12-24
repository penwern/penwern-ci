# shellcheck shell=bash
good="$(mktmp)"; cp configs/golangci.yml "$good/.golangci.yml"
bash scripts/check-drift.sh curate-preservation-core "$good" >/tmp/cd1.out 2>&1; ec=$?
assert_exit "$ec" 0 "drift: matching config exits 0"

bad="$(mktmp)"; cp configs/golangci.yml "$bad/.golangci.yml"; echo "extra: 1" >> "$bad/.golangci.yml"
bash scripts/check-drift.sh curate-preservation-core "$bad" >/tmp/cd2.out 2>&1; ec=$?
assert_exit "$ec" 1 "drift: divergent config exits 1"
assert_contains "$(cat /tmp/cd2.out)" "DRIFT" "drift: reports DRIFT"

missing="$(mktmp)"
bash scripts/check-drift.sh curate-preservation-core "$missing" >/tmp/cd3.out 2>&1; ec=$?
assert_exit "$ec" 1 "drift: absent config counts as drift"
# check-drift only ever looks: the repo it reports on is left alone
assert_eq "$(ls -A "$missing")" "" "drift: does not write the absent config"
assert_eq "$(tail -1 "$bad/.golangci.yml")" "extra: 1" "drift: does not repair the divergent config"
bash scripts/check-drift.sh not-registered "$good" >/dev/null 2>&1; ec=$?
assert_exit "$ec" 3 "drift: unregistered repo exits 3"
