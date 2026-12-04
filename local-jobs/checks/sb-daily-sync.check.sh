#!/usr/bin/env bash
set -u
STATE=$(cd "$(dirname "$0")" && pwd)
today=$(date +%Y-%m-%d)
[ "$(date +%H)" -ge 8 ] || exit 0
[ "$(cat "$STATE/.sb-daily-sync-done" 2>/dev/null)" = "$today" ] && exit 0
echo "sb-daily-sync due $today: run /sb-sync for all second-brain projects, then write $today to state/.sb-daily-sync-done"
