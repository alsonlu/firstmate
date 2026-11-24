#!/usr/bin/env bash
# tests/fm-spawn-claude-session-env.test.sh - a Claude worker must not inherit
# the identity of a Claude session that happened to start the backend daemon.
#
# A tmux server started from inside a Claude Code session carries that
# session's variables in its global environment, so every pane it creates does
# too. The assertions drive the real spawn against a fake pane, then EXECUTE the
# launch command the pane received under a synthetic pane environment that
# carries those variables, with claude replaced by a probe that prints what it
# was started with.
set -u

# shellcheck source=tests/fixtures.sh
. "$(dirname "${BASH_SOURCE[0]}")/fixtures.sh"

TMP_ROOT=$(fm_test_tmproot fm-spawn-claude-session-env)

SESSION_VARS="CLAUDECODE CLAUDE_CODE_CHILD_SESSION CLAUDE_PID CLAUDE_CODE_SESSION_ID CLAUDE_CODE_MESSAGING_SOCKET CLAUDE_CODE_MESSAGING_TOKEN CLAUDE_CODE_SESSION_ATTENDED CLAUDE_CODE_ENTRYPOINT CLAUDE_CODE_EXECPATH CLAUDE_CODE_VERSION AI_AGENT CLAUDE_EFFORT"

# make_case <name> <id> -> sets CASE_DIR HOME_DIR PROJ_DIR WT_DIR FAKEBIN_DIR LAUNCH_LOG PANE_LOG
make_case() {
  CASE_DIR="$TMP_ROOT/$1"
  HOME_DIR="$CASE_DIR/home"
  PROJ_DIR="$CASE_DIR/project"
  WT_DIR="$CASE_DIR/wt"
  LAUNCH_LOG="$CASE_DIR/launch.log"
  PANE_LOG="$CASE_DIR/pane.log"
  FAKEBIN_DIR=$(fm_test_make_spawn_fakebin "$CASE_DIR/fake")
  fm_test_spawn_home "$HOME_DIR" claude
  fm_git_worktree "$PROJ_DIR" "$WT_DIR" "wt-$1"
  fm_test_spawn_brief "$HOME_DIR" "$2"
  : > "$LAUNCH_LOG"
  : > "$PANE_LOG"
}

run_case_spawn() {
  FM_FAKE_LAUNCH_LOG="$LAUNCH_LOG" FM_FAKE_PANE_LOG="$PANE_LOG" \
    fm_test_run_spawn "$HOME_DIR" "$WT_DIR" "$FAKEBIN_DIR" "$@"
}

install_claude_probe() {  # <fakebin>
  printf '#!/bin/sh\necho probe-ran\nenv\n' > "$1/claude"
  chmod +x "$1/claude"
}

# Replays the pane exports and the launch in a pane that carries a parent
# Claude session's identity plus the operator's provider config.
emitted_launch_env() {
  local launch preamble
  launch=$(cat "$LAUNCH_LOG")
  preamble=$(grep '^export ' "$PANE_LOG")
  env -i HOME="$TMP_ROOT/pane-home" PATH="$FAKEBIN_DIR:$PATH" TERM=xterm TMUX=synthetic-pane \
    CLAUDECODE=1 CLAUDE_CODE_CHILD_SESSION=1 CLAUDE_PID=4242 CLAUDE_CODE_SESSION_ID=parent-session \
    CLAUDE_CODE_MESSAGING_SOCKET=/tmp/parent.sock CLAUDE_CODE_MESSAGING_TOKEN=parent-token \
    CLAUDE_CODE_SESSION_ATTENDED=1 CLAUDE_CODE_ENTRYPOINT=cli CLAUDE_CODE_EXECPATH=/parent/claude \
    CLAUDE_CODE_VERSION=0.0.0 AI_AGENT=claude-code CLAUDE_EFFORT=max \
    CLAUDE_CODE_USE_BEDROCK=1 AWS_PROFILE=operator-profile ANTHROPIC_MODEL=operator-model \
    /bin/sh -c "$preamble
$launch"
}

has_line() { printf '%s\n' "$1" | grep -q "^$2"; }

assert_launch_env() {  # <label>
  local label=$1 seen v
  install_claude_probe "$FAKEBIN_DIR"
  seen=$(emitted_launch_env) || fail "$label: the emitted launch failed to run"
  # Guard against a vacuous pass: the probe ran inside the synthetic pane.
  has_line "$seen" probe-ran || fail "$label: the launch never reached claude"
  has_line "$seen" TMUX=synthetic-pane || fail "$label: the probe did not run in the synthetic pane"
  for v in $SESSION_VARS; do
    ! has_line "$seen" "$v=" || fail "$label: the worker inherited the parent session's $v"
  done
  has_line "$seen" CLAUDE_CODE_ENABLE_PROMPT_SUGGESTION=false || fail "$label: firstmate's prompt-suggestion setting was lost"
  has_line "$seen" CLAUDE_CODE_SEND_FEEDBACK=0 || fail "$label: firstmate's feedback setting was lost"
  has_line "$seen" CLAUDE_CODE_USE_BEDROCK=1 || fail "$label: the operator's Bedrock setting was lost"
  has_line "$seen" AWS_PROFILE=operator-profile || fail "$label: the operator's AWS profile was lost"
  has_line "$seen" ANTHROPIC_MODEL=operator-model || fail "$label: the operator's model default was lost"
}

test_ship_and_scout_shed_parent_session() {
  local kind id out status
  for kind in ship scout; do
    id="sess-$kind-a1"
    make_case "sess-$kind" "$id"
    if [ "$kind" = ship ]; then
      out=$(run_case_spawn "$id" "$PROJ_DIR" --mode local-only --yolo off)
    else
      out=$(run_case_spawn "$id" "$PROJ_DIR" --scout)
    fi
    status=$?
    expect_code 0 "$status" "$kind spawn should succeed: $out"
    assert_launch_env "$kind"
  done
  pass "ship and scout Claude workers shed the parent session's identity and keep operator config"
}

test_secondmate_sheds_parent_session() {
  local id=sess-sm sm out status
  make_case sess-secondmate "$id"
  sm="$CASE_DIR/secondmate-home"
  mkdir -p "$sm/bin" "$sm/data"
  printf '# Firstmate\n' > "$sm/AGENTS.md"
  printf '%s\n' "$id" > "$sm/.fm-secondmate-home"
  printf 'charter for %s\n' "$id" > "$sm/data/charter.md"
  printf '%s\n' 'projects/' 'state/' 'data/' 'config/' '.no-mistakes/' > "$sm/.gitignore"
  git -C "$sm" init -q -b main
  out=$(run_case_spawn "$id" "$sm" --secondmate)
  status=$?
  expect_code 0 "$status" "secondmate spawn should succeed: $out"
  assert_launch_env secondmate
  pass "a Claude secondmate sheds the parent session's identity and keeps operator config"
}

test_ship_and_scout_shed_parent_session
test_secondmate_sheds_parent_session
