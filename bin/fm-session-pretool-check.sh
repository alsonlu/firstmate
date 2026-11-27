#!/usr/bin/env bash
# Claude PreToolUse transport for the session guards.
#
# bin/fm-session-command-policy.mjs owns both block/allow decisions:
#   long-sleep    - a sleep of 30s or more in a primary session, which keeps the
#                   captain's chat unanswered while it hand-polls.
#   lavish-reopen - lavish-axi on a board that already has a live session,
#                   which opens a second browser window.
# This wrapper extracts the command and cwd, decides whether the session is a
# primary home, invokes the policy, and renders the deny. It never executes,
# sources, evaluates, or expands the command.
#
# The session root is CLAUDE_PROJECT_DIR, else this script's repo, so a
# user-level registration that points at a home's bin/ judges the worker's own
# project, not the home. long-sleep applies only when that root passes
# fm_primary_root_matches. lavish-reopen applies wherever the hook is installed.
#
# Usage:
#   <PreToolUse JSON on stdin> | bin/fm-session-pretool-check.sh [--claude]
#   bin/fm-session-pretool-check.sh --command '<cmd>' [--cwd <dir>] [--claude]
#
# Stdin mode reads .tool_input.command and .cwd.
# ALLOW - exit 0, no output.
# DENY - exit 2, a Claude-shaped deny object on stderr, and a Grok-shaped deny
#        object on stdout unless --claude was supplied.
# FAIL OPEN - empty or malformed stdin, a Cursor payload, missing jq or Node,
#             or an invalid policy response.
set -u

CMD=""
CMD_SET=0
CWD=""
CLAUDE_MODE=0

usage() {
  cat <<'EOF'
Usage: fm-session-pretool-check.sh [--command <cmd>] [--cwd <dir>] [--claude]

With no --command, reads a Claude PreToolUse JSON payload on stdin.
Denies (exit 2) a sleep of 30s or more in a primary firstmate session, and
lavish-axi <file> when that board already has a live Lavish session.
Malformed transport and an unavailable runtime allow.
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --command)
      [ "$#" -gt 1 ] || { echo "error: --command requires a value" >&2; exit 2; }
      CMD=$2
      CMD_SET=1
      shift 2
      ;;
    --cwd)
      [ "$#" -gt 1 ] || { echo "error: --cwd requires a value" >&2; exit 2; }
      CWD=$2
      shift 2
      ;;
    --claude)
      CLAUDE_MODE=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "error: unknown argument: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" 2>/dev/null && pwd -P) || exit 0

if [ "$CMD_SET" -eq 0 ]; then
  PAYLOAD=$(cat 2>/dev/null || true)
  [ -n "$PAYLOAD" ] || exit 0
  command -v jq >/dev/null 2>&1 || exit 0
  # shellcheck source=bin/fm-hook-host-lib.sh
  . "$SCRIPT_DIR/fm-hook-host-lib.sh"
  ! fm_hook_payload_is_foreign_host "$PAYLOAD" || exit 0
  CMD=$(printf '%s' "$PAYLOAD" | jq -r '.tool_input.command // empty' 2>/dev/null) || exit 0
  CWD=$(printf '%s' "$PAYLOAD" | jq -r '.cwd // empty' 2>/dev/null) || exit 0
fi

[ -n "$CMD" ] || exit 0

# Transport-only prefilter: skip Node unless a guarded word can be present.
PREFILTER=$CMD
PREFILTER=${PREFILTER//\\/}
PREFILTER=${PREFILTER//\"/}
PREFILTER=${PREFILTER//\'/}
case "$PREFILTER" in
  *sleep*|*lavish*) ;;
  *) exit 0 ;;
esac

POLICY="$SCRIPT_DIR/fm-session-command-policy.mjs"
command -v node >/dev/null 2>&1 || exit 0
[ -f "$POLICY" ] || exit 0

SESSION_ROOT=${FM_ROOT_OVERRIDE:-${CLAUDE_PROJECT_DIR:-$(CDPATH='' cd -- "$SCRIPT_DIR/.." 2>/dev/null && pwd -P)}}
set -- --command "$CMD" --cwd "${CWD:-$PWD}"
# shellcheck source=bin/fm-primary-scope-lib.sh
. "$SCRIPT_DIR/fm-primary-scope-lib.sh"
if fm_primary_root_matches "$SESSION_ROOT"; then
  set -- "$@" --primary
fi

POLICY_OUTPUT=$(node "$POLICY" "$@" 2>/dev/null) || exit 0
TAB=$(printf '\t')
DECISION=${POLICY_OUTPUT%%"$TAB"*}
[ "$DECISION" = "deny" ] || exit 0
REST=${POLICY_OUTPUT#*"$TAB"}
CODE=${REST%%"$TAB"*}
REASON=${REST#*"$TAB"}
[ -n "$CODE" ] && [ -n "$REASON" ] && [ "$REASON" != "$REST" ] || exit 0

json_escape() {
  printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' | tr '\n' ' '
}

ESCAPED=$(json_escape "[$CODE] $REASON")
printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny"},"systemMessage":"%s"}\n' "$ESCAPED" >&2
[ "$CLAUDE_MODE" -eq 1 ] || printf '{"decision":"deny","reason":"%s"}\n' "$ESCAPED"
exit 2
