#!/usr/bin/env bash
# fm-chat-question-guard.sh - Claude Stop hook that stops a primary from asking
# the captain a question in chat that has no card on the Chartroom board.
#
# Opt in by creating the home-local config/chat-question-guard file. Absent
# means off. docs/configuration.md "Chat question guard" owns that gate. This
# header owns the detector, the board and backlog reads, the state file, and
# the block message.
#
# The hook reads one message: the payload's last_assistant_message when it is a
# non-empty string, else the text blocks of the newest assistant message after
# the turn's prompt in the last 2MB of the transcript. The turn's prompt is the
# newest user entry that is neither isMeta nor a tool result; its uuid keys the
# turn and its timestamp starts it.
#
# The detector drops fenced code, inline code, `>` quote lines, and text inside
# straight or curly double quotes, then keeps only the last paragraph. That
# paragraph asks when it ends in `?` (ignoring trailing `*`, `_`, `)`, `]` and
# blanks) or contains one of: your call, want me to, do you want, say the word,
# which do you want, should I, would you like, shall I, tell me whether, tell me
# which, need/needs your word (whole words, any case).
#
# When the reply asks, a captain-held backlog task (bin/fm-tasks-axi.sh list
# --state held) whose body starts with a full UTC `Captain hold set:` timestamp
# at or after the turn start counts as its card. Otherwise the hook reads
# first_screen.needs from Chartroom's /api/state on 127.0.0.1, waiting up to
# 15s. The port is the last port=<n> line in the opt-in file, else
# CHARTROOM_PORT, else 4391. A card counts when its `since` is at or after the
# turn start. With neither, the hook blocks the stop once, naming
# bin/fm-captain-hold.sh --origin and a questions-<n>.md round.
#
# It blocks at most once per turn: state/.chat-question-guard.json records the
# last blocked turn per session, and a continuation stop (stop_hook_active /
# stopHookActive) never blocks. Every opt-in file line other than port=<n> is
# ignored, and an unusable port value turns the hook off.
#
# The hook prints one Claude block decision, or nothing. An unreadable payload
# or transcript, missing jq or curl, an unreachable board, a scope miss, or a
# state-write failure exits 0 and prints nothing. It is silent for a Cursor
# payload, for Grok, in a marked secondmate home, and outside a plain primary
# checkout.
set -u
set -o pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
FM_HOME="${FM_HOME:-${FM_ROOT_OVERRIDE:-$FM_ROOT}}"
STATE="${FM_STATE_OVERRIDE:-$FM_HOME/state}"
CONFIG="${FM_CONFIG_OVERRIDE:-$FM_HOME/config}"

# shellcheck source=bin/fm-primary-scope-lib.sh
. "$SCRIPT_DIR/fm-primary-scope-lib.sh" || exit 0

usage() {
  cat <<'EOF'
usage: fm-chat-question-guard.sh

Claude Stop hook. Reads the hook payload on stdin.
Create config/chat-question-guard to enable it. See the script header.
EOF
}

case "${1:-}" in
  -h|--help) usage; exit 0 ;;
  "") ;;
  *) usage >&2; exit 2 ;;
esac

if [ -n "${GROK_AGENT:-}${GROK_HOOK_EVENT:-}" ]; then
  exit 0
fi

if [ -t 0 ]; then
  usage
  exit 0
fi

payload=$(cat || true)
[ -n "$payload" ] || exit 0
command -v jq >/dev/null 2>&1 || exit 0
command -v curl >/dev/null 2>&1 || exit 0

if ! jq -e 'type == "object"' >/dev/null 2>&1 <<<"$payload"; then
  exit 0
fi

cursor=$(jq -r '.cursor_version // .cursorVersion // empty' <<<"$payload" 2>/dev/null || true)
[ -z "$cursor" ] || exit 0
active=$(jq -r 'if (.stop_hook_active // .stopHookActive) == true then 1 else 0 end' <<<"$payload" 2>/dev/null || echo 1)
[ "$active" = 0 ] || exit 0

sid=$(jq -r '.session_id // .sessionId // empty' <<<"$payload" 2>/dev/null || true)
[ -n "$sid" ] || sid=session
transcript=$(jq -r '.transcript_path // .transcriptPath // empty' <<<"$payload" 2>/dev/null || true)

fm_primary_scope_matches "$FM_ROOT" "$STATE" || exit 0
fm_root_is_secondmate_home "$FM_ROOT" && exit 0
[ -f "$CONFIG/chat-question-guard" ] || exit 0
[ -n "$transcript" ] && [ -r "$transcript" ] || exit 0

port=${CHARTROOM_PORT:-4391}
line=''
while IFS= read -r line || [ -n "$line" ]; do
  case "$line" in
    port=*) port=${line#port=} ;;
  esac
done < "$CONFIG/chat-question-guard"
case "$port" in
  ''|*[!0-9]*|0*) exit 0 ;;
esac
[ "${#port}" -le 5 ] && [ "$port" -le 65535 ] || exit 0

turn=$(tail -c 2000000 "$transcript" | jq -R -n -c --argjson payload "$payload" '
  def prompt:
    .type == "user" and (.isMeta | not)
    and ((.message.content | type) == "string"
      or ((.message.content | type) == "array"
        and all(.message.content[]; (.type? // "") != "tool_result")));
  def asks:
    gsub("```[\\s\\S]*?(```|$)"; "")
    | split("\n") | map(select(test("^\\s*>") | not)) | join("\n")
    | gsub("`[^`\n]*`"; "") | gsub("\"[^\"\n]*\""; "") | gsub("“[^”\n]*”"; "")
    | ([splits("\n[ \t]*\n")] | map(gsub("^\\s+|\\s+$"; "")) | map(select(length > 0)) | last) // ""
    | test("\\?[\\s*_)\\]]*$")
      or test("\\b(your call|want me to|do you want|say the word|which do you want|should i|would you like|shall i|tell me whether|tell me which|needs? your word)\\b"; "i");
  [inputs | fromjson? | select(type == "object")] as $entries
  | ([$entries | to_entries[] | select(.value | prompt) | .key] | last) as $at
  | select($at != null)
  | $entries[$at] as $prompt
  | ($entries[($at + 1):] | map(select(.type == "assistant")) | last | .message.id?) as $mid
  | (if ($payload.last_assistant_message | type) == "string" and ($payload.last_assistant_message | length) > 0
     then $payload.last_assistant_message
     else [$entries[($at + 1):][] | select(.type == "assistant" and $mid != null and .message.id == $mid)
       | .message.content[]? | select(.type? == "text") | .text] | join("\n\n")
     end) as $text
  | select($text | asks)
  | {key: ($prompt.uuid // ""), start: (($prompt.timestamp // "") | sub("\\.[0-9]+"; "") | fromdateiso8601? // null)}
  | select(.key != "" and .start != null)
' 2>/dev/null) || exit 0
[ -n "$turn" ] || exit 0
key=$(jq -r '.key' <<<"$turn") || exit 0
start=$(jq -r '.start | floor' <<<"$turn") || exit 0
case "$start" in
  ''|*[!0-9]*) exit 0 ;;
esac

state_path="$STATE/.chat-question-guard.json"
blocked='{}'
if [ -f "$state_path" ]; then
  blocked=$(jq -c 'if type == "object" then . else {} end' "$state_path" 2>/dev/null || echo '{}')
fi
seen=$(jq -r --arg sid "$sid" '.[$sid] // empty' <<<"$blocked") || exit 0
[ "$seen" != "$key" ] || exit 0

held=$(FM_HOME="$FM_HOME" "$SCRIPT_DIR/fm-tasks-axi.sh" list --state held --fields hold_kind,body 2>/dev/null || true)
stamp=''
while IFS= read -r stamp; do
  stamp=$(jq -rn --arg s "$stamp" '$s | fromdateiso8601? // empty' 2>/dev/null) || continue
  case "$stamp" in
    ''|*[!0-9]*) continue ;;
  esac
  [ "$stamp" -lt "$start" ] || exit 0
done < <(grep -oE ',captain,"Captain hold set: [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z' <<<"$held" | sed 's/.*Captain hold set: //')

board=$(curl -fsS --max-time 15 "http://127.0.0.1:$port/api/state" 2>/dev/null) || exit 0
fresh=$(jq -r --argjson start "$start" '
  .first_screen.needs
  | if type == "array" then (if any(.[]; ((.since? // 0) | numbers) >= $start) then 1 else 0 end) else empty end
' <<<"$board" 2>/dev/null) || exit 0
case "$fresh" in
  0) ;;
  *) exit 0 ;;
esac

tmp=$(mktemp "$STATE/.chat-question-guard.json.XXXXXX") || exit 0
jq -c --arg sid "$sid" --arg key "$key" '.[$sid] = $key' <<<"$blocked" > "$tmp" || { rm -f "$tmp"; exit 0; }
mv -f "$tmp" "$state_path" || { rm -f "$tmp"; exit 0; }

jq -nc '{decision:"block", reason:"fm-chat-question-guard: this reply asks the captain for a decision, but no Chartroom card was created this turn. Before ending the turn, write the ask as a questions-<n>.md round under data/<origin>/, hold a task for it with bin/fm-captain-hold.sh hold <id> --origin <origin>, and point the reply at that card."}'
exit 0
