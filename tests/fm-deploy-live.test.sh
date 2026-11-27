#!/usr/bin/env bash
# Behavior tests for the post-merge deploy watch (bin/fm-deploy-live.sh).
#
# The probe and gh are fakes; the watch itself is the real condition->action
# adapter and the real process-event runner, so the end-to-end case proves a
# ship is reported live only after prod's build contains the merge.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TMP_ROOT=$(fm_test_tmproot fm-deploy-live-tests)
export FM_PROCEVENT_CLAIM_ROOT="$TMP_ROOT/claims"

MERGE_SHA=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
PROD_SHA=bbbbbbb
PR_URL=https://github.com/acme/podium/pull/159

FAKEBIN="$TMP_ROOT/fakebin"
mkdir -p "$FAKEBIN"
cat > "$FAKEBIN/gh" <<'SH'
#!/usr/bin/env bash
case "${1:-} ${2:-}" in
  "pr view") cat "$FM_TEST_MERGE_SHA_FILE" ;;
  "api repos/acme/podium/compare/"*)
    [ "$(cat "$FM_TEST_COMPARE_FILE")" != error ] || exit 1
    cat "$FM_TEST_COMPARE_FILE"
    ;;
  *) exit 2 ;;
esac
SH
chmod +x "$FAKEBIN/gh"
export PATH="$FAKEBIN:$PATH"
export FM_TEST_MERGE_SHA_FILE="$TMP_ROOT/merge-sha"
export FM_TEST_COMPARE_FILE="$TMP_ROOT/compare"
printf '%s\n' "$MERGE_SHA" > "$FM_TEST_MERGE_SHA_FILE"

PROBE="$TMP_ROOT/probe.sh"
cat > "$PROBE" <<'SH'
#!/usr/bin/env bash
cat "$FM_TEST_PROBE_FILE"
SH
chmod +x "$PROBE"
export FM_TEST_PROBE_FILE="$TMP_ROOT/probe-out"
printf '%s\n' "$PROD_SHA" > "$FM_TEST_PROBE_FILE"

dl() { FM_HOME="$H" "$ROOT/bin/fm-deploy-live.sh" "$@"; }

new_home() {
  H="$TMP_ROOT/$1"
  mkdir -p "$H/state" "$H/data" "$H/config"
  fm_test_track_procevent_home "$H"
  fm_write_meta "$H/state/podium-bump.meta" "project=$H/projects/podium" "kind=ship"
}

# --- check: the condition tracks whether prod contains the merge -------------
new_home h-check
for verdict in "ahead 0" "identical 0" "behind 1" "diverged 1" "error 2" "weird 2"; do
  read -r want_status want_rc <<< "$verdict"
  printf '%s\n' "$want_status" > "$FM_TEST_COMPARE_FILE"
  rc=0
  dl check github.com acme/podium "$MERGE_SHA" -- "$PROBE" || rc=$?
  assert_equals "$rc" "$want_rc" "compare status $want_status maps to exit $want_rc"
done
printf 'ahead\n' > "$FM_TEST_COMPARE_FILE"
printf 'not-a-sha\n' > "$FM_TEST_PROBE_FILE"
rc=0
dl check github.com acme/podium "$MERGE_SHA" -- "$PROBE" 2>/dev/null || rc=$?
assert_equals "$rc" 2 "a probe that prints no commit sha is an error, never true"
rc=0
dl check github.com acme/podium "$MERGE_SHA" -- "$TMP_ROOT/missing-probe" 2>/dev/null || rc=$?
assert_equals "$rc" 2 "a probe that cannot run is an error, never true"
printf '%s\n' "$PROD_SHA" > "$FM_TEST_PROBE_FILE"
pass "check is true only when the forge says prod is at or ahead of the merge"

# --- arm: no probe registered means no watch ---------------------------------
new_home h-none
rc=0; dl arm podium-bump "$PR_URL" || rc=$?
assert_equals "$rc" 0 "an unregistered project arms nothing and succeeds"
assert_equals "$(dl status podium-bump)" unwatched "an unwatched ship is never reported live"
assert_absent "$H/state/when" "no watch is registered"
printf 'other 24 %s\n' "$PROBE" > "$H/config/deploy-probes"
dl arm podium-bump "$PR_URL"
assert_equals "$(dl status podium-bump)" unwatched "another project's probe does not watch this one"
pass "projects without a registered probe are not watched"

# --- arm: a malformed registration is refused loudly -------------------------
new_home h-bad
printf 'podium soon %s\n' "$PROBE" > "$H/config/deploy-probes"
rc=0; dl arm podium-bump "$PR_URL" 2>"$TMP_ROOT/bad.err" || rc=$?
assert_equals "$rc" 2 "a non-numeric deadline is refused"
assert_grep "deadline-hours" "$TMP_ROOT/bad.err" "the refusal names the missing field"
pass "malformed deploy-probes lines are refused"

# --- end to end: pending until prod catches up, then live -------------------
new_home h-live
export FM_DEPLOY_LIVE_INTERVAL=0.1
printf '# comment\npodium 30 %s\n' "$PROBE" > "$H/config/deploy-probes"
printf 'behind\n' > "$FM_TEST_COMPARE_FILE"
out=$(dl arm podium-bump "$PR_URL")
assert_contains "$out" "armed: when-dl-podium-bump" "arm registers a watch for the task"
assert_equals "$(dl status podium-bump)" "pending $MERGE_SHA" "armed but not yet live"
dl arm podium-bump "$PR_URL"
assert_equals "$(FM_HOME="$H" "$ROOT/bin/fm-procevent.sh" list | grep -c 'when-dl-podium-bump')" 1 \
  "a second arm leaves the first watch alone"
FM_HOME="$H" "$ROOT/bin/fm-procevent.sh" reconcile >/dev/null
sleep 1.5
assert_equals "$(dl status podium-bump)" "pending $MERGE_SHA" "still pending while prod is behind the merge"
assert_no_result() { ls "$H"/state/procevent-inbox/when-dl-podium-bump.*.result >/dev/null 2>&1 && fail "$1"; true; }
assert_no_result "no outcome may be captured while prod is behind"
printf 'ahead\n' > "$FM_TEST_COMPARE_FILE"
for _ in $(seq 1 100); do
  case "$(dl status podium-bump)" in live*) break ;; esac
  sleep 0.1
done
case "$(dl status podium-bump)" in
  "live $MERGE_SHA "[0-9]*) ;;
  *) fail "the watch never reported the ship live: $(dl status podium-bump)" ;;
esac
pass "the ship is pending while prod is behind and live once prod contains the merge"

printf 'all fm-deploy-live tests passed\n'
