#!/usr/bin/env bash
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tests/lib.sh
. "$ROOT/tests/lib.sh"

HC_BIN=${FM_HC_BIN:-}
[ -n "$HC_BIN" ] || HC_BIN=$(command -v herdr-core 2>/dev/null || true)
[ -n "$HC_BIN" ] || HC_BIN=$(command -v hc 2>/dev/null || true)
if [ -z "$HC_BIN" ] || [ ! -x "$HC_BIN" ]; then
  echo "skip: hc not found (install via bin/fm-install-hc.sh or set FM_HC_BIN)"
  exit 0
fi
command -v jq >/dev/null 2>&1 || { echo "skip: jq not found (required by the hc adapter)"; exit 0; }
CC_BIN=$(command -v cc 2>/dev/null || command -v gcc 2>/dev/null || true)
[ -n "$CC_BIN" ] || { echo "skip: no C compiler to build the fake harness"; exit 0; }
export FM_HC_BIN=$HC_BIN

# shellcheck source=tests/hc-test-safety.sh
. "$ROOT/tests/hc-test-safety.sh"

TMP_ROOT=$(fm_test_tmproot fm-control-hc-smoke)
mkdir -p "$TMP_ROOT"
TMP_ROOT=$(cd "$TMP_ROOT" && pwd -P)

HC_TEST_SES=$("$ROOT/bin/fm-hc-lab.sh" name control)

cleanup_lab() {
  local rc=$?
  trap - EXIT
  hc_test_safe_teardown "$ROOT" "$HC_TEST_SES" || rc=1
  fm_test_cleanup
  exit "$rc"
}
trap cleanup_lab EXIT

mkdir -p "$TMP_ROOT/agentbin/claude"
{
  printf '%s\n' '#include <stdio.h>' '#include <string.h>' '#include <termios.h>' '#include <unistd.h>'
  cat <<'C'
int main(void) {
  struct termios t;
  char line[4096];
  if (tcgetattr(0, &t) == 0) { t.c_lflag &= ~ECHO; tcsetattr(0, TCSANOW, &t); }
  for (;;) {
    printf("\n────────────────────────────────────────\n❯ \n────────────────────────────────────────\n");
    fflush(stdout);
    if (!fgets(line, sizeof line, stdin) || strstr(line, "/exit")) break;
  }
  if (tcgetattr(0, &t) == 0) { t.c_lflag |= ECHO; tcsetattr(0, TCSANOW, &t); }
  return 0;
}
C
} > "$TMP_ROOT/fake-claude.c"
"$CC_BIN" -o "$TMP_ROOT/agentbin/claude/claude" "$TMP_ROOT/fake-claude.c" \
  || { echo "skip: the C compiler could not build the fake harness"; exit 0; }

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
USER_HOME=$TMP_ROOT/user-home
mkdir -p "$HOME_DIR/state" "$HOME_DIR/data/hcsmoke" "$USER_HOME"
printf '%s\n' '# Task' "## Captain's intent" 'Exercise hc lifecycle control safely.' '' \
  '## Firstmate spec' 'Keep the isolated endpoint and worktree intact.' > "$HOME_DIR/data/hcsmoke/brief.md"
export FM_HOME=$HOME_DIR

PROJ="$TMP_ROOT/proj"
WT="$TMP_ROOT/wt"
mkdir -p "$PROJ"
git -C "$PROJ" init -q
printf '# proj\n' > "$PROJ/README.md"
git -C "$PROJ" add README.md
git -C "$PROJ" -c user.name='Firstmate Tests' -c user.email='tests@example.invalid' commit -qm initial
git -C "$PROJ" worktree add --quiet -b hcsmoke "$WT"
WT_REAL=$(cd "$WT" && pwd -P)

# shellcheck source=/dev/null
. "$ROOT/bin/fm-backend.sh"
fm_backend_source hc || fail "could not source the hc adapter"

SES=$(fm_backend_hc_container_ensure) || fail "container_ensure failed"
ADDR=$(fm_backend_hc_create_task "$SES" fm-hcsmoke "$WT") || fail "create_task failed"
T="$SES:$ADDR"
{
  echo "window=$T"
  echo "endpoint_task_id=hcsmoke"
  echo "worktree=$WT"
  echo "project=$PROJ"
  echo "harness=claude"
  echo "kind=ship"
  echo "mode=no-mistakes"
  echo "yolo=off"
  echo "model=default"
  echo "effort=default"
  echo "backend=hc"
  echo "backend_detect=app-terminal"
  echo "hc_session=$SES"
  echo "hc_terminal=$ADDR"
} > "$HOME_DIR/state/hcsmoke.meta"

HC_VERSION=$("$HC_BIN" --version 2>/dev/null | head -1)
version_fail() {  # <message>
  fail "$1 [$HC_VERSION]"
}

wait_state() {  # <expected> <seconds>
  local tries=$(( $2 * 10 ))
  while [ "$tries" -gt 0 ]; do
    [ "$(fm_backend_agent_state hc "$T")" != "$1" ] || return 0
    tries=$((tries - 1))
    sleep 0.1
  done
  return 1
}

run_control() {
  env HOME="$USER_HOME" CLAUDE_CONFIG_DIR='' FM_SPAWN_NO_GUARD=1 \
    FM_CONTROL_POLL=0.2 FM_CONTROL_EXIT_WAIT=15 FM_CONTROL_LAUNCH_WAIT=30 \
    "$ROOT/bin/fm-control.sh" "$@" 2>&1
}

meta_value() {  # <key>
  sed -n "s/^$1=//p" "$HOME_DIR/state/hcsmoke.meta" | tail -1
}

wait_state dead 10 || version_fail "a fresh task shell reads '$(fm_backend_agent_state hc "$T")', not 'dead'"
OUT=$(run_control hcsmoke exit) || fail "exit on an agent-free hc shell should be idempotent success: $OUT"
assert_contains "$OUT" "already-stopped hcsmoke" "an agent-free hc shell reports already-stopped"
pass "real hc: exit on a shell with no agent is idempotent success"

printf -v AGENTBIN_Q '%q' "$TMP_ROOT/agentbin/claude"
fm_backend_hc_send_text_line "$T" "export PATH=$AGENTBIN_Q:\$PATH" fm-hcsmoke \
  || fail "could not put the fake harness on the terminal's PATH"
OUT=$(run_control hcsmoke relaunch --note "smoke relaunch from a shell") \
  || fail "relaunch from an agent-free hc shell should launch the replacement: $OUT"
assert_contains "$OUT" "relaunched hcsmoke harness=claude" "relaunch reports the replacement"
[ "$(fm_backend_agent_state hc "$T")" = alive ] || version_fail "the relaunched fake harness does not read alive"
assert_equals "$(meta_value window)" "$T" "relaunch must reuse the recorded endpoint"
assert_equals "$(meta_value hc_session)" "$SES" "relaunch must keep hc_session"
assert_equals "$(meta_value hc_terminal)" "$ADDR" "relaunch must keep hc_terminal"
assert_equals "$(meta_value backend_detect)" app-terminal "relaunch must keep the detection record"
[ "$(fm_backend_hc_current_path "$T" fm-hcsmoke)" = "$WT_REAL" ] \
  || fail "the relaunched agent does not run in the recorded worktree"
pass "real hc: relaunch adopts the same terminal and republishes its hc identity"

OUT=$(run_control hcsmoke interrupt) || fail "interrupt on a live fake harness should succeed: $OUT"
assert_contains "$OUT" "interrupt-delivered hcsmoke harness=claude backend=hc verified=agent-alive" \
  "interrupt proves the agent survived it"
pass "real hc: interrupt delivers the harness's key and proves the agent survived it"

OUT=$(run_control hcsmoke exit) || fail "exit on a live fake harness should stop it: $OUT"
assert_contains "$OUT" "stopped hcsmoke" "exit reports the agent stopped"
[ "$(fm_backend_agent_state hc "$T")" = dead ] || version_fail "the terminal does not read dead after exit"
fm_backend_target_exists hc "$T" fm-hcsmoke || fail "exit must keep the terminal"
pass "real hc: exit types the exit command and proves the agent stopped"

OUT=$(run_control hcsmoke relaunch --note "smoke relaunch after exit") \
  || fail "relaunch after exit should launch the replacement: $OUT"
[ "$(fm_backend_agent_state hc "$T")" = alive ] || version_fail "the second relaunch does not read alive"
OUT=$(run_control hcsmoke relaunch --note "smoke relaunch over a live agent") \
  || fail "relaunch over a live agent should stop it and launch the replacement: $OUT"
assert_contains "$OUT" "relaunched hcsmoke" "relaunch over a live agent completes"
[ "$(fm_backend_agent_state hc "$T")" = alive ] || version_fail "the replacement does not read alive"
assert_equals "$(meta_value window)" "$T" "every relaunch reuses the recorded endpoint"
pass "real hc: relaunch replaces a live agent in the same terminal"

fm_backend_kill hc "$T" fm-hcsmoke || fail "could not close the task terminal"
[ "$(fm_backend_agent_state hc "$T")" = missing ] || version_fail "a removed terminal does not read missing"
if OUT=$(run_control hcsmoke exit); then
  fail "exit on a removed hc terminal must refuse: $OUT"
fi
assert_contains "$OUT" "cannot name the core that answered" "the exit refusal names why hc absence is unproven"
if OUT=$(run_control hcsmoke relaunch --note "smoke relaunch into a removed terminal"); then
  fail "relaunch into a removed hc terminal must refuse: $OUT"
fi
assert_contains "$OUT" "cannot name the core that answered" "the relaunch refusal names why hc absence is unproven"
[ -d "$WT" ] || fail "no control verb may remove the task's local copy"
pass "real hc: a removed terminal refuses exit and relaunch rather than claiming the agent gone"
echo FM_TEST_COMPLETE
