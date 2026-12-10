#!/usr/bin/env bash
set -u
WT=/Users/alson.lu/.no-mistakes/worktrees/3f4dc30c9cf7/01M9GSW4VVPPGJH9W5G3EPA2RS
LAB=$(mktemp -d "${TMPDIR:-/tmp}/fm-lab.XXXXXX")
"$WT/bin/fm-lab-home.sh" create "$LAB" >/dev/null
cp "$WT/.tasks.toml" "$LAB/.tasks.toml"
printf '## In flight\n\n## Queued\n\n## Done\n' > "$LAB/data/backlog.md"
mkdir -p "$LAB/fakebin"; for b in tmux treehouse no-mistakes gh gh-axi; do printf '#!/bin/sh\nexit 0\n' > "$LAB/fakebin/$b"; chmod +x "$LAB/fakebin/$b"; done
meta() { printf 'window=firstmate:fm-%s\nkind=%s\nmode=%s\nharness=claude\nproject=%s/projects/sample\nworktree=%s/projects/missing-%s\nspawn_gen=lab-%s\n' "$1" "${2:-scout}" "${2:-scout}" "$LAB" "$LAB" "$1" "$1" > "$LAB/state/$1.meta"; }
run() { echo; echo "\$ ${*#$WT/}"; ( cd "$LAB" && env -u FM_ROOT_OVERRIDE -u FM_STATE_OVERRIDE -u FM_DATA_OVERRIDE -u FM_CONFIG_OVERRIDE FM_HOME="$LAB" "$@" ); echo "[exit $?]"; }
cards() { echo; echo "\$ fm-bearings-snapshot.sh --json | captain-hold cards"; ( cd "$LAB" && PATH="$LAB/fakebin:$PATH" FM_HOME="$LAB" FM_BEARINGS_NOW=2026-12-10T12:00:00Z "$WT/bin/fm-bearings-snapshot.sh" --json 2>/dev/null | jq -c '[.decisions_open[] | select(.verb=="captain-hold") | .id]' ); }
CH="$WT/bin/fm-captain-hold.sh"
O=ai-impact-design C=ai-impact-build-calls
echo "# lab home: $LAB"
echo "## Scenario A: replay of the 2026-12-10 incident"
run tasks-axi add $O "Investigate AI impact design" --kind scout --repo sample --start
meta $O
printf 'needs-decision [at=1] [key=questions-1]: questions file=%s/data/%s/questions-1.md\n' "$LAB" $O > "$LAB/state/$O.status"
mkdir -p "$LAB/data/$O"
run "$CH" hold $O --reason "captain must answer the question round"
run "$CH" complete $O $O
run "$CH" hold $C --title "Answer the AI impact question round" --reason "captain must answer the question round" --repo sample --origin $O
run "$CH" complete $O $C
cards
run "$CH" complete $O $C --clear-origin-hold
cards
run "$CH" open $O
run "$CH" open $C
run "$CH" complete $O $C --clear-origin-hold
run "$CH" verify $O
echo; echo "## Scenario B: --clear-origin-hold refuses with no carrying call"
O2=solo-review
run tasks-axi add $O2 "Review solo" --kind scout --repo sample --start
meta $O2; : > "$LAB/state/$O2.status"
run "$CH" hold $O2 --reason "captain must choose"
run "$CH" complete $O2 --none --clear-origin-hold
run "$CH" hold unrelated-call --title "Unrelated" --reason "captain decides else" --repo sample
run "$CH" complete $O2 unrelated-call --clear-origin-hold
run "$CH" open $O2
echo; echo "## Scenario C: round-2 adversarial (answered round-1 call must not qualify)"
O3=rounds-review C3=rounds-review-calls-1
run tasks-axi add $O3 "Two-round review" --kind scout --repo sample --start
meta $O3; : > "$LAB/state/$O3.status"
run "$CH" hold $C3 --title "Round one" --reason "captain answers round one" --repo sample --origin $O3
run "$CH" complete $O3 $C3
printf 'Proceed with round two\n' > "$LAB/r1.txt"
run "$CH" answer $C3 --decision-file "$LAB/r1.txt"
run "$CH" hold $O3 --reason "captain answers round two"
run "$CH" complete $O3 $C3 --clear-origin-hold
run "$CH" open $O3
echo; echo "## Scenario D: legitimate gated-ship hold gets no warning and stays held"
S=merge-ship
run tasks-axi add $S "Ship merge" --kind ship --repo sample --start
meta $S ship
printf 'needs-decision [at=1] [key=questions-1]: q\nresolved [at=2] [key=questions-1]: merge when green\n' > "$LAB/state/$S.status"
run "$CH" hold $S --reason "merge the PR?"
run "$CH" open $S
run "$CH" complete $S --none
run "$CH" open $S
cards
echo; echo "# teardown"; rm -rf "$LAB"; echo "removed $LAB"
