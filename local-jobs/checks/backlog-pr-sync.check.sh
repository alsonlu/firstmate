#!/bin/bash
set -u
STATE=$(cd "$(dirname "$0")" && pwd)
H=$(dirname "$STATE")
stamp=$H/state/backlog-pr-sync.last
today=$(date +%F)
[ "$(cat "$stamp" 2>/dev/null)" = "$today" ] && exit 0

pairs=$(awk '
  /^## Done/ { exit }
  /^- \[ \] / { id = $4 }
  id != "" {
    s = $0
    while (match(s, /https:\/\/github\.com\/[^\/ ]+\/[^\/ ]+\/pull\/[0-9]+/)) {
      print id " " substr(s, RSTART, RLENGTH); s = substr(s, RSTART + RLENGTH)
    }
  }
' "$H/data/backlog.md")
for f in "$H"/state/*.meta; do
  id=$(basename "$f" .meta)
  grep -q -E "^- \[ \] $id " "$H/data/backlog.md" || continue
  url=$(sed -n 's/^pr=//p' "$f" | head -1)
  case $url in https://github.com/*/pull/*) pairs="$pairs
$id $url" ;; esac
done
pairs=$(printf '%s\n' "$pairs" | awk 'NF == 2' | sort -u)
[ -z "$pairs" ] && { echo "$today" > "$stamp"; exit 0; }

q="query {"; n=0
while read -r id url; do
  path=${url#https://github.com/}; owner=${path%%/*}; rest=${path#*/}; repo=${rest%%/*}; num=${url##*/}
  q="$q p$n: repository(owner: \"$owner\", name: \"$repo\") { pullRequest(number: $num) { state } }"
  n=$((n + 1))
done <<< "$pairs"
q="$q }"
out=$(timeout 20 gh api graphql -f query="$q" 2>/dev/null) || exit 0

found=""; n=0
while read -r id url; do
  state=$(jq -r ".data.p$n.pullRequest.state // empty" <<< "$out")
  case $state in MERGED|CLOSED) found="$found $id=$url($state)" ;; esac
  n=$((n + 1))
done <<< "$pairs"
echo "$today" > "$stamp"
[ -n "$found" ] && echo "backlog-pr-sync: open items with merged or closed PRs:$found"
exit 0
