#!/usr/bin/env bash
# Regression coverage for bin/fm-fleet-snapshot.sh --contribution-input:
# a failing final jq assembly must exit non-zero instead of exiting 0 with
# empty output (issue #5349).
set -u

# shellcheck source=tests/lib.sh
# shellcheck disable=SC1091
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

SNAPSHOT="$ROOT/bin/fm-fleet-snapshot.sh"
TMP_ROOT=$(fm_test_tmproot fm-fleet-snapshot-contribution-input)

command -v jq >/dev/null 2>&1 || { echo "skip: jq not found"; exit 0; }

make_home() {  # <name>
  local home=$TMP_ROOT/$1
  mkdir -p "$home/state" "$home/data" "$home/projects" "$home/config"
  printf '%s\n' "$home"
}

write_backlog() {  # <home>
  printf '%s\n' '## In flight' \
    '- [ ] task-1 - Test task (repo: alpha) (kind: ship) (priority: 2) (since 2026-07-07)' \
    > "$1/data/backlog.md"
}

# A fake jq that fails only for the final contribution-input assembly call
# (identified by the exact program text), passing every other invocation
# through to the real jq. Proves the script propagates that failure as a
# non-zero exit instead of the pre-fix behavior of exiting 0 with a broken
# result.
make_failing_assembly_jq_fakebin() {  # <dir>
  local fb real_jq
  fb=$(fm_fakebin "$1")
  real_jq=$(command -v jq) || fail "real jq not found to wrap"
  cat > "$fb/jq" <<SH
#!/usr/bin/env bash
for a in "\$@"; do
  case "\$a" in
    *'backlog:\$backlog[0],tasks:\$tasks[0]'*)
      echo "jq: simulated contribution-input assembly failure" >&2
      exit 5
      ;;
  esac
done
exec "$real_jq" "\$@"
SH
  chmod +x "$fb/jq"
  printf '%s\n' "$fb"
}

test_contribution_input_propagates_jq_failure() {
  local home fakebin out status
  home=$(make_home jq-failure)
  write_backlog "$home"
  fakebin=$(make_failing_assembly_jq_fakebin "$home")

  out=$(PATH="$fakebin:$PATH" FM_HOME="$home" "$SNAPSHOT" --contribution-input 2>&1)
  status=$?
  [ "$status" -ne 0 ] || fail "contribution-input must not exit 0 when jq assembly fails: $out"
  assert_contains "$out" "fm-fleet-snapshot: contribution input assembly failed" "jq assembly failure must surface an fm-fleet-snapshot error"
  pass "contribution-input propagates a failing jq assembly as a non-zero exit"
}

test_contribution_input_lists_every_task_with_its_pr() {
  local home out
  home=$(make_home rows)
  write_backlog "$home"
  printf 'kind=ship\npr=https://github.com/o/r/pull/7\npr_head=abc123\n' > "$home/state/alpha.meta"
  printf 'kind=scout\n' > "$home/state/beta.meta"
  out=$(FM_HOME="$home" "$SNAPSHOT" --contribution-input) || fail "contribution-input failed: $out"
  printf '%s' "$out" | jq -e '(.tasks | map(.id)) == ["alpha","beta"]
    and .tasks[0].kind == "ship" and .tasks[0].pr.url == "https://github.com/o/r/pull/7"
    and .tasks[0].pr.head == "abc123" and .tasks[1].kind == "scout"
    and .tasks[1].pr == {url:"",head:""}' >/dev/null \
    || fail "contribution-input task rows changed shape: $out"
  pass "contribution-input lists every task with its PR fields in id order"
}

test_json_snapshot_rows_and_scout_reports() {
  local home out
  home=$(make_home json-rows)
  write_backlog "$home"
  mkdir -p "$home/data/zeta" "$home/data/alpha" "$home/wt"
  : > "$home/data/zeta/report.md"
  : > "$home/data/alpha/report.md"
  printf 'kind=scout\nworktree=%s\nhome=%s/missing\nspawn_gen=g1\nremote_host=\n' "$home/wt" "$home" > "$home/state/alpha.meta"
  : > "$home/state/alpha.status"
  out=$(FM_HOME="$home" "$SNAPSHOT" --json) || fail "json snapshot failed: $out"
  printf '%s' "$out" | jq -e --arg h "$home" '(.scout_reports | map(.id)) == ["alpha","zeta"]
    and .scout_reports[0].path == ($h + "/data/alpha/report.md")
    and (.tasks | length) == 1 and .tasks[0].id == "alpha"
    and .tasks[0].spawn_gen == "g1"
    and .tasks[0].paths.meta == {path:($h + "/state/alpha.meta"),present:true}
    and .tasks[0].paths.worktree == {path:($h + "/wt"),present:true}
    and .tasks[0].paths.home == {path:($h + "/missing"),present:false}
    and .tasks[0].paths.report == {path:($h + "/data/alpha/report.md"),present:true}
    and .tasks[0].hints.scout_report_present == true
    and .tasks[0].hints.pending_decision == false and .tasks[0].hints.blocked_event == false' >/dev/null \
    || fail "json snapshot task row or scout report contract changed: $out"
  pass "json snapshot keeps task path flags and scout report pointers"
}

test_contribution_input_propagates_jq_failure
test_contribution_input_lists_every_task_with_its_pr
test_json_snapshot_rows_and_scout_reports
