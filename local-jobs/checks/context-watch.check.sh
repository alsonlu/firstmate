#!/usr/bin/env bash
set -u
STATE=$(cd "$(dirname "$0")" && pwd)
TALLY="$STATE/.context-watch"
mkdir -p "$TALLY" 2>/dev/null || exit 0
THRESHOLD=2
CEILING=${FM_CONTEXT_WATCH_CEILING:-250000}
out=""
for meta in "$STATE"/*.meta; do
  [ -f "$meta" ] || continue
  id=$(basename "$meta" .meta)
  scout=0; grep -qx 'kind=scout' "$meta" && scout=1
  grep -qx 'kind=secondmate' "$meta" && continue
  wt=$(sed -n 's/^worktree=//p' "$meta" | head -1)
  [ -n "$wt" ] || continue
  proj="$HOME/.claude/projects/$(printf '%s' "$wt" | sed 's#[/.]#-#g')"
  [ -d "$proj" ] || continue
  j=$(ls -t "$proj"/*.jsonl 2>/dev/null | head -1)
  [ -n "$j" ] || continue
  total=$(grep -c '"compact_boundary"' "$j" 2>/dev/null)
  line=$(grep -E '^(done|needs-decision|captain-held|blocked|paused)' "$STATE/$id.status" 2>/dev/null | tail -1)
  hand=$(printf '%s' "$line" | cksum | cut -d' ' -f1)
  t="$TALLY/$id"
  round=""; base=0; file=""; alerted=0; ctxalerted=0
  [ -f "$t" ] && read -r round base file alerted ctxalerted < "$t"
  if [ "$round" != "$hand" ] || [ "$file" != "$(basename "$j")" ]; then round=$hand; base=$total; file=$(basename "$j"); alerted=0; ctxalerted=0; fi
  count=$((total - base))
  if [ "$scout" = 1 ] && [ "$count" -ge "$THRESHOLD" ] && [ "${alerted:-0}" = 0 ]; then
    out="${out:+$out; }$id compacted ${count}x since its last hand-back - switch to a fresh worker at its next hand-back"
    alerted=1
  fi
  if [ -n "$line" ] && [ "${ctxalerted:-0}" = 0 ]; then
    ctx=$(tail -n 200 "$j" 2>/dev/null | jq -R 'fromjson? | .message.usage? // empty' 2>/dev/null |
      jq -s 'last // empty | (.input_tokens // 0) + (.cache_read_input_tokens // 0) + (.cache_creation_input_tokens // 0)' 2>/dev/null)
    case "$ctx" in '' | *[!0-9]*) ctx=0 ;; esac
    if [ "$ctx" -ge "$CEILING" ]; then
      out="${out:+$out; }$id carried $((ctx / 1000))k tokens of context at its hand-back - relaunch with notes as a fresh worker for its next round"
      ctxalerted=1
    fi
  fi
  printf '%s %s %s %s %s\n' "$round" "$base" "$file" "$alerted" "$ctxalerted" > "$t.tmp" && mv -f "$t.tmp" "$t"
done
[ -n "$out" ] && printf 'context-watch: %s\n' "$out"
exit 0
