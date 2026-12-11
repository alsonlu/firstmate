#!/usr/bin/env bash
# Merged is not live: after a merge, watch a project's prod build until it
# contains the merge, and report a ship live only from that watch.
#
# Usage:
#   fm-deploy-live.sh arm <task-id> <pr-url>
#   fm-deploy-live.sh status <task-id>
#   fm-deploy-live.sh check <host> <owner/repo> <merge-sha> -- <probe-argv>...
#   fm-deploy-live.sh mark <task-id> <merge-sha>
#
# Config: config/deploy-probes, one line per project that has a deploy step:
#   <project> <deadline-hours> <probe executable> [args...]
# <project> is the clone's directory name under projects/. The probe is split on
# whitespace (no quoting), prints the build id prod runs (a hex commit sha, 7 or
# more digits) on stdout, and exits 0. <deadline-hours> is the next deploy
# window plus slack; if prod never reaches the merge in that time the watch
# wakes firstmate with a never-true outcome. A project with no line is not
# watched and arm exits 0 silently.
#
# arm        Called by fm-pr-merge.sh once a merge lands (GitHub only). Reads the
#            merge commit from the forge and registers a bin/fm-procevent-when.sh
#            watch whose condition is "check" and whose action is "mark", so the
#            runner polls tokenlessly and wakes firstmate once, on the outcome.
#            Idempotent for a task: a second arm leaves the first watch alone.
# status     Print "live <sha> <epoch>" once the watch fired, "pending <sha>"
#            while it is armed, or "unwatched" when no deploy watch exists. This
#            is the only source for calling a ship live.
# check      The watch's condition: exit 0 when the probed prod build contains
#            the merge commit (GitHub compare reads identical or ahead), 1 when
#            it does not, 2 on any probe or forge error.
# mark       The watch's action: record data/<task-id>/live.
# FM_DEPLOY_LIVE_INTERVAL sets the poll cadence in seconds (default 300).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
FM_HOME="${FM_HOME:-$FM_ROOT}"
STATE="${FM_STATE_OVERRIDE:-$FM_HOME/state}"
DATA="${FM_DATA_OVERRIDE:-$FM_HOME/data}"
CONFIG="${FM_CONFIG_OVERRIDE:-$FM_HOME/config}"

# shellcheck source=bin/fm-pr-lib.sh
. "$SCRIPT_DIR/fm-pr-lib.sh"

die() { echo "error: $*" >&2; exit 2; }

sha_valid() { [[ "${1-}" =~ ^[0-9a-f]{7,64}$ ]]; }

watch_name() {  # <task-id>
  local name="dl-$1"
  [ "${#name}" -le 59 ] || name="dl-$(printf '%s' "$1" | cksum | cut -d' ' -f1)-${1:0:30}"
  printf '%s\n' "$name"
}

probe_line() {  # <project>: prints "<hours> <probe argv...>"
  local project=$1 name rest
  [ -f "$CONFIG/deploy-probes" ] || return 1
  while read -r name rest; do
    case "$name" in '' | '#'*) continue ;; esac
    if [ "$name" = "$project" ]; then
      printf '%s\n' "$rest"
      return 0
    fi
  done < "$CONFIG/deploy-probes"
  return 1
}

cmd_check() {
  local host=${1-} slug=${2-} sha=${3-} prod status
  [ "$#" -ge 5 ] && [ "$4" = -- ] || die "usage: check <host> <owner/repo> <merge-sha> -- <probe-argv>..."
  shift 4
  sha_valid "$sha" || die "invalid merge sha"
  prod=$("$@" 2>/dev/null | head -n 1 | tr -d '[:space:]') || exit 2
  sha_valid "$prod" || { echo "error: probe did not print a commit sha" >&2; exit 2; }
  fm_pr_github_host_export "$host"
  status=$(gh api "repos/$slug/compare/$sha...$prod" --jq .status 2>/dev/null) || exit 2
  case "$status" in
    identical | ahead) exit 0 ;;
    behind | diverged) exit 1 ;;
    *) exit 2 ;;
  esac
}

cmd_mark() {
  local id=${1-} sha=${2-}
  if ! fm_pr_task_id_valid "$id" || ! sha_valid "$sha"; then die "usage: mark <task-id> <merge-sha>"; fi
  mkdir -p "$DATA/$id"
  printf 'live %s %s\n' "$sha" "$(date +%s)" > "$DATA/$id/live"
}

cmd_status() {
  local id=${1-}
  fm_pr_task_id_valid "$id" || die "usage: status <task-id>"
  if [ -s "$DATA/$id/live" ]; then
    cat "$DATA/$id/live"
  elif [ -s "$DATA/$id/deploy-watch" ]; then
    printf 'pending %s\n' "$(cat "$DATA/$id/deploy-watch")"
  else
    echo unwatched
  fi
}

cmd_arm() {
  local id=${1-} url=${2-} meta project hours probe sha
  if ! fm_pr_task_id_valid "$id" || ! fm_pr_url_parse "$url"; then die "usage: arm <task-id> <pr-url>"; fi
  [ "$FM_PR_PROVIDER" = github ] || return 0
  meta="$STATE/$id.meta"
  project=$(sed -n 's/^project=//p' "$meta" 2>/dev/null | head -n 1)
  [ -n "$project" ] || return 0
  probe=$(probe_line "$(basename "$project")") || return 0
  hours=${probe%% *}
  [[ "$hours" =~ ^[0-9]+$ && "$probe" == *" "* ]] \
    || die "config/deploy-probes line for $(basename "$project") needs <deadline-hours> <probe>"
  probe=${probe#* }
  [ ! -s "$DATA/$id/deploy-watch" ] || return 0
  fm_pr_github_host_export "$FM_PR_HOST"
  sha=$(gh pr view "$FM_PR_NUMBER" --repo "$FM_PR_OWNER/$FM_PR_REPO" --json mergeCommit --jq '.mergeCommit.oid // empty') \
    || die "could not read the merge commit of $url"
  sha_valid "$sha" || die "$url has no merge commit to watch"
  # shellcheck disable=SC2086
  FM_HOME="$FM_HOME" "$SCRIPT_DIR/fm-procevent-when.sh" arm "$(watch_name "$id")" \
    --interval "${FM_DEPLOY_LIVE_INTERVAL:-300}" --stable 2 --deadline $((hours * 3600)) \
    --condition "$SCRIPT_DIR/fm-deploy-live.sh" check "$FM_PR_HOST" "$FM_PR_OWNER/$FM_PR_REPO" "$sha" -- $probe \
    --action "$SCRIPT_DIR/fm-deploy-live.sh" mark "$id" "$sha"
  mkdir -p "$DATA/$id"
  printf '%s\n' "$sha" > "$DATA/$id/deploy-watch"
}

case "${1:-}" in
  arm | status | check | mark)
    cmd=$1
    shift
    "cmd_$cmd" "$@"
    ;;
  -h | --help) sed -n '2,/^set -/{/^set -/!p;}' "$0" | sed 's/^# \{0,1\}//' ;;
  *) die "usage: fm-deploy-live.sh arm|status|check|mark ..." ;;
esac
