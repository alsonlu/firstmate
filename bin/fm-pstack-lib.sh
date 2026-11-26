#!/usr/bin/env bash
# Single owner of this home's pstack enforcement, for the installed pstack
# plugin's principle and skill set minus its delegation skills, which Firstmate
# owns: the brief section, the report gate on a worker's done, the
# sensitive-path globs the merge gate reads, and the decision-log check the
# away-return brief runs.
# fm_pstack_block <ship|scout> <mode> <data-dir> <task-id> [pr] prints the brief
# section bin/fm-brief.sh renders into every ship and scout scaffold; mode and
# pr shape where a ship also carries the report for review. Its fixed
# "Pstack contract: v1" line is the marker fm_pstack_meta_line reads, for
# bin/fm-spawn.sh, to record pstack_report=<data-dir>/<task-id>/pstack.md in
# the task meta on every spawn and relaunch. Only a task
# whose meta carries that key is gated, so work spawned from an older brief is
# never refused for a report it was never asked to write.
# fm_pstack_report_refusal <kind> <status-line> <meta> refuses a ship or scout
# `done:` while that report is missing, empty, or silent on one of the
# always-applied principles; bin/fm-dod-lib.sh's fm_dod_accept_ship_done calls
# it first, so every done-acceptance caller reports the refusal the same way it
# reports the named-head gate. On refusal stdout holds one line telling the
# worker exactly what to write.
# fm_pstack_sensitive_globs <config-dir> prints the merge gate's sensitive-path
# globs, one per line: config/sensitive-paths when present (blank and #
# lines ignored, an empty list disables the gate), else the defaults below.
# fm_pstack_path_sensitive <path> <glob>... matches one changed path: `*`
# also crosses `/`, and a leading `**/` also matches at the repository root.
# fm_pstack_decision_log_missing <meta> prints the decision-log path when a
# gated task has no logged row in it yet.

# shellcheck source=bin/fm-classify-lib.sh
. "$(d=${BASH_SOURCE[0]%/*}; [ "$d" != "${BASH_SOURCE[0]}" ] || d=.; cd "${d:-/}" && pwd)/fm-classify-lib.sh"

FM_PSTACK_ALWAYS='pstack:principle-prove-it-works pstack:principle-fix-root-causes pstack:principle-laziness-protocol'
FM_PSTACK_DEFAULT_GLOBS='.carbon/**
k8smulti/**
.github/**
**/iam*
**/auth*
**/*.tf'

fm_pstack_meta_report() {  # <meta>
  [ -n "$1" ] && [ -f "$1" ] || return 1
  grep '^pstack_report=' "$1" 2>/dev/null | tail -1 | cut -d= -f2-
}

fm_pstack_block() {  # <ship|scout> <mode> <data-dir> <task-id> [pr]
  local kind=$1 mode=$2 dir="$3/$4" pr=${5:-auto} always='' skill
  for skill in $FM_PSTACK_ALWAYS; do
    always="$always${always:+, }\`$skill\`"
  done
  cat <<EOF
# pstack
Pstack contract: v1
Apply these installed pstack skills to this task, and read each one before you rely on it:
- Always: $always.
EOF
  if [ "$kind" = ship ]; then
    cat <<EOF
- Builds: \`pstack:architect\` before you write new structure.
- Risky changes: \`pstack:blast-radius\` whenever the change touches IAM, auth, deploy, infrastructure, or CI workflow paths, or shared code you do not trust.
  Write its report to \`$dir/blast-radius.md\` and name in it the full commit SHA of the head it examined: a PR touching sensitive paths does not merge until that report names its current head.
EOF
  else
    printf '%s\n' "- Design or planning findings: \`pstack:architect\`."
  fi
  cat <<EOF
- PR text, commit messages, reports, and docs: \`pstack:technical-writing\` and \`pstack:unslop\`.
- Keep a decision log at \`$dir/decisions.tsv\` in the \`pstack:show-me-your-work\` format, one row per real decision or checkpoint; the away-return report flags an unattended task that has none.
Firstmate's rules win over pstack: never use its delegation or orchestration skills (\`poteto-mode\`, \`swarm\`, \`arena\`), \`principle-never-block-on-the-human\` never overrides this brief's needs-decision, merge, destructive-action, or credential rules, and \`principle-guard-the-context-window\` never authorizes delegating this task.
Before you report done, write \`$dir/pstack.md\`: one line per principle or skill you applied, as \`<skill> - <what it changed> - <evidence>\`, with a line for each always-applied principle even when it changed nothing.
A done is refused while that file is missing, empty, or silent on an always-applied principle, and firstmate sends you back to write it.
EOF
  [ "$kind" = ship ] || return 0
  case "$mode:$pr" in
    no-mistakes:manual)
      printf '%s\n' "Also put those lines under a \`## pstack\` heading in the PR body you write and in the body of your last commit message before the handoff, so the review checks each claim against the diff." ;;
    no-mistakes:*)
      printf '%s\n' "Also put those lines under a \`pstack:\` heading in the body of your last commit message before the handoff, so the review checks each claim against the diff." ;;
    direct-PR:*)
      printf '%s\n' "Also put those lines under a \`## pstack\` heading in the PR body." ;;
  esac
}

fm_pstack_meta_line() {  # <kind> <brief> <data-dir> <task-id>
  case "$1" in ship|scout) ;; *) return 0 ;; esac
  if grep -qx 'Pstack contract: v1' "$2" 2>/dev/null; then
    printf 'pstack_report=%s/%s/pstack.md\n' "$3" "$4"
  fi
}

fm_pstack_report_refusal() {  # <kind> <status-line> <meta>
  local kind=$1 line=$2 meta=$3 report skill missing=''
  case "$kind" in ship|scout) ;; *) return 0 ;; esac
  [ "$(status_line_verb "$line")" = "done" ] || return 0
  report=$(fm_pstack_meta_report "$meta") || return 0
  [ -n "$report" ] || return 0
  if [ ! -f "$report" ] || [ -L "$report" ] || [ -z "$(tr -d '[:space:]' < "$report" 2>/dev/null)" ]; then
    printf '%s\n' "pstack report missing: write $report with one line per pstack principle or skill you applied, as '<skill> - <what it changed> - <evidence>', including a line for each of ${FM_PSTACK_ALWAYS// /, }, then report done again"
    return 1
  fi
  for skill in $FM_PSTACK_ALWAYS; do
    grep -qF -- "$skill" "$report" || missing="$missing${missing:+, }$skill"
  done
  [ -n "$missing" ] || return 0
  printf '%s\n' "pstack report $report does not name $missing; add a line for each saying what it changed or why it did not apply, then report done again"
  return 1
}

fm_pstack_sensitive_globs() {  # <config-dir>
  local file="$1/sensitive-paths"
  if [ -e "$file" ] || [ -L "$file" ]; then
    [ -f "$file" ] && [ -r "$file" ] || return 1
    sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' "$file" | grep -v -e '^$' -e '^#' || true
    return 0
  fi
  printf '%s\n' "$FM_PSTACK_DEFAULT_GLOBS"
}

fm_pstack_path_sensitive() {  # <path> <glob>...
  local path=$1 glob
  shift
  for glob in "$@"; do
    # shellcheck disable=SC2254  # the glob is the pattern, not a literal
    case "$glob" in
      '**/'*)
        case "$path" in ${glob#'**/'}|*/${glob#'**/'}) return 0 ;; esac ;;
      *)
        case "$path" in $glob) return 0 ;; esac ;;
    esac
  done
  return 1
}

fm_pstack_decision_log_missing() {  # <meta>
  local report log
  report=$(fm_pstack_meta_report "$1") || return 1
  [ -n "$report" ] || return 1
  case "$(grep '^kind=' "$1" | tail -1 | cut -d= -f2-)" in ship|scout|'') ;; *) return 1 ;; esac
  log="${report%/*}/decisions.tsv"
  if [ -f "$log" ] && [ "$(grep -cv '^[[:space:]]*$' "$log" 2>/dev/null)" -ge 2 ]; then
    return 1
  fi
  printf '%s\n' "$log"
}
