#!/usr/bin/env bash
# Behavior tests for bin/fm-stay-awake.sh and its fm-watch.sh hook, using a fake
# caffeinate on PATH.
set -u

# shellcheck source=tests/wake-helpers.sh
. "$(dirname "${BASH_SOURCE[0]}")/wake-helpers.sh"

STAY="$ROOT/bin/fm-stay-awake.sh"
WATCH="$ROOT/bin/fm-watch.sh"
TMP_ROOT=$(fm_test_tmproot fm-stay-awake-tests)

make_env() {  # <name>
  local dir="$TMP_ROOT/$1"
  mkdir -p "$dir/state" "$dir/config" "$dir/fakebin"
  cat > "$dir/fakebin/caffeinate" <<'FAKE'
#!/usr/bin/env bash
printf 'start %s\n' "$*" >> "${FAKE_CAFFEINATE_LOG:?}"
sleep 300 &
trap 'kill "$!" 2>/dev/null; exit 0' TERM
wait
FAKE
  chmod +x "$dir/fakebin/caffeinate"
  : > "$dir/caffeinate.log"
  printf '%s\n' "$dir"
}

alive() { [ -n "$1" ] && kill -0 "$1" 2>/dev/null; }
starts() { grep -c '^start ' "$1/caffeinate.log"; }
rec_pid() { sed -n 's/^pid=//p' "$1/state/.stay-awake" 2>/dev/null; }
tick() {  # <dir> <owner-pid>
  PATH="$1/fakebin:$PATH" FAKE_CAFFEINATE_LOG="$1/caffeinate.log" \
    "$STAY" tick "$1/state" "$1/config" "$2"
}
wait_gone() {  # <pid>
  local i=0
  while [ "$i" -lt 50 ] && kill -0 "$1" 2>/dev/null; do sleep 0.1; i=$((i + 1)); done
  ! kill -0 "$1" 2>/dev/null
}
wait_for_log() {  # <dir>
  local i=0
  while [ "$i" -lt 50 ] && [ "$(starts "$1")" -lt 1 ]; do sleep 0.1; i=$((i + 1)); done
}

test_starts_once_and_releases() {
  local dir pid
  dir=$(make_env lifecycle)
  tick "$dir" $$ || fail "tick with no work failed"
  [ ! -e "$dir/state/.stay-awake" ] || fail "caffeinate held with nothing in flight"
  printf 'kind=ship\n' > "$dir/state/t1.meta"
  tick "$dir" $$; wait_for_log "$dir"
  pid=$(rec_pid "$dir")
  alive "$pid" || fail "caffeinate did not start for in-flight work"
  tick "$dir" $$; tick "$dir" $$
  [ "$(starts "$dir")" -eq 1 ] || fail "repeated ticks started more than one caffeinate"
  grep -qx "start -i -w $$" "$dir/caffeinate.log" || fail "caffeinate not tied to the owner pid"
  pass "caffeinate starts once for in-flight work and is not duplicated"
  rm -f "$dir/state/t1.meta"
  tick "$dir" $$
  wait_gone "$pid" || fail "caffeinate survived an idle fleet"
  [ ! -e "$dir/state/.stay-awake" ] || fail "record left after release"
  pass "caffeinate is released when the fleet is idle"
}

test_secondmate_and_afk() {
  local dir pid
  dir=$(make_env kinds)
  printf 'kind=secondmate\n' > "$dir/state/sm.meta"
  tick "$dir" $$
  [ ! -e "$dir/state/.stay-awake" ] || fail "an idle secondmate counted as in flight"
  : > "$dir/state/.afk"
  tick "$dir" $$; wait_for_log "$dir"
  pid=$(rec_pid "$dir")
  alive "$pid" || fail "afk record did not hold caffeinate"
  "$STAY" release "$dir/state" $$
  wait_gone "$pid" || fail "release left caffeinate running"
  pass "secondmates do not count and an afk record does"
}

test_foreign_caffeinate_untouched() {
  local dir other
  dir=$(make_env foreign)
  sleep 300 & other=$!
  printf 'pid=%s\nowner=%s\n' "$other" "$$" > "$dir/state/.stay-awake"
  "$STAY" release "$dir/state"
  kill -0 "$other" 2>/dev/null || fail "release killed a process that is not our caffeinate"
  kill "$other" 2>/dev/null; wait "$other" 2>/dev/null
  pass "release never signals a process that is not the recorded caffeinate"
}

test_toggle_off() {
  local dir
  dir=$(make_env off)
  printf 'kind=ship\n' > "$dir/state/t1.meta"
  : > "$dir/config/stay-awake-off"
  tick "$dir" $$
  [ ! -e "$dir/state/.stay-awake" ] || fail "toggle off left a record"
  [ "$(starts "$dir")" -eq 0 ] || fail "toggle off still started caffeinate"
  pass "config/stay-awake-off disables it"
}

test_watcher_hook() {
  local dir pid wpid i=0
  dir=$(make_env watcher)
  printf 'kind=ship\n' > "$dir/state/t1.meta"
  PATH="$dir/fakebin:$PATH" FAKE_CAFFEINATE_LOG="$dir/caffeinate.log" FM_HOME="$dir" \
    FM_STATE_OVERRIDE="$dir/state" FM_CONFIG_OVERRIDE="$dir/config" FM_POLL=5 FM_SIGNAL_GRACE=1 \
    FM_CHECK_INTERVAL=999999 FM_HEARTBEAT=999999 "$WATCH" > "$dir/watch.out" 2>&1 &
  wpid=$!
  while [ "$i" -lt 100 ] && [ -z "$(rec_pid "$dir")" ]; do sleep 0.1; i=$((i + 1)); done
  pid=$(rec_pid "$dir")
  alive "$pid" || { cat "$dir/watch.out" >&2; fail "watcher did not start caffeinate"; }
  pass "watcher holds caffeinate while work is in flight"
  kill -TERM "$wpid" 2>/dev/null; wait "$wpid" 2>/dev/null
  wait_gone "$pid" || fail "caffeinate leaked after watcher exit"
  [ ! -e "$dir/state/.stay-awake" ] || fail "record leaked after watcher exit"
  pass "caffeinate is cleaned up on watcher exit"
}

test_starts_once_and_releases
test_secondmate_and_afk
test_foreign_caffeinate_untouched
test_toggle_off
test_watcher_hook
