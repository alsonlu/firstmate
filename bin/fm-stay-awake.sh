#!/usr/bin/env bash
# fm-stay-awake.sh - hold one home-scoped `caffeinate -i` while work is in flight.
#
#   fm-stay-awake.sh tick <state-dir> <config-dir> <owner-pid>
#   fm-stay-awake.sh release <state-dir> [<owner-pid>]
#
# macOS idle sleep kills workers' background shells while firstmate is parked, so
# the watcher ticks this each poll. In flight means a non-secondmate
# state/<id>.meta, or an away record (state/.afk, state/.afk-contract). The
# caffeinate is `-i -w <owner-pid>`, so it dies with the watcher by itself, and
# its pid is recorded in state/.stay-awake so a tick never starts a second one.
# Only a process whose args match the recorded `caffeinate -i -w` is ever
# signalled, never another home's or Claude Code's caffeinate. A present
# config/stay-awake-off disables it; no caffeinate binary makes it a no-op.
# It prevents idle system sleep only, not display sleep, lock, or lid-close sleep.
set -u

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=bin/fm-backend.sh
. "$SCRIPT_DIR/fm-backend.sh"

record_pid='' record_owner=''
read_record() {  # <state-dir>
  local f="$1/.stay-awake" line
  record_pid='' record_owner=''
  [ -f "$f" ] && [ ! -L "$f" ] || return 1
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      pid=*) record_pid=${line#pid=} ;;
      owner=*) record_owner=${line#owner=} ;;
    esac
  done < "$f"
  case "$record_pid" in ''|*[!0-9]*) return 1 ;; esac
  case "$record_owner" in ''|*[!0-9]*) return 1 ;; esac
}

# True only when the recorded pid is the caffeinate this script launched.
record_alive() {
  local args
  args=$(ps -o args= -p "$record_pid" 2>/dev/null) || return 1
  case "$args" in
    *caffeinate*" -i -w $record_owner") return 0 ;;
  esac
  return 1
}

in_flight() {  # <state-dir>
  local state=$1 meta
  [ -e "$state/.afk" ] || [ -e "$state/.afk-contract" ] && return 0
  for meta in "$state"/*.meta; do
    [ -e "$meta" ] || continue
    [ "$(fm_meta_get "$meta" kind 2>/dev/null)" = secondmate ] && continue
    return 0
  done
  return 1
}

release() {  # <state-dir> [<owner-pid>]
  local state=$1 owner=${2:-}
  read_record "$state" || { rm -f "$state/.stay-awake"; return 0; }
  [ -z "$owner" ] || [ "$owner" = "$record_owner" ] || return 0
  if record_alive; then kill "$record_pid" 2>/dev/null || true; fi
  rm -f "$state/.stay-awake"
}

tick() {  # <state-dir> <config-dir> <owner-pid>
  local state=$1 config=$2 owner=$3 tmp
  case "$owner" in ''|*[!0-9]*) return 1 ;; esac
  if [ -e "$config/stay-awake-off" ] || ! in_flight "$state"; then
    release "$state"
    return 0
  fi
  command -v caffeinate >/dev/null 2>&1 || return 0
  if read_record "$state" && [ "$record_owner" = "$owner" ] && record_alive; then
    return 0
  fi
  release "$state"
  nohup caffeinate -i -w "$owner" </dev/null >/dev/null 2>&1 &
  tmp="$state/.stay-awake.$$"
  printf 'pid=%s\nowner=%s\n' "$!" "$owner" > "$tmp" && mv -f "$tmp" "$state/.stay-awake"
}

case "${1:-}" in
  tick) [ $# -eq 4 ] || exit 2; tick "$2" "$3" "$4" ;;
  release) [ $# -ge 2 ] || exit 2; release "$2" "${3:-}" ;;
  *) echo "usage: fm-stay-awake.sh tick <state> <config> <owner-pid> | release <state> [<owner-pid>]" >&2; exit 2 ;;
esac
