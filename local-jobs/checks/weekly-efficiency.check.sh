#!/usr/bin/env bash
set -u
STATE=$(cd "$(dirname "$0")" && pwd)
week=$(date +%G-W%V)
[ "$(date +%u)" -ge 5 ] || exit 0
[ "$(date +%u)" -eq 5 ] && [ "$(date +%H)" -lt 14 ] && exit 0
[ "$(cat "$STATE/.weekly-efficiency-done" 2>/dev/null)" = "$week" ] && exit 0
echo "weekly-efficiency due $week: if 'claude plugin list' does not show weekly-review@claude-weekly-review, install it first with 'claude plugin marketplace add pelotoncycle/claude-weekly-review' then 'claude plugin install weekly-review@claude-weekly-review' and do not skip the correctness section; run /weekly-review report-only (the plugin writes ~/.claude/weekly-review/$week.md); copy that report to data/efficiency/$week.md and append the firstmate-only section with 'data/tools/efficiency-report.py 7 >> data/efficiency/$week.md'; run /stow; report the top 2-3 efficiency and correctness levers to the captain (change nothing); then write $week to state/.weekly-efficiency-done"
