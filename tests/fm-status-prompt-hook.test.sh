#!/usr/bin/env bash
# Behavior tests for the UserPromptSubmit hook that adds current task state to
# a captain message naming a task or asking a status question.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

fm_git_identity fmtest fmtest@example.invalid
TMP_ROOT=$(fm_test_tmproot fm-status-prompt-hook)
OUT="$TMP_ROOT/out"
ERR="$TMP_ROOT/err"

# make_home <dir>: primary-shaped checkout whose fm-crew-state.sh is a stub that
# records each call and prints a recognizable state line.
make_home() {
  local dir=$1
  git init -q "$dir"
  git -C "$dir" commit -q --allow-empty -m init
  : > "$dir/AGENTS.md"
  mkdir -p "$dir/bin" "$dir/state"
  for f in fm-status-prompt-hook.sh fm-hook-host-lib.sh fm-primary-scope-lib.sh; do
    cp "$ROOT/bin/$f" "$dir/bin/$f"
  done
  cat > "$dir/bin/fm-crew-state.sh" <<'EOF'
#!/usr/bin/env bash
printf '%s no_forge=%s\n' "$1" "${FM_CREW_STATE_NO_FORGE:-}" >> "$FM_HOME/crew-state.calls"
printf 'state: working · source: pane · stub for %s\n' "$1"
EOF
  chmod +x "$dir/bin/fm-crew-state.sh"
}

HOME_DIR="$TMP_ROOT/home"
make_home "$HOME_DIR"
for id in podium-interactive tm-compare old-1 old-2 old-3 old-4 old-5; do
  : > "$HOME_DIR/state/$id.meta"
done
# Status logs, oldest first; tm-compare changed most recently.
stamp=1700000000
for id in old-1 old-2 old-3 old-4 old-5 podium-interactive tm-compare; do
  printf 'working: x\n' > "$HOME_DIR/state/$id.status"
  stamp=$((stamp + 60))
  fm_touch_epoch "$stamp" "$HOME_DIR/state/$id.status"
done
# Newest log, but no metadata: not a task the hook can read.
printf 'done: x\n' > "$HOME_DIR/state/retired.status"
HOOK="$HOME_DIR/bin/fm-status-prompt-hook.sh"

run_hook() {  # <home> <prompt>
  local home=$1 rc=0
  : > "$OUT"; : > "$ERR"; rm -f "$home/crew-state.calls"
  jq -nc --arg p "$2" '{session_id:"s",prompt:$p}' \
    | env -u FM_HOME -u FM_ROOT_OVERRIDE -u FM_STATE_OVERRIDE "$home/bin/fm-status-prompt-hook.sh" \
      > "$OUT" 2> "$ERR" || rc=$?
  [ "$rc" -eq 0 ] || fail "hook must exit 0, got $rc: $(cat "$ERR")"
}

context() {
  jq -r '.hookSpecificOutput | select(.hookEventName == "UserPromptSubmit") | .additionalContext' "$OUT"
}

test_named_task_gets_current_state() {
  run_hook "$HOME_DIR" "is podium-interactive done? also tm-compare."
  assert_contains "$(context)" "podium-interactive: state: working · source: pane · stub for podium-interactive" "named id"
  assert_contains "$(context)" "tm-compare: state: working" "id with trailing period"
  assert_contains "$(context)" "not from memory" "context must say to answer from these lines"
  assert_equals "podium-interactive tm-compare " "$(cut -d' ' -f1 "$HOME_DIR/crew-state.calls" | sort | tr '\n' ' ')" "only named ids are read"
  assert_contains "$(cat "$HOME_DIR/crew-state.calls")" "no_forge=1" "crew-state must skip the forge read"
  pass "a message naming tasks gets each one's current crew-state line"
}

test_chartroom_url_names_task() {
  run_hook "$HOME_DIR" "what about http://127.0.0.1:4400/#p-podium/tasks/podium-interactive"
  assert_equals "podium-interactive no_forge=1" "$(cat "$HOME_DIR/crew-state.calls")" "Chartroom task URL"
  run_hook "$HOME_DIR" "see http://127.0.0.1:4400/report/tm-compare"
  assert_equals "tm-compare no_forge=1" "$(cat "$HOME_DIR/crew-state.calls")" "Chartroom report URL"
  pass "a Chartroom task or report URL names its task"
}

test_status_question_reads_recent_tasks() {
  run_hook "$HOME_DIR" "still running?"
  assert_equals "tm-compare podium-interactive old-5 old-4 old-3 " \
    "$(context | sed -n 's/^\([^ :]*\): state:.*/\1/p' | tr '\n' ' ')" "five most recently changed tasks with metadata, newest first"
  assert_equals 5 "$(wc -l < "$HOME_DIR/crew-state.calls" | tr -d ' ')" "one read per listed task"
  run_hook "$HOME_DIR" "Is it stuck"
  [ -s "$OUT" ] || fail "'Is it stuck' must add state"
  pass "a status question with no task named reads the five most recently changed tasks"
}

test_unrelated_message_is_silent() {
  local prompt
  for prompt in "apply N5" "merge it" "podium" ""; do
    run_hook "$HOME_DIR" "$prompt"
    [ ! -s "$OUT" ] && [ ! -s "$ERR" ] || fail "prompt '$prompt' must be silent: $(cat "$OUT")"
    [ ! -e "$HOME_DIR/crew-state.calls" ] || fail "prompt '$prompt' read crew state"
  done
  pass "a message with no task id and no status question adds nothing"
}

test_scope_and_transport_fail_open() {
  local wt="$TMP_ROOT/wt" rc
  fm_git_worktree "$TMP_ROOT/wt-base" "$wt" fm/status-hook-test
  : > "$wt/AGENTS.md"
  mkdir -p "$wt/bin" "$wt/state"
  cp "$HOME_DIR"/bin/* "$wt/bin/"
  : > "$wt/state/podium-interactive.meta"
  run_hook "$wt" "is podium-interactive done?"
  [ ! -s "$OUT" ] || fail "a task worktree must be inert: $(cat "$OUT")"
  for payload in '' 'nope' '{"cursor_version":"1","prompt":"still running?"}'; do
    rc=0
    printf '%s' "$payload" | env -u FM_HOME "$HOOK" > "$OUT" 2> "$ERR" || rc=$?
    [ "$rc" -eq 0 ] && [ ! -s "$OUT" ] || fail "payload '$payload' must be silent, got $rc: $(cat "$OUT")"
  done
  pass "a task worktree, an empty or malformed payload, and a Cursor payload add nothing"
}

test_named_task_gets_current_state
test_chartroom_url_names_task
test_status_question_reads_recent_tasks
test_unrelated_message_is_silent
test_scope_and_transport_fail_open
