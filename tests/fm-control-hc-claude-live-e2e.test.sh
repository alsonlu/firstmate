#!/usr/bin/env bash
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tests/lib.sh
. "$ROOT/tests/lib.sh"

HC_BIN=${FM_HC_BIN:-}
[ -n "$HC_BIN" ] || HC_BIN=$(command -v herdr-core 2>/dev/null || true)
[ -n "$HC_BIN" ] || HC_BIN=$(command -v hc 2>/dev/null || true)
HC_TOOL=hc
if [ -n "$HC_BIN" ] && [ -x "$HC_BIN" ]; then
  export FM_HC_BIN=$HC_BIN
  PATH="$(dirname "$HC_BIN"):$PATH"
  HC_TOOL=$(basename "$HC_BIN")
fi
fm_live_gate opt-in FM_HC_CONTROL_LIVE "$HC_TOOL" jq claude git
export FM_HC_BIN=${FM_HC_BIN:-$HC_BIN}

# shellcheck source=tests/hc-test-safety.sh
. "$ROOT/tests/hc-test-safety.sh"
# shellcheck source=/dev/null
. "$ROOT/bin/fm-worker-account-lib.sh"

TMP_ROOT=$(fm_test_tmproot fm-control-hc-claude-live)
mkdir -p "$TMP_ROOT"
TMP_ROOT=$(cd "$TMP_ROOT" && pwd -P)
HC_TEST_SES=$("$ROOT/bin/fm-hc-lab.sh" name claudectl)

cleanup_lab() {
  local rc=$?
  trap - EXIT
  hc_test_safe_teardown "$ROOT" "$HC_TEST_SES" || rc=1
  fm_test_cleanup
  exit "$rc"
}
trap cleanup_lab EXIT

note() { printf '# %s\n' "$1"; }

CLAUDE_VERSION=$(claude --version 2>/dev/null | head -1 | tr -d '\r')
HC_VERSION=$("$HC_BIN" --version 2>/dev/null | head -1)
live_fail() {  # <message>
  fail "$1 [claude ${CLAUDE_VERSION:-unknown}, $HC_VERSION]"
}

"$ROOT/bin/fm-hc-lab.sh" provision "$HC_TEST_SES" \
  || fail "hc lab could not provision with $HC_BIN"
HC_TEST_SOCK=$("$ROOT/bin/fm-hc-lab.sh" socket "$HC_TEST_SES")
[ -n "$HC_TEST_SOCK" ] || fail "hc lab provisioned without a socket"
hc_test_refuse_if_unsafe "$HC_TEST_SES" \
  || fail "provisioned session '$HC_TEST_SES' does not satisfy the lab safety contract"

HC_LAB_DIR=$(hc_test_lab_dir)/$HC_TEST_SES
export HC_SESSION=$HC_TEST_SES FM_HC_SOCKET=$HC_TEST_SOCK
export XDG_STATE_HOME="$HC_LAB_DIR/env/xdg-state" \
  XDG_CONFIG_HOME="$HC_LAB_DIR/env/xdg-config" \
  XDG_DATA_HOME="$HC_LAB_DIR/env/xdg-data"
unset HC_TERMINAL_ID HC_TERMINAL_SOCKET HC_SCOPE HC_SOCKET

HOME_DIR=$TMP_ROOT/home
mkdir -p "$HOME_DIR/state" "$HOME_DIR/data/hclive"
printf '%s\n' '# Task' "## Captain's intent" \
  'Reply with the single word READY and then wait. Do not run commands or change any file.' '' \
  '## Firstmate spec' 'Nothing else is in scope.' > "$HOME_DIR/data/hclive/brief.md"
export FM_HOME=$HOME_DIR

PROJ="$TMP_ROOT/proj"
WT="$TMP_ROOT/wt"
mkdir -p "$PROJ"
git -C "$PROJ" init -q
printf '# proj\n' > "$PROJ/README.md"
git -C "$PROJ" add README.md
git -C "$PROJ" -c user.name='Firstmate Tests' -c user.email='tests@example.invalid' commit -qm initial
git -C "$PROJ" worktree add --quiet -b hclive "$WT"

PROVIDER_ENV=$TMP_ROOT/provider.env
( umask 077; : > "$PROVIDER_ENV" )
for name in $FM_WORKER_ACCOUNT_CLAUDE_SHED AWS_PROFILE AWS_REGION AWS_DEFAULT_REGION \
  ANTHROPIC_DEFAULT_OPUS_MODEL ANTHROPIC_DEFAULT_SONNET_MODEL ANTHROPIC_DEFAULT_HAIKU_MODEL; do
  [ -n "${!name+x}" ] || continue
  printf 'export %s=%q\n' "$name" "${!name}" >> "$PROVIDER_ENV"
done

# shellcheck source=/dev/null
. "$ROOT/bin/fm-backend.sh"
fm_backend_source hc || fail "could not source the hc adapter"

SES=$(fm_backend_hc_container_ensure) || fail "container_ensure failed"
ADDR=$(fm_backend_hc_create_task "$SES" fm-hclive "$WT") || fail "create_task failed"
T="$SES:$ADDR"
{
  echo "window=$T"
  echo "endpoint_task_id=hclive"
  echo "worktree=$WT"
  echo "project=$PROJ"
  echo "harness=claude"
  echo "kind=ship"
  echo "mode=no-mistakes"
  echo "yolo=off"
  echo "model=default"
  echo "effort=default"
  echo "backend=hc"
  echo "hc_session=$SES"
  echo "hc_terminal=$ADDR"
} > "$HOME_DIR/state/hclive.meta"

wait_for() {  # <seconds> <cmd...>
  local tries=$(( $1 * 5 ))
  shift
  while [ "$tries" -gt 0 ]; do
    "$@" && return 0
    tries=$((tries - 1))
    sleep 0.2
  done
  return 1
}
state_is() { [ "$(fm_backend_agent_state hc "$T")" = "$1" ]; }
idle_with_empty_composer() {
  [ "$(fm_backend_busy_state hc "$T")" = idle ] \
    && [ "$(fm_backend_composer_state hc "$T" fm-hclive)" = empty ]
}
screen_tail() { fm_backend_hc_visible_capture "$T" fm-hclive | grep -v '^[[:space:]]*$' | tail -8; }

run_control() {
  env FM_CONTROL_POLL=0.5 FM_CONTROL_EXIT_WAIT=60 FM_CONTROL_LAUNCH_WAIT=120 \
    "$ROOT/bin/fm-control.sh" "$@" 2>&1
}

wait_for 10 state_is dead || live_fail "a fresh task shell reads '$(fm_backend_agent_state hc "$T")', not dead"
printf -v PROVIDER_ENV_Q '%q' "$PROVIDER_ENV"
fm_backend_hc_send_text_line "$T" ". $PROVIDER_ENV_Q" fm-hclive || fail "could not load the provider selection"

relaunch_and_settle() {  # <note> [answered]
  local out
  out=$(run_control hclive relaunch --harness claude --model haiku --note "$1") \
    || live_fail "relaunch failed: $out"$'\n'"$(screen_tail)"
  note "$out"
  state_is alive || live_fail "the relaunched Claude does not read alive"
  wait_for 120 idle_with_empty_composer \
    || live_fail "Claude never settled idle with an empty composer: busy=$(fm_backend_busy_state hc "$T") composer=$(fm_backend_composer_state hc "$T" fm-hclive)"$'\n'"$(screen_tail)"
  [ -z "${2:-}" ] || fm_backend_capture hc "$T" 200 fm-hclive | grep -q 'READY' \
    || live_fail "Claude settled without answering its instructions; is it signed in?"$'\n'"$(screen_tail)"
}

relaunch_and_settle "live relaunch from an agent-free shell" answered
pass "hc live: relaunch launched a real Claude into the task shell"

OUT=$(run_control hclive interrupt) || live_fail "interrupt failed: $OUT"
assert_contains "$OUT" "interrupt-delivered hclive harness=claude backend=hc verified=agent-alive" \
  "interrupt must prove the agent survived it"
note "$OUT"
wait_for 30 idle_with_empty_composer || live_fail "Claude did not return to an empty composer after the interrupt"$'\n'"$(screen_tail)"
pass "hc live: interrupt reached a real Claude and it stayed alive"

OUT=$(run_control hclive exit) || live_fail "exit failed: $OUT"$'\n'"$(screen_tail)"
assert_contains "$OUT" "stopped hclive" "exit must report the agent stopped"
note "$OUT"
state_is dead || live_fail "the terminal does not read dead after exit"
fm_backend_target_exists hc "$T" fm-hclive || fail "exit must keep the terminal"
pass "hc live: exit stopped a real Claude and kept its terminal"

relaunch_and_settle "live relaunch after exit"
OUT=$(run_control hclive relaunch --harness claude --model haiku --note "live relaunch over a running agent") \
  || live_fail "relaunch over a live Claude failed: $OUT"$'\n'"$(screen_tail)"
note "$OUT"
state_is alive || live_fail "the replacement Claude does not read alive"
assert_equals "$(sed -n 's/^window=//p' "$HOME_DIR/state/hclive.meta" | tail -1)" "$T" \
  "every relaunch must reuse the recorded terminal"
pass "hc live: relaunch replaced a running Claude in the same terminal"

wait_for 120 idle_with_empty_composer || live_fail "the replacement never settled"$'\n'"$(screen_tail)"
OUT=$(run_control hclive exit) || live_fail "the final exit failed: $OUT"
note "$OUT"
fm_backend_kill hc "$T" fm-hclive || fail "could not close the task terminal"
echo FM_TEST_COMPLETE
