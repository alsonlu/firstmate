#!/usr/bin/env bash
# Spawn records the pstack report path in the task meta only when the brief
# carries bin/fm-pstack-lib.sh's contract line, so the done gate never reaches
# work spawned from an older brief. These drive the real spawn path with a fake
# terminal.
set -u

# shellcheck source=tests/fixtures.sh
. "$(dirname "${BASH_SOURCE[0]}")/fixtures.sh"

BRIEF="$ROOT/bin/fm-brief.sh"
TMP_ROOT=$(fm_test_tmproot fm-spawn-pstack)

# make_case <name> <id> [<brief-flags>...]: a home with a registered project, a
# pooled worktree, and a filled brief. Sets HOME_DIR, PROJECT_DIR, POOL_DIR,
# FAKEBIN_DIR.
make_case() {
  local name=$1 id=$2 case_dir content
  shift 2
  case_dir="$TMP_ROOT/$name"
  HOME_DIR="$case_dir/home"
  PROJECT_DIR="$case_dir/project"
  POOL_DIR="$case_dir/pool"
  FAKEBIN_DIR=$(make_spawn_fakebin "$case_dir/fake")
  mkdir -p "$HOME_DIR/data" "$HOME_DIR/projects" "$HOME_DIR/state" "$HOME_DIR/config"
  printf 'codex\n' > "$HOME_DIR/config/crew-harness"
  printf -- '- project [local-only] - fixture (added 2026-01-01)\n' > "$HOME_DIR/data/projects.md"
  touch "$HOME_DIR/state/.last-watcher-beat"
  git init --quiet -b main "$PROJECT_DIR"
  printf 'base\n' > "$PROJECT_DIR/README.md"
  git -C "$PROJECT_DIR" add README.md
  git -C "$PROJECT_DIR" -c user.name='Firstmate Tests' -c user.email='tests@example.invalid' commit -qm initial
  git -C "$PROJECT_DIR" worktree add --quiet --detach "$POOL_DIR" "$(git -C "$PROJECT_DIR" rev-parse HEAD)"
  FM_HOME="$HOME_DIR" "$BRIEF" "$id" project "$@" >/dev/null || fail "the brief for $id should scaffold"
  content=$(cat "$HOME_DIR/data/$id/brief.md")
  content=${content//'{TASK}'/Record the pstack report.}
  content=${content//'{FIRSTMATE_SPEC}'/Exercise the spawn path.}
  printf '%s\n' "$content" > "$HOME_DIR/data/$id/brief.md"
}

run_spawn() {  # <id> <args...>
  local id=$1
  shift
  fm_test_run_spawn "$HOME_DIR" "$POOL_DIR" "$FAKEBIN_DIR" "$id" "$PROJECT_DIR" "$@"
}

test_spawn_records_the_pstack_report_for_a_contract_brief() {
  local id out status meta
  id=pstack-s1
  make_case ship "$id" --mode local-only
  out=$(run_spawn "$id" --mode local-only --yolo off); status=$?
  expect_code 0 "$status" "a local-only spawn should launch"$'\n'"$out"
  meta="$HOME_DIR/state/$id.meta"
  [ "$(grep -c '^pstack_report=' "$meta")" = 1 ] || fail "the ship meta must record exactly one pstack report: $(cat "$meta")"
  assert_grep "pstack_report=$HOME_DIR/data/$id/pstack.md" "$meta" "the ship meta names the wrong report path"

  id=pstack-s2
  make_case scout "$id" --scout
  out=$(run_spawn "$id" --scout); status=$?
  expect_code 0 "$status" "a scout spawn should launch"$'\n'"$out"
  assert_grep "pstack_report=$HOME_DIR/data/$id/pstack.md" "$HOME_DIR/state/$id.meta" "the scout meta lacks its pstack report"
  pass "fm-spawn: a ship or scout brief with the pstack contract records its report path in the task meta"
}

test_spawn_omits_the_pstack_report_for_an_older_brief() {
  local id out status brief
  id=pstack-l1
  make_case legacy "$id" --mode local-only
  brief="$HOME_DIR/data/$id/brief.md"
  grep -v '^Pstack contract: v1$' "$brief" > "$brief.new" && mv "$brief.new" "$brief"
  out=$(run_spawn "$id" --mode local-only --yolo off); status=$?
  expect_code 0 "$status" "a spawn from a brief without the contract should launch"$'\n'"$out"
  assert_no_grep 'pstack_report=' "$HOME_DIR/state/$id.meta" "a brief without the contract recorded a pstack report"
  pass "fm-spawn: a brief without the pstack contract line records no report, so the done gate stays off for it"
}

test_spawn_records_the_pstack_report_for_a_contract_brief
test_spawn_omits_the_pstack_report_for_an_older_brief

echo "# all fm-spawn-pstack tests passed"
