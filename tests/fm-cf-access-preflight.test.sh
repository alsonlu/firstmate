#!/usr/bin/env bash
# Behavior tests for bin/fm-cf-access-preflight.sh and the ship brief's preflight step.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

SCRIPT="$ROOT/bin/fm-cf-access-preflight.sh"
TMP_ROOT=$(fm_test_tmproot fm-cf-access-preflight)
HOST=quarry.example.test

# make_home <name> <host...>: a home listing the given hosts, with its own token dir.
make_home() {
  local name=$1 home
  shift
  home="$TMP_ROOT/$name"
  mkdir -p "$home/state" "$home/config" "$home/tokens" "$home/data"
  printf '# hosts\n' > "$home/config/cf-access-hosts"
  for h in "$@"; do printf '%s  # note\n' "$h" >> "$home/config/cf-access-hosts"; done
  printf '%s\n' "$home"
}

# make_token <home> <host> <offset-seconds>: a JWT-shaped token expiring that far from now.
make_token() {
  local home=$1 host=$2 off=$3 payload
  payload=$(printf '{"aud":["x"],"exp":%s}' "$(( $(date +%s) + off ))" | base64 | tr -d '=\n' | tr '+/' '-_')
  printf 'eyJhbGciOiJSUzI1NiJ9.%s.sig\n' "$payload" > "$home/tokens/$host-$RANDOM-token"
}

run() {
  local home=$1 action=$2
  FM_HOME="$home" FM_CF_ACCESS_TOKEN_DIR="$home/tokens" "$SCRIPT" "$action" 2>&1
}

test_preflight_passes_with_fresh_token() {
  local home out rc
  home=$(make_home fresh "$HOST")
  make_token "$home" "$HOST" 7200
  out=$(run "$home" preflight); rc=$?
  expect_code 0 "$rc" "fresh token must pass"
  [ -z "$out" ] || fail "fresh token printed: $out"
  pass "preflight: a fresh token passes silently"
}

test_preflight_fails_for_missing_and_expiring() {
  local home out rc
  home=$(make_home missing "$HOST" other.example.test)
  make_token "$home" "$HOST" 120
  out=$(run "$home" preflight); rc=$?
  expect_code 1 "$rc" "expiring and missing hosts must fail"
  case "$out" in *"$HOST"*"other.example.test"*) ;; *) fail "one line must name both hosts: $out" ;; esac
  [ "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" = 1 ] || fail "expected one line: $out"
  pass "preflight: a missing token and an expiring token fail with one line naming both"
}

test_newest_token_wins_and_token_not_printed() {
  local home out rc
  home=$(make_home newest "$HOST")
  make_token "$home" "$HOST" -100
  make_token "$home" "$HOST" 7200
  out=$(run "$home" preflight); rc=$?
  expect_code 0 "$rc" "newest valid token must win over an expired sibling"
  home=$(make_home leak "$HOST")
  make_token "$home" "$HOST" -100
  out=$(run "$home" preflight)
  case "$out" in *eyJ*) fail "token leaked: $out" ;; esac
  pass "preflight: newest token wins and token bytes are never printed"
}

test_message_names_mapped_login_url() {
  local home out rc
  home=$(make_home mapped other.example.test)
  printf '%s  %s  # shares the quarry app\n' "-$HOST" "https://$HOST" >> "$home/config/cf-access-hosts"
  out=$(run "$home" preflight); rc=$?
  expect_code 1 "$rc" "both hosts must need a login"
  case "$out" in *"-$HOST (cloudflared access login https://$HOST)"*) ;; *) fail "mapped host must print its login URL: $out" ;; esac
  case "$out" in *"https://-$HOST"*) fail "mapped host printed its token-file name as a URL: $out" ;; esac
  case "$out" in *"other.example.test (cloudflared access login https://other.example.test)"*) ;; *) fail "unmapped host must default to https://<host>: $out" ;; esac
  make_token "$home" "-$HOST" 7200
  out=$(run "$home" preflight)
  case "$out" in *"-$HOST"*) fail "a fresh token under the token-file name must satisfy the mapped host: $out" ;; esac
  pass "preflight: a mapped host prints its login URL, an unmapped host prints https://<host>"
}

test_garbage_token_counts_as_missing() {
  local home rc
  home=$(make_home garbage "$HOST")
  printf 'not-a-jwt\n' > "$home/tokens/$HOST-abc-token"
  run "$home" preflight >/dev/null; rc=$?
  expect_code 1 "$rc" "unreadable token must need a login"
  pass "preflight: an unreadable token needs a login"
}

test_no_host_file_is_silent() {
  local home out rc
  home="$TMP_ROOT/nohosts"; mkdir -p "$home/state" "$home/config"
  out=$(run "$home" preflight); rc=$?
  expect_code 0 "$rc" "no host list must pass"
  out=$(run "$home" check)
  [ -z "$out" ] || fail "no host list printed: $out"
  pass "preflight: no config/cf-access-hosts means nothing to check"
}

test_check_wakes_once_then_clears() {
  local home out
  home=$(make_home once "$HOST")
  out=$(run "$home" check)
  case "$out" in *"log in to $HOST"*) ;; *) fail "first check must report: $out" ;; esac
  out=$(run "$home" check)
  [ -z "$out" ] || fail "second check must stay silent: $out"
  make_token "$home" "$HOST" 7200
  out=$(run "$home" check)
  [ -z "$out" ] || fail "clean sweep printed: $out"
  rm -f "$home"/tokens/*
  out=$(run "$home" check)
  case "$out" in *"log in to $HOST"*) ;; *) fail "a fresh expiry must report again: $out" ;; esac
  pass "check: reports one login ask per expiry and re-arms after a clean sweep"
}

test_arm_registers_and_disarm_removes() {
  local home out
  home=$(make_home arm "$HOST")
  out=$(run "$home" arm) || fail "arm failed: $out"
  [ -x "$home/state/cf-access.check.sh" ] || fail "shim missing"
  [ -f "$home/state/cf-access.check-trust" ] || fail "trust binding missing"
  out=$(run "$home" disarm)
  [ ! -e "$home/state/cf-access.check.sh" ] && [ ! -e "$home/state/cf-access.check-trust" ] || fail "disarm left files"
  pass "arm/disarm: the shim is bound to the watcher and removed again"
}

test_brief_carries_preflight_only_when_hosts_listed() {
  local home brief
  home=$(make_home brief "$HOST")
  FM_HOME="$home" "$ROOT/bin/fm-brief.sh" cf-on firstmate --mode no-mistakes >/dev/null 2>&1 || fail "brief failed"
  brief="$home/data/cf-on/brief.md"
  assert_grep 'fm-cf-access-preflight.sh' "$brief" "brief lacks the preflight step"
  assert_grep 'blocked [key=cf-access]' "$brief" "brief lacks the shared blocker key"
  rm "$home/config/cf-access-hosts"
  FM_HOME="$home" "$ROOT/bin/fm-brief.sh" cf-off firstmate --mode no-mistakes >/dev/null 2>&1 || fail "brief failed"
  assert_no_grep 'fm-cf-access-preflight.sh' "$home/data/cf-off/brief.md" "brief carries preflight without hosts"
  FM_HOME="$(make_home brief2 "$HOST")" "$ROOT/bin/fm-brief.sh" cf-lo firstmate --mode local-only >/dev/null 2>&1 || fail "brief failed"
  assert_no_grep 'fm-cf-access-preflight.sh' "$TMP_ROOT/brief2/data/cf-lo/brief.md" "non-no-mistakes brief carries preflight"
  pass "fm-brief: the preflight step appears only for no-mistakes ships in a home that lists hosts"
}

test_preflight_passes_with_fresh_token
test_preflight_fails_for_missing_and_expiring
test_newest_token_wins_and_token_not_printed
test_message_names_mapped_login_url
test_garbage_token_counts_as_missing
test_no_host_file_is_silent
test_check_wakes_once_then_clears
test_arm_registers_and_disarm_removes
test_brief_carries_preflight_only_when_hosts_listed
