#!/usr/bin/env bash
set -u
STATE=$(cd "$(dirname "$0")" && pwd)
week=$(date +%G-W%V)
[ "$(date +%u)" -ge 5 ] || exit 0
[ "$(date +%u)" -eq 5 ] && [ "$(date +%H)" -lt 14 ] && exit 0
[ "$(cat "$STATE/.weekly-efficiency-done" 2>/dev/null)" = "$week" ] && exit 0
echo "weekly-efficiency due $week: run data/tools/efficiency-report.py 7 > data/efficiency/$week.md, run /stow for correctness lessons, report the top 2-3 cost and quality levers to the captain (change nothing), then write $week to state/.weekly-efficiency-done"
