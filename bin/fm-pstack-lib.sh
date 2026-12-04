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
# always-applied principles, and a ship whose branch changes more than prose
# files while it is silent on pstack:no-comments (fm_pstack_ship_changes_code;
# a branch it cannot inspect counts as changing code); bin/fm-dod-lib.sh's fm_dod_accept_ship_done calls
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
# shellcheck source=bin/fm-tangle-lib.sh
. "$(d=${BASH_SOURCE[0]%/*}; [ "$d" != "${BASH_SOURCE[0]}" ] || d=.; cd "${d:-/}" && pwd)/fm-tangle-lib.sh"

FM_PSTACK_NO_COMMENTS='pstack:no-comments'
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
- Code changes: before you report done, run a no-comments pass on your own diff: spawn the \`pstack:comment-sicko\` agent (or follow \`pstack:no-comments\`) on it, delete every comment it rejects, keep only its listed exceptions, and turn a real constraint into a name, a type, or a test.
  This overrides "match the surrounding code" for comments: never add a comment because the code around yours has them.
  Save its report to \`$dir/no-comments.md\` and record a \`$FM_PSTACK_NO_COMMENTS - <what it removed> - <evidence>\` line in \`$dir/pstack.md\`; a done is refused for a branch that changes more than prose files without both, and while any comment the branch adds falls outside the pstack exceptions.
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

fm_pstack_ship_diff_base() {  # <meta>; sets FM_PSTACK_WT and FM_PSTACK_MB
  local meta=$1 base ref
  FM_PSTACK_WT=$(grep '^worktree=' "$meta" 2>/dev/null | tail -1 | cut -d= -f2-)
  FM_PSTACK_MB=''
  base=$(grep '^base_branch=' "$meta" 2>/dev/null | tail -1 | cut -d= -f2-)
  { [ -n "$FM_PSTACK_WT" ] && git -C "$FM_PSTACK_WT" rev-parse --git-dir >/dev/null 2>&1; } || return 1
  [ -n "$base" ] || base=$(fm_default_branch "$FM_PSTACK_WT") || return 1
  for ref in "$base" "origin/$base"; do
    FM_PSTACK_MB=$(git -C "$FM_PSTACK_WT" merge-base HEAD "$ref" 2>/dev/null) && return 0
  done
  FM_PSTACK_MB=''
  return 1
}

fm_pstack_ship_changes_code() {  # <meta>
  local files
  fm_pstack_ship_diff_base "$1" || return 0
  files=$({ git -C "$FM_PSTACK_WT" diff --name-only "$FM_PSTACK_MB"; git -C "$FM_PSTACK_WT" ls-files --others --exclude-standard; } 2>/dev/null) || return 0
  printf '%s\n' "$files" | grep -v -e '^$' -e '\.\(md\|markdown\|txt\)$' | grep -q .
}

fm_pstack_scan_file() {  # <file> <ext> <added-line-numbers>
  awk -v ext="$2" -v added=" $3 " -v file="$1" '
    function flush(next_line,   i, doc) {
      doc = (ext != "sh" && ext != "py" && next_line ~ exp_re)
      for (i = 1; i <= nb; i++) {
        if (!(bl[i] in isadd) || doc) continue
        if (tolower(bt[i]) ~ /copyright|license|spdx|prettier-ignore/) continue
        if (bt[i] ~ dir_re) continue
        if (bt[i] ~ /^(#|\/\/|\/\*+|\*)[ \t]*https?:\/\/[^ \t]+[ \t]*(\*\/)?$/) continue
        printf "%s:%d: %s\n", file, bl[i], bt[i]
      }
      nb = 0
    }
    BEGIN {
      n = split(added, a, " ")
      for (i = 1; i <= n; i++) isadd[a[i]] = 1
      if (ext == "go") dir_re = "^//(go:|nolint|[ \t]*[+]build)"
      else if (ext == "sh") dir_re = "^#[ \t]*shellcheck[ \t]+(disable|enable|source|shell)="
      else if (ext == "py") dir_re = "^#[ \t]*(type:|noqa|pragma)"
      else dir_re = "^(//[ \t]*(eslint-|@ts-)|/\\*+[ \t]*eslint-|///[ \t]*<reference)"
      exp_re = (ext == "go") ? "^(func (\\([^)]*\\) *)?[A-Z]|type [A-Z]|var [A-Z]|const [A-Z])" : "^(export |module\\.exports|exports\\.)"
    }
    {
      t = $0
      s = t
      sub(/^[ \t]+/, "", s)
      c = 0
      if (inblk) { c = 1; if (index(s, "*/")) inblk = 0 }
      else if (ext == "sh" || ext == "py") { c = (s ~ /^#/ && !(NR == 1 && s ~ /^#!/)) }
      else if (s ~ /^\/\//) c = 1
      else if (s ~ /^\/\*/) { c = 1; if (!index(substr(s, 3), "*/")) inblk = 1 }
      if (c) { nb++; bl[nb] = NR; bt[nb] = s }
      else flush(s)
    }
    END { flush("") }
  ' "$1"
}

fm_pstack_added_comments() {  # <meta>; prints file:line: text per added comment outside the pstack exceptions
  local f ext added
  fm_pstack_ship_diff_base "$1" || return 0
  while IFS= read -r f; do
    [ -n "$f" ] && [ -f "$FM_PSTACK_WT/$f" ] || continue
    ext=${f##*.}
    case "$ext" in
      ts|tsx|js|jsx|mjs|cjs) ext=ts ;;
      sh|bash) ext='sh' ;;
      py|go) ;;
      *) continue ;;
    esac
    added=$(git -C "$FM_PSTACK_WT" diff -U0 "$FM_PSTACK_MB" -- "$f" 2>/dev/null | awk '
      /^@@ / { split($3, p, ","); st = substr(p[1], 2) + 0; ct = (p[2] == "" ? 1 : p[2] + 0); for (i = 0; i < ct; i++) printf "%d ", st + i }')
    if [ -z "$added" ] && ! git -C "$FM_PSTACK_WT" ls-files --error-unmatch -- "$f" >/dev/null 2>&1; then
      added=$(seq 1 "$(wc -l < "$FM_PSTACK_WT/$f")" | tr '\n' ' ')
    fi
    [ -n "$added" ] || continue
    ( cd "$FM_PSTACK_WT" && fm_pstack_scan_file "$f" "$ext" "$added" )
  done < <({ git -C "$FM_PSTACK_WT" diff --name-only --diff-filter=ACMR "$FM_PSTACK_MB"; git -C "$FM_PSTACK_WT" ls-files --others --exclude-standard; } 2>/dev/null)
}

fm_pstack_report_refusal() {  # <kind> <status-line> <meta>
  local kind=$1 line=$2 meta=$3 report skill missing='' nc offenders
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
  if [ "$kind" = ship ] && ! grep -qF -- "$FM_PSTACK_NO_COMMENTS" "$report" && fm_pstack_ship_changes_code "$meta"; then
    missing="$missing${missing:+, }$FM_PSTACK_NO_COMMENTS"
  fi
  if [ -n "$missing" ]; then
    printf '%s\n' "pstack report $report does not name $missing; add a line for each saying what it changed or why it did not apply, then report done again"
    return 1
  fi
  [ "$kind" = ship ] && fm_pstack_ship_changes_code "$meta" || return 0
  nc="${report%/*}/no-comments.md"
  if [ ! -f "$nc" ] || [ -L "$nc" ] || [ -z "$(tr -d '[:space:]' < "$nc" 2>/dev/null)" ]; then
    printf '%s\n' "no-comments report missing: save the pstack:comment-sicko report on your diff to $nc, then report done again"
    return 1
  fi
  offenders=$(fm_pstack_added_comments "$meta")
  if [ -n "$offenders" ]; then
    printf '%s\n' "the branch adds comments outside the pstack:no-comments exceptions; delete each or turn it into a name, type, or test, then report done again: $(printf '%s\n' "$offenders" | head -20 | tr '\n' ';')"
    return 1
  fi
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
