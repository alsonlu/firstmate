#!/usr/bin/env bash
# Spawn tags a ship or scout task with its second-brain portfolio project in
# data/<id>/portfolio: from --portfolio, else from --origin's tag, else from the
# tag of the origin task its backlog body names. A task left untagged gets a
# notice. These drive the real spawn path with a fake terminal.
set -u

# shellcheck source=tests/fixtures.sh
. "$(dirname "${BASH_SOURCE[0]}")/fixtures.sh"

BRIEF="$ROOT/bin/fm-brief.sh"
TMP_ROOT=$(fm_test_tmproot fm-spawn-portfolio)

# make_case <name> [--backlog]: a home with a registered local-only project and
# a pooled worktree. --backlog adds a markdown tasks-axi backlog. Sets HOME_DIR,
# PROJECT_DIR, POOL_DIR, FAKEBIN_DIR.
make_case() {
  local name=$1 case_dir
  case_dir="$TMP_ROOT/$name"
  HOME_DIR="$case_dir/home"
  PROJECT_DIR="$case_dir/project"
  POOL_DIR="$case_dir/pool"
  FAKEBIN_DIR=$(make_spawn_fakebin "$case_dir/fake")
  mkdir -p "$HOME_DIR/data" "$HOME_DIR/projects" "$HOME_DIR/state" "$HOME_DIR/config"
  printf 'codex\n' > "$HOME_DIR/config/crew-harness"
  printf -- '- project [local-only] - fixture (added 2026-01-01)\n' > "$HOME_DIR/data/projects.md"
  touch "$HOME_DIR/state/.last-watcher-beat"
  if [ "${2:-}" = --backlog ]; then
    fm_test_tasks_toml "$HOME_DIR/.tasks.toml"
    printf '%s\n' '## In flight' '' '## Queued' '' '## Done' > "$HOME_DIR/data/backlog.md"
  fi
  git init --quiet -b main "$PROJECT_DIR"
  printf 'base\n' > "$PROJECT_DIR/README.md"
  git -C "$PROJECT_DIR" add README.md
  git -C "$PROJECT_DIR" -c user.name='Firstmate Tests' -c user.email='tests@example.invalid' commit -qm initial
}

# brief <id>: scaffold and fill a local-only brief, and give the task a fresh
# pooled worktree.
brief() {
  local id=$1 content
  rm -rf "$POOL_DIR"
  git -C "$PROJECT_DIR" worktree prune
  git -C "$PROJECT_DIR" worktree add --quiet --detach "$POOL_DIR" "$(git -C "$PROJECT_DIR" rev-parse HEAD)"
  FM_HOME="$HOME_DIR" "$BRIEF" "$id" project --mode local-only >/dev/null || fail "the brief for $id should scaffold"
  content=$(cat "$HOME_DIR/data/$id/brief.md")
  content=${content//'{TASK}'/Tag the task.}
  content=${content//'{FIRSTMATE_SPEC}'/Exercise the spawn path.}
  printf '%s\n' "$content" > "$HOME_DIR/data/$id/brief.md"
}

tag_of() {  # <id>
  head -n 1 "$HOME_DIR/data/$1/portfolio" 2>/dev/null
}

run_spawn() {  # <id> <args...>
  local id=$1
  shift
  fm_test_run_spawn "$HOME_DIR" "$POOL_DIR" "$FAKEBIN_DIR" "$id" "$PROJECT_DIR" --mode local-only --yolo off "$@"
}

test_portfolio_flag_writes_the_tag() {
  local out status
  make_case flag
  brief pf-a1
  out=$(run_spawn pf-a1 --portfolio target-metrics); status=$?
  expect_code 0 "$status" "a spawn with --portfolio should launch"$'\n'"$out"
  [ "$(tag_of pf-a1)" = target-metrics ] || fail "--portfolio did not write the tag: $(tag_of pf-a1)"
  assert_not_contains "$out" "has no portfolio tag" "a tagged task got the untagged notice"
  pass "fm-spawn: --portfolio writes data/<id>/portfolio"
}

test_origin_flag_copies_the_origin_tag() {
  local out status
  make_case origin
  mkdir -p "$HOME_DIR/data/pf-parent"
  printf 'cosmos-audit\n' > "$HOME_DIR/data/pf-parent/portfolio"
  brief pf-b1
  out=$(run_spawn pf-b1 --origin pf-parent); status=$?
  expect_code 0 "$status" "a spawn with --origin should launch"$'\n'"$out"
  [ "$(tag_of pf-b1)" = cosmos-audit ] || fail "--origin did not copy the origin's tag: $(tag_of pf-b1)"

  brief pf-b2
  out=$(run_spawn pf-b2 --origin pf-parent --portfolio podium); status=$?
  expect_code 0 "$status" "a spawn with both flags should launch"$'\n'"$out"
  [ "$(tag_of pf-b2)" = podium ] || fail "--portfolio did not win over --origin: $(tag_of pf-b2)"
  pass "fm-spawn: --origin copies the origin task's tag, and --portfolio wins over it"
}

test_backlog_origin_line_supplies_the_tag() {
  local out status
  make_case backlog --backlog
  mkdir -p "$HOME_DIR/data/tm-cosmos-mockups" "$HOME_DIR/data/pf-hold"
  printf 'target-metrics\n' > "$HOME_DIR/data/tm-cosmos-mockups/portfolio"
  printf 'bureau-code-review\n' > "$HOME_DIR/data/pf-hold/portfolio"
  ( cd "$HOME_DIR" && tasks-axi add tm-cosmos-mockups-r2 "revise mockups" --kind ship \
      --body "Revise from board feedback."$'\n'"Origin: tm-cosmos-mockups" >/dev/null ) \
    || fail "could not add the follow-up backlog item"
  ( cd "$HOME_DIR" && tasks-axi add pf-c2 "answer a hold" --kind ship \
      --body "Captain hold origin: pf-hold" >/dev/null ) || fail "could not add the hold backlog item"
  ( cd "$HOME_DIR" && tasks-axi add pf-c3 "no origin" --kind ship --body "Nothing to inherit." >/dev/null ) \
    || fail "could not add the untagged backlog item"

  brief tm-cosmos-mockups-r2
  out=$(run_spawn tm-cosmos-mockups-r2); status=$?
  expect_code 0 "$status" "a follow-up spawn should launch"$'\n'"$out"
  [ "$(tag_of tm-cosmos-mockups-r2)" = target-metrics ] \
    || fail "the backlog Origin: line did not supply the tag: $(tag_of tm-cosmos-mockups-r2)"

  brief pf-c2
  out=$(run_spawn pf-c2); status=$?
  expect_code 0 "$status" "a hold-answer spawn should launch"$'\n'"$out"
  [ "$(tag_of pf-c2)" = bureau-code-review ] \
    || fail "the backlog Captain hold origin: line did not supply the tag: $(tag_of pf-c2)"

  brief pf-c3
  out=$(run_spawn pf-c3); status=$?
  expect_code 0 "$status" "an untagged spawn should still launch"$'\n'"$out"
  [ ! -e "$HOME_DIR/data/pf-c3/portfolio" ] || fail "an untagged task got a tag"
  assert_contains "$out" "notice: pf-c3 has no portfolio tag" "an untagged task got no notice"
  pass "fm-spawn: with neither flag, the origin its backlog body names supplies the tag, and an untagged task gets a notice"
}

test_existing_tag_survives_and_bad_flags_refuse() {
  local out status
  make_case keep
  brief pf-d1
  mkdir -p "$HOME_DIR/data/pf-d1"
  printf 'podium\n' > "$HOME_DIR/data/pf-d1/portfolio"
  out=$(run_spawn pf-d1); status=$?
  expect_code 0 "$status" "a spawn of an already-tagged task should launch"$'\n'"$out"
  [ "$(tag_of pf-d1)" = podium ] || fail "an existing tag was dropped: $(tag_of pf-d1)"
  assert_not_contains "$out" "has no portfolio tag" "an already-tagged task got the untagged notice"

  brief pf-d2
  out=$(run_spawn pf-d2 --portfolio 'Bad Slug'); status=$?
  [ "$status" -ne 0 ] || fail "an invalid --portfolio slug launched"
  assert_contains "$out" "--portfolio requires a slug" "the invalid slug refusal was not named"
  [ ! -e "$HOME_DIR/state/pf-d2.meta" ] || fail "a refused spawn published a task record"
  out=$(run_spawn pf-d2 --origin '../escape'); status=$?
  [ "$status" -ne 0 ] || fail "an invalid --origin launched"
  assert_contains "$out" "--origin requires a valid task id" "the invalid origin refusal was not named"
  pass "fm-spawn: an existing tag survives a spawn with no source, and invalid --portfolio or --origin values refuse before launch"
}

test_portfolio_flag_writes_the_tag
test_origin_flag_copies_the_origin_tag
test_backlog_origin_line_supplies_the_tag
test_existing_tag_survives_and_bad_flags_refuse

echo "# all fm-spawn-portfolio tests passed"
