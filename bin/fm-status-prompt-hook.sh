#!/usr/bin/env bash
# Claude UserPromptSubmit hook that grounds status answers in current state.
#
# When the captain's message names a task that has state/<id>.meta (a bare id
# or any URL carrying it, such as a Chartroom task link), the hook adds
# bin/fm-crew-state.sh output for up to 5 named tasks. When it names none but
# asks a status question ("still running?", "is it stuck?", "done yet?"), it
# adds the same for the 5 tasks whose status log changed most recently.
# The answer then starts from current state rather than from memory.
#
# The reads run in parallel with FM_CREW_STATE_NO_FORGE=1 so the hook stays
# inside its 30s timeout; five slow reads together took about 10s. It is
# silent outside a primary home, for a Cursor payload, and on any unreadable
# payload, so a prompt is never blocked by this hook.
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
FM_HOME="${FM_HOME:-${FM_ROOT_OVERRIDE:-$FM_ROOT}}"
STATE="${FM_STATE_OVERRIDE:-$FM_HOME/state}"
MAX_TASKS=5
STATUS_QUESTION="(^|[^[:alnum:]_])(still running|still (in progress|working|going)|stuck|taking so long|is (this|it) (not )?done|why isn'?t (this|it) done|any (update|news)|what'?s the status|status\?|how'?s it going|is it running|done yet|where are we)"

case "${1:-}" in
  -h|--help)
    printf 'usage: fm-status-prompt-hook.sh < <UserPromptSubmit JSON>\n'
    exit 0
    ;;
esac

payload=$(cat 2>/dev/null || true)
[ -n "$payload" ] || exit 0
command -v jq >/dev/null 2>&1 || exit 0
# shellcheck source=bin/fm-hook-host-lib.sh
. "$SCRIPT_DIR/fm-hook-host-lib.sh"
! fm_hook_payload_is_foreign_host "$payload" || exit 0
prompt=$(printf '%s' "$payload" | jq -r '.prompt // empty' 2>/dev/null) || exit 0
[ -n "$prompt" ] || exit 0

# shellcheck source=bin/fm-primary-scope-lib.sh
. "$SCRIPT_DIR/fm-primary-scope-lib.sh"
fm_primary_scope_matches "$FM_ROOT" "$STATE" || exit 0

ids=()
while IFS= read -r token; do
  token=${token%%.}
  [ -f "$STATE/$token.meta" ] || continue
  case " ${ids[*]-} " in *" $token "*) continue ;; esac
  ids+=("$token")
  [ "${#ids[@]}" -lt "$MAX_TASKS" ] || break
done < <(printf '%s\n' "$prompt" | grep -oE '[A-Za-z0-9][A-Za-z0-9._-]*')

if [ "${#ids[@]}" -eq 0 ]; then
  printf '%s\n' "$prompt" | grep -qiE "$STATUS_QUESTION" || exit 0
  while IFS= read -r status_file; do
    token=$(basename "$status_file" .status)
    [ -f "$STATE/$token.meta" ] || continue
    ids+=("$token")
    [ "${#ids[@]}" -lt "$MAX_TASKS" ] || break
  done < <(ls -t "$STATE"/*.status 2>/dev/null)
  [ "${#ids[@]}" -gt 0 ] || exit 0
fi

# One read can take several seconds, so the reads run in parallel.
tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-status-prompt.XXXXXX") || exit 0
trap 'rm -rf "$tmp"' EXIT
for i in "${!ids[@]}"; do
  FM_HOME="$FM_HOME" FM_CREW_STATE_NO_FORGE=1 "$SCRIPT_DIR/fm-crew-state.sh" "${ids[$i]}" \
    < /dev/null > "$tmp/$i" 2>/dev/null &
done
wait

context="Current task state, read by bin/fm-crew-state.sh at $(date -u +%Y-%m-%dT%H:%MZ) when this message arrived. Answer from these lines, not from memory, and re-read before saying anything is done, live, or stuck:"
for i in "${!ids[@]}"; do
  line=$(head -1 "$tmp/$i")
  context="$context
${ids[$i]}: ${line:-state: unknown}"
done

jq -nc --arg ctx "$context" '{hookSpecificOutput:{hookEventName:"UserPromptSubmit",additionalContext:$ctx}}'
