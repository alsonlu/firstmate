#!/usr/bin/env bash
set -u

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
FM_HOME=${FM_HOME:-$ROOT}
STATE=$FM_HOME/state
TOOLS=$FM_HOME/data/tools
FORCE=0
[ "${1:-}" = --force ] && FORCE=1
case "${1:-}" in "" | --force) ;; *) echo "usage: install.sh [--force]" >&2; exit 2 ;; esac

sha() {
  if command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1"; else sha256sum "$1"; fi | awk '{print $1}'
}

conflicts=0

place() {
  local src=$1 dest=$2 mode=$3
  if [ -e "$dest" ] && ! cmp -s "$src" "$dest"; then
    if [ "$FORCE" = 1 ]; then
      echo "overwriting differing ${dest#"$FM_HOME"/} (--force)"
    else
      echo "skipped ${dest#"$FM_HOME"/}: differs from local-jobs copy, rerun with --force to overwrite" >&2
      conflicts=$((conflicts + 1))
      return 1
    fi
  fi
  if [ ! -e "$dest" ] || ! cmp -s "$src" "$dest"; then
    cp "$src" "$dest" || return 1
    echo "installed ${dest#"$FM_HOME"/}"
  fi
  chmod "$mode" "$dest"
}

mkdir -p "$STATE" "$TOOLS" || exit 1

place "$ROOT/local-jobs/tools/efficiency-report.py" "$TOOLS/efficiency-report.py" 755

for src in "$ROOT"/local-jobs/checks/*.check.sh; do
  base=$(basename "$src")
  id=${base%.check.sh}
  dest=$STATE/$base
  trust=$STATE/$id.check-trust
  place "$src" "$dest" 700 || continue
  if [ -f "$trust" ] && [ "$(sed -n 2p "$trust")" = "$(sha "$dest")" ]; then
    echo "unchanged $id"
    continue
  fi
  FM_HOME=$FM_HOME "$ROOT/bin/fm-check-register.sh" "$id" || conflicts=$((conflicts + 1))
done

[ "$conflicts" = 0 ]
