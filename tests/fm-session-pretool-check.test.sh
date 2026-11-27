#!/usr/bin/env bash
# shellcheck disable=SC2016
# Behavior tests for the session guards: long sleeps in a primary session and
# reopening a Lavish board that is already open.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

fm_git_identity fmtest fmtest@example.invalid
TMP_ROOT=$(fm_test_tmproot fm-session-pretool-check)
OUT="$TMP_ROOT/out"
ERR="$TMP_ROOT/err"

install_scripts() {
  mkdir -p "$1/bin"
  for f in fm-session-pretool-check.sh fm-session-command-policy.mjs fm-arm-command-policy.mjs \
    fm-hook-host-lib.sh fm-primary-scope-lib.sh; do
    cp "$ROOT/bin/$f" "$1/bin/$f"
  done
}

PRIMARY="$TMP_ROOT/primary"
git init -q "$PRIMARY"
git -C "$PRIMARY" commit -q --allow-empty -m init
: > "$PRIMARY/AGENTS.md"
install_scripts "$PRIMARY"
CHECK="$PRIMARY/bin/fm-session-pretool-check.sh"

WORKTREE="$TMP_ROOT/worktree"
fm_git_worktree "$TMP_ROOT/base" "$WORKTREE" fm/session-guard-test
: > "$WORKTREE/AGENTS.md"
install_scripts "$WORKTREE"

# A fake lavish-axi whose bare listing has one open, one feedback, and one
# ended board, in the real TOON shape.
BOARDS="$TMP_ROOT/boards"
mkdir -p "$BOARDS"
touch "$BOARDS/open.html" "$BOARDS/feedback.html" "$BOARDS/ended.html" "$BOARDS/new.html"
FAKEBIN=$(fm_fakebin "$TMP_ROOT")
cat > "$FAKEBIN/lavish-axi" <<EOF
#!/usr/bin/env bash
[ "\$#" -eq 0 ] || exit 9
cat <<'LIST'
bin: /opt/homebrew/bin/lavish-axi
sessions[3]{file,status,url,pending_prompts,listener}:
  $BOARDS/open.html,open,"http://127.0.0.1:4387/session/aaaa",0,agent-listener
  $BOARDS/feedback.html,feedback,"http://127.0.0.1:4387/session/bbbb",1,none
  $BOARDS/ended.html,ended,"http://127.0.0.1:4387/session/cccc",0,none
LIST
EOF
chmod +x "$FAKEBIN/lavish-axi"

# run_check <session-root> <cwd> <command> [env...]: Claude stdin transport.
run_check() {
  local root=$1 cwd=$2 cmd=$3 rc=0
  shift 3
  : > "$OUT"; : > "$ERR"
  jq -nc --arg c "$cmd" --arg d "$cwd" '{tool_name:"Bash",tool_input:{command:$c},cwd:$d}' \
    | env -u CLAUDE_PROJECT_DIR PATH="$FAKEBIN:$PATH" "$@" "$root/bin/fm-session-pretool-check.sh" --claude \
      > "$OUT" 2> "$ERR" || rc=$?
  return "$rc"
}

expect_deny() {  # <code> <label> <run_check args...>
  local code=$1 label=$2 rc=0
  shift 2
  run_check "$@" || rc=$?
  [ "$rc" -eq 2 ] || fail "$label: expected deny (exit 2), got $rc: $(cat "$ERR")"
  jq -e --arg c "[$code]" '.hookSpecificOutput.permissionDecision == "deny" and (.systemMessage | startswith($c))' "$ERR" >/dev/null \
    || fail "$label: deny object missing [$code]: $(cat "$ERR")"
  [ ! -s "$OUT" ] || fail "$label: --claude deny wrote stdout: $(cat "$OUT")"
}

expect_allow() {  # <label> <run_check args...>
  local label=$1 rc=0
  shift
  run_check "$@" || rc=$?
  [ "$rc" -eq 0 ] || fail "$label: expected allow, got $rc: $(cat "$ERR")"
  [ ! -s "$OUT" ] && [ ! -s "$ERR" ] || fail "$label: allow wrote output: $(cat "$OUT") $(cat "$ERR")"
}

test_long_sleep_denied_in_primary() {
  local cmd
  for cmd in 'sleep 30' 'sleep 180; gh-axi api x' 'sleep 0.5m' 'sleep 10 20' 'sleep infinity' \
    'while true; do sleep 60; done' 'until test -f x; do sleep 45; done' '(sleep 45)' '{ sleep 40; }' \
    'x=$(sleep 50)' 'timeout 100 sleep 90' 'env A=1 sleep 31' '/bin/sleep 120 && tail -1 s'; do
    expect_deny long-sleep "$cmd" "$PRIMARY" "$PRIMARY" "$cmd"
  done
  assert_contains "$(cat "$ERR")" "bin/fm-procevent-when.sh arm" "the refusal must name the when-watch"
  pass "a sleep of 30s or more is refused in a primary session, in loops, groups and substitutions, and names fm-procevent-when.sh arm"
}

test_short_or_unknown_sleep_allowed() {
  local cmd
  for cmd in 'sleep 29' 'sleep 5; tail -1 s' 'sleep $N' 'sleep "$(cat n)"' 'echo sleep 90' \
    'grep -n "sleep 120" f' 'sleep --help' 'gsleep 99'; do
    expect_allow "$cmd" "$PRIMARY" "$PRIMARY" "$cmd"
  done
  pass "a short sleep, an expanded duration, and sleep as data are allowed"
}

test_long_sleep_inert_outside_primary() {
  expect_allow "worktree sleep" "$WORKTREE" "$WORKTREE" 'sleep 300'
  # A user-level registration points at the home's bin/ but runs in a worker's
  # project; CLAUDE_PROJECT_DIR names that project.
  expect_allow "home script in a worker session" "$PRIMARY" "$WORKTREE" 'sleep 300' \
    CLAUDE_PROJECT_DIR="$WORKTREE"
  expect_deny long-sleep "home script in the home session" "$PRIMARY" "$PRIMARY" 'sleep 300' \
    CLAUDE_PROJECT_DIR="$PRIMARY"
  pass "the sleep rule fires only when the session's own project is a primary home"
}

test_lavish_reopen_denied_for_live_board() {
  expect_deny lavish-reopen "open board" "$PRIMARY" "$PRIMARY" "lavish-axi $BOARDS/open.html"
  assert_contains "$(cat "$ERR")" "http://127.0.0.1:4387/session/aaaa" "the refusal must give the live URL"
  expect_deny lavish-reopen "feedback board with --reopen" "$PRIMARY" "$PRIMARY" "lavish-axi $BOARDS/feedback.html --reopen"
  expect_deny lavish-reopen "relative path from cwd" "$PRIMARY" "$BOARDS" "lavish-axi ./open.html"
  expect_deny lavish-reopen "path-qualified binary after another command" "$PRIMARY" "$PRIMARY" \
    "cp a b && /opt/homebrew/bin/lavish-axi '$BOARDS/open.html'"
  expect_deny lavish-reopen "worker session" "$WORKTREE" "$WORKTREE" "lavish-axi $BOARDS/open.html"
  pass "lavish-axi on a board with a live session is refused in any session, with its URL"
}

test_lavish_other_uses_allowed() {
  expect_allow "poll" "$PRIMARY" "$PRIMARY" "lavish-axi poll $BOARDS/open.html"
  expect_allow "reply" "$PRIMARY" "$PRIMARY" "lavish-axi reply $BOARDS/open.html --agent-reply done"
  expect_allow "end" "$PRIMARY" "$PRIMARY" "lavish-axi end $BOARDS/open.html"
  expect_allow "new board" "$PRIMARY" "$PRIMARY" "lavish-axi $BOARDS/new.html"
  expect_allow "ended board" "$PRIMARY" "$PRIMARY" "lavish-axi $BOARDS/ended.html --reopen"
  expect_allow "bare listing" "$PRIMARY" "$PRIMARY" "lavish-axi"
  expect_allow "relative path that is another file" "$PRIMARY" "$PRIMARY" "lavish-axi ./open.html"
  pass "poll, reply, end, a new board, an ended board, and the bare listing are allowed"
}

test_lavish_listing_failure_allows() {
  local broken="$TMP_ROOT/broken-bin" rc=0
  mkdir -p "$broken"
  printf '#!/usr/bin/env bash\nexit 1\n' > "$broken/lavish-axi"
  chmod +x "$broken/lavish-axi"
  : > "$OUT"; : > "$ERR"
  env -u CLAUDE_PROJECT_DIR PATH="$broken:$PATH" "$CHECK" --command "lavish-axi $BOARDS/open.html" \
    > "$OUT" 2> "$ERR" || rc=$?
  [ "$rc" -eq 0 ] && [ ! -s "$ERR" ] || fail "a failed listing must allow, got $rc: $(cat "$ERR")"
  pass "a failed lavish-axi listing allows rather than refusing every open"
}

test_transport_shapes_and_fail_open() {
  local rc=0
  : > "$OUT"; : > "$ERR"
  env -u CLAUDE_PROJECT_DIR "$CHECK" --command 'sleep 60' > "$OUT" 2> "$ERR" || rc=$?
  [ "$rc" -eq 2 ] || fail "--command deny must exit 2, got $rc"
  jq -e '.decision == "deny"' "$OUT" >/dev/null || fail "non-claude deny must print a decision object: $(cat "$OUT")"
  for payload in '' 'not json' '{"tool_input":{}}' \
    '{"cursor_version":"1.0","tool_input":{"command":"sleep 60"}}'; do
    rc=0
    printf '%s' "$payload" | env -u CLAUDE_PROJECT_DIR "$CHECK" --claude > "$OUT" 2> "$ERR" || rc=$?
    [ "$rc" -eq 0 ] && [ ! -s "$OUT" ] && [ ! -s "$ERR" ] \
      || fail "payload '$payload' must allow silently, got $rc: $(cat "$ERR")"
  done
  pass "--command mode denies with a decision object; empty, malformed, commandless and Cursor payloads allow"
}

test_long_sleep_denied_in_primary
test_short_or_unknown_sleep_allowed
test_long_sleep_inert_outside_primary
test_lavish_reopen_denied_for_live_board
test_lavish_other_uses_allowed
test_lavish_listing_failure_allows
test_transport_shapes_and_fail_open
