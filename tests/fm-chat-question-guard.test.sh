#!/usr/bin/env bash
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

command -v jq >/dev/null 2>&1 || { echo "skip: jq not found"; exit 0; }
command -v curl >/dev/null 2>&1 || { echo "skip: curl not found"; exit 0; }
command -v python3 >/dev/null 2>&1 || { echo "skip: python3 not found"; exit 0; }

GUARD="$ROOT/bin/fm-chat-question-guard.sh"
TMP_ROOT=$(fm_test_tmproot fm-chat-question-guard)
PRIMARY="$TMP_ROOT/primary"
BOARD="$TMP_ROOT/board"
OUT="$TMP_ROOT/out"
ERR="$TMP_ROOT/err"
TURN_AT=2026-12-11T10:00:00.500Z
TURN_EPOCH=$(jq -rn '"2026-12-11T10:00:00Z" | fromdateiso8601')

mkdir -p "$PRIMARY/bin" "$PRIMARY/state" "$BOARD/api"
printf '# fixture\n' > "$PRIMARY/AGENTS.md"
git -C "$PRIMARY" init -q

python3 -u -m http.server 0 --bind 127.0.0.1 --directory "$BOARD" > "$TMP_ROOT/board.log" 2>&1 &
BOARD_PORT=
for _ in $(seq 1 100); do
  BOARD_PORT=$(sed -n 's/.* port \([0-9][0-9]*\).*/\1/p' "$TMP_ROOT/board.log" | head -n 1)
  [ -n "$BOARD_PORT" ] && break
  sleep 0.1
done
[ -n "$BOARD_PORT" ] || fail "fixture board did not start: $(cat "$TMP_ROOT/board.log")"

DEAD_PORT=$(python3 -c 'import socket
s = socket.socket()
s.bind(("127.0.0.1", 0))
print(s.getsockname()[1])
s.close()')

invoke_guard() {
  local config=$1
  shift
  : > "$OUT"
  : > "$ERR"
  env -u GROK_AGENT -u GROK_HOOK_EVENT -u GROK_HOOK_NAME -u GROK_SESSION_ID \
    -u GROK_WORKSPACE_ROOT -u CHARTROOM_PORT \
    FM_ROOT_OVERRIDE="$PRIMARY" FM_HOME="$PRIMARY" \
    FM_STATE_OVERRIDE="$CASE_STATE" FM_CONFIG_OVERRIDE="$config" \
    FM_DATA_OVERRIDE="$CASE_DIR/data" \
    "$@" \
    "$GUARD" >"$OUT" 2>"$ERR"
}

prepare_case() {
  CASE_DIR="$TMP_ROOT/cases/$1"
  CASE_STATE="$CASE_DIR/state"
  CASE_CONFIG="$CASE_DIR/config"
  CASE_TRANSCRIPT="$CASE_DIR/transcript.jsonl"
  mkdir -p "$CASE_STATE" "$CASE_CONFIG" "$CASE_DIR/data"
  printf '# fixture\nport=%s\n' "$BOARD_PORT" > "$CASE_CONFIG/chat-question-guard"
  : > "$CASE_TRANSCRIPT"
  board_needs '[]'
}

board_needs() {
  jq -nc --argjson needs "$1" '{first_screen:{needs:$needs}}' > "$BOARD/api/state"
}

payload() {
  printf '{"session_id":"s1","stop_hook_active":%s,"transcript_path":"%s"}\n' \
    "${1:-false}" "$CASE_TRANSCRIPT"
}

append_turn_after_tool_call() {
  {
    jq -nc --arg uuid "$1" --arg at "$TURN_AT" \
      '{type:"user", uuid:$uuid, timestamp:$at, message:{role:"user", content:"how is it going"}}'
    jq -nc '{type:"assistant", message:{id:"m-tool", content:[{type:"tool_use", id:"t1", name:"Bash", input:{}}]}}'
    jq -nc '{type:"user", timestamp:"2026-12-11T10:00:09.000Z", message:{role:"user", content:[{type:"tool_result", tool_use_id:"t1", content:"ok"}]}}'
    jq -nc --arg id "m-$1" --arg text "$2" \
      '{type:"assistant", message:{id:$id, content:[{type:"text", text:$text}]}}'
  } >> "$CASE_TRANSCRIPT"
}

assert_silent() {
  local label=$1
  [ ! -s "$OUT" ] || fail "$label wrote stdout: $(cat "$OUT")"
  [ ! -s "$ERR" ] || fail "$label wrote stderr: $(cat "$ERR")"
}

assert_block() {
  local label=$1
  jq -e '.decision == "block" and (.reason | contains("fm-captain-hold.sh hold") and contains("--origin") and contains("questions-<n>.md"))' \
    "$OUT" >/dev/null 2>&1 \
    || fail "$label did not block with the hold instructions: $(cat "$OUT") $(cat "$ERR")"
  [ ! -s "$ERR" ] || fail "$label wrote stderr: $(cat "$ERR")"
}

stop_once() {
  local rc=0
  payload false | invoke_guard "$CASE_CONFIG" || rc=$?
  [ "$rc" -eq 0 ] || fail "$1 must exit 0, got $rc: $(cat "$ERR")"
}

stop_continuation() {
  local rc=0
  payload true | invoke_guard "$CASE_CONFIG" || rc=$?
  [ "$rc" -eq 0 ] || fail "$1 must exit 0, got $rc: $(cat "$ERR")"
}

QUESTION=$'The refresh is ready on its branch.\n\nPR on adlc-helm or push to main?'

test_question_without_card_blocks_once_per_turn() {
  prepare_case no-card
  board_needs "$(jq -nc --argjson since "$((TURN_EPOCH - 600))" '[{id:"hold:old:x", task:"old", since:$since}]')"
  append_turn_after_tool_call p1 "$QUESTION"
  stop_once "question with only an older card"
  assert_block "question with only an older card"

  stop_once "second stop in the same turn"
  assert_silent "second stop in the same turn"

  append_turn_after_tool_call p2 "Should I put the merge call on the board?"
  stop_continuation "continuation stop"
  assert_silent "continuation stop"
  stop_once "a new turn"
  assert_block "a new turn"
  stop_once "second stop in the new turn"
  assert_silent "second stop in the new turn"
  pass "a question with no card from this turn blocks once per turn, never on a continuation stop"
}

test_question_with_fresh_card_is_silent() {
  prepare_case fresh-card
  board_needs "$(jq -nc --argjson since "$((TURN_EPOCH + 5))" '[{id:"hold:q:x", task:"q", since:$since}]')"
  append_turn_after_tool_call p1 "$QUESTION"
  stop_once "question with a fresh card"
  assert_silent "question with a fresh card"
  [ ! -e "$CASE_STATE/.chat-question-guard.json" ] || fail "a fresh card still recorded a block"
  pass "the same question with a card created this turn does not block"
}

test_fresh_backlog_hold_is_silent() {
  command -v tasks-axi >/dev/null 2>&1 || { echo "skip: tasks-axi not found"; return 0; }
  prepare_case fresh-hold
  fm_test_tasks_toml "$CASE_DIR/.tasks.toml"
  printf '%s\n' '# Backlog' '' '## In flight' '' '## Queued' \
    '- [ ] q1 - PR or push (kind: captain) (since 2026-12-11) (hold: pick one) (hold-kind: captain)' \
    '  Captain hold set: 2026-12-11T10:00:05Z' '' '## Done' > "$CASE_DIR/data/backlog.md"
  append_turn_after_tool_call p1 "$QUESTION"
  stop_once "question with a fresh backlog hold the board has not shown yet"
  assert_silent "question with a fresh backlog hold"
  pass "a captain hold set this turn counts before the board shows its card"
}

test_status_only_and_quoted_questions_are_silent() {
  local reply
  prepare_case status
  for reply in \
    $'The fix landed on main and the board is clean.\n\nNothing needs you.' \
    $'Why did it fail? The port was wrong, so I fixed it and the checks pass.' \
    $'The worker reported this:\n\n> Should I retry the build?\n\nI told it to retry and it passed.' \
    $'The log ended with:\n\n```\nretry? [y/N]\n```' \
    $'It asked "do you want the old layout?" and the brief already answered it.'; do
    : > "$CASE_TRANSCRIPT"
    rm -f "$CASE_STATE/.chat-question-guard.json"
    append_turn_after_tool_call p1 "$reply"
    stop_once "status reply: $reply"
    assert_silent "status reply: $reply"
  done
  pass "status-only replies, rhetorical questions, and questions inside quoted evidence do not block"
}

test_decision_phrases_block() {
  local reply
  prepare_case phrases
  for reply in \
    'Your call on whether to merge it now.' \
    'Say the word and I will merge it.' \
    'Want me to put the merge call up.' \
    '**Needs your word:** pushing to the shared repo, so tell me whether to push straight to main or open a PR. I have not pushed anything.'; do
    : > "$CASE_TRANSCRIPT"
    rm -f "$CASE_STATE/.chat-question-guard.json"
    append_turn_after_tool_call p1 "$reply"
    stop_once "decision phrase: $reply"
    assert_block "decision phrase: $reply"
  done
  pass "a go-ahead phrase without a question mark still counts as an ask"
}

test_payload_message_wins_over_transcript() {
  prepare_case payload-message
  append_turn_after_tool_call p1 'The checks are green and nothing needs you.'
  jq -nc --arg path "$CASE_TRANSCRIPT" --arg text "$QUESTION" \
    '{session_id:"s1", stop_hook_active:false, transcript_path:$path, last_assistant_message:$text}' \
    | invoke_guard "$CASE_CONFIG"
  assert_block "payload last_assistant_message question"
  pass "the payload's last_assistant_message is the message read when the transcript has not caught up"
}

test_absent_opt_in_is_silent() {
  prepare_case absent
  append_turn_after_tool_call p1 "$QUESTION"
  rm -f "$CASE_CONFIG/chat-question-guard"
  stop_once "absent opt-in file"
  assert_silent "absent opt-in file"
  [ ! -e "$CASE_STATE/.chat-question-guard.json" ] || fail "absent opt-in file wrote state"
  pass "absent config/chat-question-guard leaves the stop unchanged and writes no state"
}

test_unreachable_board_is_silent() {
  prepare_case unreachable
  printf 'port=%s\n' "$DEAD_PORT" > "$CASE_CONFIG/chat-question-guard"
  append_turn_after_tool_call p1 "$QUESTION"
  stop_once "unreachable board"
  assert_silent "unreachable board"
  [ ! -e "$CASE_STATE/.chat-question-guard.json" ] || fail "unreachable board wrote state"

  : > "$CASE_CONFIG/chat-question-guard"
  payload | invoke_guard "$CASE_CONFIG" CHARTROOM_PORT="$BOARD_PORT"
  assert_block "board found through CHARTROOM_PORT"
  pass "an unreachable board never blocks, and CHARTROOM_PORT locates the board without a port line"
}

test_secondmate_grok_and_cursor_are_silent() {
  local rc=0
  prepare_case scope
  append_turn_after_tool_call p1 "$QUESTION"
  printf '{"session_id":"s1","cursor_version":"1.0","transcript_path":"%s"}\n' "$CASE_TRANSCRIPT" \
    | invoke_guard "$CASE_CONFIG" || rc=$?
  [ "$rc" -eq 0 ] || fail "cursor payload must exit 0"
  assert_silent "cursor payload"
  payload | invoke_guard "$CASE_CONFIG" GROK_AGENT=1 || rc=$?
  assert_silent "grok"
  printf 'not json' | invoke_guard "$CASE_CONFIG" || rc=$?
  assert_silent "unreadable payload"
  printf 'mate-1\n' > "$PRIMARY/.fm-secondmate-home"
  payload | invoke_guard "$CASE_CONFIG" || rc=$?
  rm -f "$PRIMARY/.fm-secondmate-home"
  [ "$rc" -eq 0 ] || fail "out-of-scope stops must exit 0, got $rc"
  assert_silent "secondmate home"
  pass "Cursor, Grok, an unreadable payload, and a secondmate home stay silent"
}

test_question_without_card_blocks_once_per_turn
test_question_with_fresh_card_is_silent
test_fresh_backlog_hold_is_silent
test_status_only_and_quoted_questions_are_silent
test_decision_phrases_block
test_payload_message_wins_over_transcript
test_absent_opt_in_is_silent
test_unreachable_board_is_silent
test_secondmate_grok_and_cursor_are_silent
