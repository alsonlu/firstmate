#!/usr/bin/env bash
set -u

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
PARENT=${COMPANIONS_DIR:-$(dirname "$ROOT")}
OWNER=${COMPANIONS_OWNER:-alsonlu}
DRY=0
WITH_CHARTROOM=1

usage() {
  cat <<'EOF'
usage: setup-companions.sh [--dry-run] [--no-chartroom]

Clones second-brain and Chartroom next to this firstmate clone, then runs
second-brain's installer. Nothing is installed outside the second-brain
installer's own changes, which it lists with its own --dry-run.

  --dry-run       print what would happen and change nothing
  --no-chartroom  set up second-brain only

Environment:
  COMPANIONS_DIR    where to clone (default: the folder holding this clone)
  COMPANIONS_OWNER  GitHub owner to clone from (default: alsonlu)
EOF
}

for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY=1 ;;
    --no-chartroom) WITH_CHARTROOM=0 ;;
    -h | --help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
  esac
done

need() {
  command -v "$1" >/dev/null 2>&1 || { echo "missing: $1 ($2)" >&2; missing=1; }
}

missing=0
need git "install git"
need jq "install jq with your package manager"
if [ "$WITH_CHARTROOM" = 1 ]; then need python3 "Chartroom needs Python 3.9 or later"; fi

if [ -z "$(git config --global user.name 2>/dev/null)" ] || [ -z "$(git config --global user.email 2>/dev/null)" ]; then
  echo "missing: git user.name and user.email (second-brain commits to its own local store)" >&2
  echo "  git config --global user.name \"Your Name\"" >&2
  echo "  git config --global user.email \"you@example.com\"" >&2
  missing=1
fi

[ "$missing" = 0 ] || exit 1

clone() {
  local name=$1 dest=$PARENT/$1
  if [ -d "$dest/.git" ]; then
    echo "exists:  $dest"
    return 0
  fi
  if [ -e "$dest" ]; then
    echo "refusing: $dest exists and is not a git clone" >&2
    return 1
  fi
  if [ "$DRY" = 1 ]; then
    echo "would clone: https://github.com/$OWNER/$name -> $dest"
    return 0
  fi
  git clone --quiet "https://github.com/$OWNER/$name" "$dest" || return 1
  echo "cloned:  $dest"
}

clone second-brain || exit 1
if [ "$WITH_CHARTROOM" = 1 ]; then clone chartroom || exit 1; fi

if [ "$DRY" = 1 ]; then
  if [ -x "$PARENT/second-brain/scripts/sb-install.sh" ]; then
    "$PARENT/second-brain/scripts/sb-install.sh" --dry-run
  else
    echo "would run: $PARENT/second-brain/scripts/sb-install.sh"
  fi
  exit 0
fi

"$PARENT/second-brain/scripts/sb-install.sh" || exit 1

echo
echo "second-brain is installed. Start a new Claude Code session to load its root page."
if [ "$WITH_CHARTROOM" = 1 ]; then
  echo "Chartroom is cloned. Start it with: $PARENT/chartroom/bin/chartroom --home $ROOT serve"
  echo "Then open http://127.0.0.1:4391/"
fi
