#!/usr/bin/env bash
# fm-cf-access-preflight.sh - catch an expired Cloudflare Access sign-in once, before a lane hits it mid-run.
#
# Usage:
#   fm-cf-access-preflight.sh check       one line when a login is needed and not yet reported; silent otherwise
#   fm-cf-access-preflight.sh preflight   exit 1 with one line when a login is needed; silent exit 0 otherwise
#   fm-cf-access-preflight.sh arm         write state/cf-access.check.sh and bind it with fm-check-register.sh
#   fm-cf-access-preflight.sh disarm      remove the shim, its trust binding, and the report record
#   fm-cf-access-preflight.sh --help
#
# config/cf-access-hosts lists one Access host per line (blank lines and # comments ignored), optionally
# followed by the login URL to print for it when that host is only a token-file name (default
# https://<host>). With no file there is nothing to check and every action is silent. For each host the newest
# ~/.cloudflared/<host>-*-token wins; its JWT `exp` claim is read and the token itself is never printed.
# A host needs a login when it has no token, an unreadable token, or one expiring within
# FM_CF_ACCESS_MIN_SECS (check default 3600, preflight default 900).
#
# `check` reports a given set of hosts once, so the watcher wakes firstmate once per expiry instead of
# once per lane; a clean sweep clears the record. `preflight` is what the no-mistakes ship brief runs
# before `no-mistakes axi run`: a worker that gets exit 1 appends one `blocked [key=cf-access]` line, so
# every waiting lane resumes on the same login. This script reports and repairs nothing.
set -u
export LC_ALL=C

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FM_HOME="${FM_HOME:-${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/.." && pwd)}}"
STATE="${FM_STATE_OVERRIDE:-$FM_HOME/state}"
CONFIG="${FM_CONFIG_OVERRIDE:-$FM_HOME/config}/cf-access-hosts"
TOKEN_DIR="${FM_CF_ACCESS_TOKEN_DIR:-$HOME/.cloudflared}"
CHECK_ID=cf-access
CHECK_SHIM="$STATE/$CHECK_ID.check.sh"
CHECK_TRUST="$STATE/$CHECK_ID.check-trust"
RECORD="$STATE/.cf-access"
REGISTER_BIN="$SCRIPT_DIR/fm-check-register.sh"

usage() {
  sed -n '2,/^set -u/p' "${BASH_SOURCE[0]}" | sed '$d' | sed 's/^# \{0,1\}//'
}

die_usage() {
  printf 'fm-cf-access-preflight: %s\n' "$1" >&2
  exit 2
}

# Print the JWT exp (epoch seconds) of one token file, or nothing when it cannot be read.
token_exp() {
  local payload mod
  payload=$(head -n 1 "$1" 2>/dev/null | cut -d. -f2 | tr '_-' '/+')
  [ -n "$payload" ] || return 0
  mod=$(( ${#payload} % 4 ))
  case "$mod" in 2) payload="$payload==" ;; 3) payload="$payload=" ;; 1) return 0 ;; esac
  printf '%s' "$payload" | { base64 -d 2>/dev/null || base64 -D 2>/dev/null; } \
    | sed -n 's/.*"exp"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p' | head -n 1
}

logins_needed() {
  local min=$1 host url line f exp best now
  [ -f "$CONFIG" ] || return 0
  now=$(date +%s)
  while IFS= read -r line || [ -n "$line" ]; do
    read -r host url _ <<< "${line%%#*}"
    [ -n "$host" ] || continue
    best=0
    for f in "$TOKEN_DIR/$host"-*-token; do
      [ -f "$f" ] || continue
      exp=$(token_exp "$f")
      case "$exp" in ''|*[!0-9]*) continue ;; esac
      [ "$exp" -gt "$best" ] && best=$exp
    done
    [ "$best" -gt $((now + min)) ] || printf '%s %s\n' "$host" "${url:-https://$host}"
  done < "$CONFIG"
}

min_secs() {
  local v=${FM_CF_ACCESS_MIN_SECS:-$1}
  case "$v" in ''|*[!0-9]*) v=$1 ;; esac
  printf '%s' "$v"
}

format_line() {
  local asks
  asks=$(printf '%s\n' "$1" | sed '/^$/d; s/^\([^ ]*\) \(.*\)$/\1 (cloudflared access login \2)/' | sed '$!s/$/,/' | tr '\n' ' ' | sed 's/ $//')
  printf 'cf-access: log in to %s\n' "$asks"
}

action_preflight() {
  local hosts
  hosts=$(logins_needed "$(min_secs 900)")
  [ -n "$hosts" ] || return 0
  format_line "$hosts"
  return 1
}

action_check() {
  local hosts sig
  hosts=$(logins_needed "$(min_secs 3600)")
  if [ -z "$hosts" ]; then
    rm -f -- "$RECORD"
    return 0
  fi
  sig=$(printf '%s\n' "$hosts" | cksum | cut -d' ' -f1)
  [ "$(cat "$RECORD" 2>/dev/null)" = "$sig" ] && return 0
  mkdir -p "$STATE" && printf '%s\n' "$sig" > "$RECORD" || return 0
  format_line "$hosts"
  return 0
}

action_arm() {
  local home tmp
  [ -f "$CONFIG" ] || { printf 'fm-cf-access-preflight: no host list at %s\n' "$CONFIG" >&2; return 1; }
  mkdir -p "$STATE" || return 1
  home=$(CDPATH='' cd -- "$FM_HOME" 2>/dev/null && pwd -P) || return 1
  tmp=$(umask 077; mktemp "$STATE/.fm-cf-access-check.XXXXXX") || return 1
  if printf '#!/usr/bin/env bash\nFM_HOME=%q exec %q check\n' "$home" "$SCRIPT_DIR/fm-cf-access-preflight.sh" > "$tmp" \
    && chmod 0700 "$tmp" && mv -f -- "$tmp" "$CHECK_SHIM"; then :; else rm -f -- "$tmp"; return 1; fi
  if ! FM_HOME="$home" "$REGISTER_BIN" "$CHECK_ID" >/dev/null; then
    rm -f -- "$CHECK_SHIM"
    printf 'fm-cf-access-preflight: could not register %s\n' "$CHECK_SHIM" >&2
    return 1
  fi
  printf 'armed: state/%s.check.sh\n' "$CHECK_ID"
}

action_disarm() {
  rm -f -- "$CHECK_SHIM" "$CHECK_TRUST" "$RECORD"
  printf 'disarmed: state/%s.check.sh\n' "$CHECK_ID"
}

case "${1:-check}" in
  check) action_check ;;
  preflight) action_preflight ;;
  arm) action_arm ;;
  disarm) action_disarm ;;
  -h|--help) usage ;;
  *) die_usage "unknown action: $1" ;;
esac
