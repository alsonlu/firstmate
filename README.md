# firstmate (personal fork)

This is a personal fork of [Firstmate](https://github.com/kunchenguid/firstmate) by Kun Chen, published under the same MIT license. Firstmate is a supervisor agent that dispatches and watches a fleet of coding workers across your projects. Everything the [upstream README](https://github.com/kunchenguid/firstmate#readme) describes still applies here.

The fork also ships two companion projects, [second-brain](https://github.com/alsonlu/second-brain) and [Chartroom](https://github.com/alsonlu/chartroom). Both are optional, and firstmate runs without them.

## Install

Firstmate has no app to install. The cloned repository is the whole program: `AGENTS.md`, the bundled skills, and the helper scripts that your coding agent follows.

### Requirements

- A supported agent harness, such as Claude Code, Grok or Pi. The upstream README lists every verified harness and its setup.
- Git, and the GitHub CLI signed in with `gh auth login`.
- A terminal backend for the workers. `tmux` is the reference backend and needs no setup. This fork's own sessions run on Herdr; see "If you use Herdr" below.

On first launch, firstmate checks which other tools it needs and asks before it installs or upgrades anything.

### Clone and launch

```sh
gh auth login
git clone https://github.com/alsonlu/firstmate
cd firstmate
quarry claude
```

`quarry claude` launches Claude Code through Peloton's Bedrock credentials. Outside Peloton, run plain `claude`, or replace it with your harness's launch command. Grok needs `grok --trust` once per clone so the project hooks load. Upstream's [Quick Start](https://github.com/kunchenguid/firstmate#install-and-launch) gives the launch command for each harness.

Then tell firstmate what to build, in plain words, for example "clone my repo and add a retry to the upload function". It checks its toolchain, clones the project under `projects/`, and starts isolated workers.

### If you use Herdr

Herdr is a terminal app that shows each worker as its own pane, with native busy, idle and blocked state. There are two products with similar names, and the setting you need depends on which one you run:

- **Herdr app (herdr-core, the `hc` command).** Put `hc` in `config/backend`, or launch with `FM_BACKEND=hc`. Install the core with `bin/fm-install-hc.sh`. Run firstmate from a terminal inside the app so it is auto-detected, and workers appear as terminals in the same window. Workers can be stopped and relaunched in place. Setup and limits: [docs/hc-backend.md](docs/hc-backend.md).
- **The `herdr` multiplexer (protocol 14 or newer).** Put `herdr` in `config/backend`. Setup and limits: [docs/herdr-backend.md](docs/herdr-backend.md).

The two do not share sockets or ids, and upstream does not treat either as an upgrade of the other. Without a `config/backend` file, firstmate uses `tmux`. If a backend is missing or too old, spawning stops and names the problem instead of switching backends.

The other backends each have a setup page: [tmux](docs/tmux-backend.md), [Zellij](docs/zellij-backend.md), [Orca](docs/orca-backend.md), [cmux](docs/cmux-backend.md), [Paseo](docs/paseo-backend.md), [Rex](docs/rex-backend.md), [T3 Code](docs/t3code-backend.md) and [Tern](docs/tern-backend.md).
Settings are in [docs/configuration.md](docs/configuration.md), the stuck-worker alarm in [docs/wedge-alarm.md](docs/wedge-alarm.md), and secondmates on other machines in [docs/remote-secondmates.md](docs/remote-secondmates.md).

### Optional companions

- **Scheduled checks.** Run `local-jobs/install.sh` from the clone. It is described under Scheduled jobs below.
- **second-brain.** A small local notebook of what is true about your work, which firstmate reads for the portfolio tag on each task. Clone [second-brain](https://github.com/alsonlu/second-brain) and run its `scripts/sb-install.sh`. It links six skills into `~/.claude/skills/`, adds one session-start hook, and creates an empty store. Its README lists exactly what the installer touches and how to remove it.
- **Chartroom.** A local web board at `http://127.0.0.1:4391/` that shows where each firstmate task stands. Clone [Chartroom](https://github.com/alsonlu/chartroom) and run `bin/chartroom serve`. It reads your firstmate home and, when present, the second-brain store, and it needs Python 3.9 or later.

Install second-brain first if you want both, because Chartroom groups work by the second-brain portfolio.

To set up both in one step, run `local-jobs/setup-companions.sh` from the clone. It clones second-brain and Chartroom next to this clone, runs second-brain's installer, and prints the command that starts Chartroom. It needs `git`, `jq`, Python 3.9 or later, and a git name and email (`git config --global user.name` and `user.email`), and it stops with the missing item named if any is absent. Run it with `--dry-run` to see what it would do, or `--no-chartroom` to set up second-brain alone. Running it again changes nothing. Each companion also installs on its own, and second-brain works in plain Claude Code without firstmate.

### Bring your own second brain

The second-brain store is just a folder with a `CLAUDE.md` root page and a `projects/` directory, so each person keeps their own and nothing about yours is baked into firstmate.

- The session-start loader reads the folder named by `SB_WORKSPACE`, and falls back to `~/Documents/workspace/second-brain`.
- Chartroom reads the folder named by `CHARTROOM_STORE`, with the same fallback.
- To start fresh, run `scripts/sb-init-workspace.sh` from the second-brain clone. It creates an empty store.
- To reuse an existing one, point both variables at it. Tasks are tagged by the project slugs in its root page, and an unknown slug shows up under Not in a portfolio project.

Set the two variables in your shell profile if the store lives anywhere other than the default path.

### Your first hour

Once firstmate is running, you talk to it in plain words and it hands the work to helpers. You never need its commands.

**What to say first**

1. Name a project and one small job: "Clone github.com/you/yourrepo and add a retry to the upload function." Firstmate registers the project, then starts a helper in its own copy of the code, so your working folder stays untouched.
2. Ask "what's in flight?" at any time. Firstmate answers from its records, not from memory.
3. Say "stop" or "change the plan" in the same chat if you change your mind. Firstmate passes it on to the helper.

Firstmate never merges a pull request without your word, and it asks before it installs anything.

**What a task looks like on the Chartroom board**

Open http://127.0.0.1:4391/ after starting Chartroom. Each task is one card in a row for its project. The card shows a track of stages, with the stage it is at lit up and the stages ahead greyed out. The colour says who acts next: the helper, firstmate, or you. Below the track is a line saying what happens next, and what the helper last said.

Cards sit in one of five columns:

| Column | What it means |
| --- | --- |
| Needs the captain | Waiting for your answer or a login. Look here first. |
| Working | A helper is writing or testing. Nothing for you to do. |
| In review · checks | A pull request is open and automated checks are running. |
| Ready to merge | The work is done and waiting for your word. |
| Done | Merged or landed. |

The Now tab shows the cards that need you at the top. The page refreshes every few seconds, and on a Mac a desktop notification fires when something new needs you.

**How to answer a question**

A card that needs you shows a badge such as Merge call, Worker failed or Login needed, with the question under it. Reply to firstmate in the chat in plain words, such as "yes, go with option B" or "merge it". Firstmate passes your answer to the helper and the card moves on. If your board shows an Answer or Merge button under the card, you can use that instead. It sends the same words to firstmate.

**How to read a status**

- A helper line such as "working" or "done" is what the helper last reported. The card's stage comes from firstmate's records, so trust the stage if the two differ.
- "Blocked" means the helper is stuck and firstmate is already working on it. You only hear about it if it needs you.
- "Done, ready in branch" or "PR ready" means the work is finished and the next move is yours: say "merge it" or ask for changes.
- A card with no movement for a long time is worth a question: "what is the helper on?"
- The Close button on a card asks firstmate to close that task. It does not delete anything.

## What this fork changes

[FORK.md](FORK.md) summarizes every difference from upstream in one page. The sections below describe each one in full.

What follows is only what this fork adds or changes relative to upstream.

## Worker briefs and delivery gates

- **pstack principles are enforced, not suggested.** Every ship and scout brief carries a pstack section naming the skills that apply to that kind of task, and Firstmate's own delegation, decision and merge rules stay above pstack's. A worker's `done` is refused until it writes a report that names each always-applied principle, and `bin/fm-pr-merge.sh` refuses a PR that touches a sensitive path until a blast-radius report names the head about to merge. The away-return brief flags gated tasks with no decision log. The contract lives in `bin/fm-pstack-lib.sh`.
- **Workers can ask the captain questions.** Ships and scouts that find a decision only the captain can make write a numbered question round and keep working on everything not downstream of it, instead of stopping. The answer closes the keyed decision.
- **A grilling skill.** The vendored [grilling](.agents/skills/grilling/SKILL.md) skill (MIT, from mattpocock/skills) has the primary firstmate interview the captain one round at a time before anything is built. Each round is recorded so a restart resumes it, and the confirmed result feeds the next brief.
- **Cloudflare Access sign-in preflight.** `bin/fm-cf-access-preflight.sh` checks token expiry for configured hosts before no-mistakes runs and wakes once when a sign-in is about to lapse, so an expired session no longer fails review runs one lane at a time.

## Dispatch and captain calls

- **Dispatch rules are enforced.** `fm-spawn.sh --rule <n|default>` refuses a harness, model or effort outside the named crew-dispatch rule unless a reason is given with `--dispatch-override`, and the matched rule is recorded in the task's metadata.
- **Tasks are tagged with a second-brain portfolio at dispatch.** `fm-spawn.sh` writes the portfolio tag for each task from `--portfolio`, from the origin task named by `--origin`, or from an `Origin:` line in the backlog body. Follow-up tasks inherit the tag and relaunches keep it. Captain holds copy the nearest tag along the task's origin chain, so held decisions land under the right project.
- **Claude workers start clean.** The Claude launch strips session variables inherited from the primary's own session, so a worker does not run as a child of the primary session.

## Landing and deploys

- **Deploy watch.** After a GitHub PR merges for a project with a deploy probe configured (see [docs/configuration.md](docs/configuration.md)), `bin/fm-deploy-live.sh` polls prod until it contains the merge commit, then fires once. If prod never gets there by the deadline, it wakes firstmate. Its `status` output is the only source for calling a change live.

## Session guards and supervision

- **Primary-session hooks for Claude.** A PreToolUse hook (`bin/fm-session-pretool-check.sh`) refuses a sleep of 30 seconds or more in a primary session and points at the armable wait instead, and refuses re-running `lavish-axi` on a file that already has a live review session, giving its URL. A UserPromptSubmit hook (`bin/fm-status-prompt-hook.sh`) adds current state for tasks a message names or asks about, so status answers come from the record rather than memory. Both are registered in `.claude/settings.json` and allow on any failure.
- **A question to the captain needs a board card.** With `config/chat-question-guard` present, a Stop hook (`bin/fm-chat-question-guard.sh`) blocks a turn end once when the reply asks the captain for a decision and no Chartroom card or captain hold was created that turn, and points at `fm-captain-hold.sh --origin` with a question round. It does not block when the board is unreachable or any step fails. [docs/configuration.md](docs/configuration.md) describes the gate.
- **Keep-awake while work is in flight.** The watcher holds a single `caffeinate -i` while a non-secondmate task or away record exists, so macOS idle sleep cannot kill workers' background shells while firstmate is parked. A config flag turns it off.
- **Doorbell delivery is confirmed.** A steer's doorbell that stays unsubmitted in a worker's composer is re-submitted a bounded number of times, and a still-held one is marked so the watcher escalates it on its next poll.
- **Quieter wakes.** A worker's own open decision, or a task with a live board listener, no longer re-alarms as stale on every pass. Stale alarms found in one sweep close a single watcher cycle. Open decisions already shown in full and unchanged fold into one count line on ordinary drains, with `--full-decisions` printing every one; after a watcher re-arm the next drain prints every one again, as upstream does.
- **Clearer refusal.** A held task refused at dispatch names the captain-hold answer step that releases it.
- **hc workers can be stopped and relaunched.** On the hc backend that the Herdr app uses, `bin/fm-control.sh exit` and `relaunch` now work, so a worker whose context has grown large can be replaced by a fresh one in the same terminal and local copy. The agent-state reading checks the kernel's foreground process group on the terminal instead of trusting hc's own foreground report, which lags a launch by about 400ms. A terminal that hc no longer knows still refuses both verbs; [docs/hc-backend.md](docs/hc-backend.md) lists the limits.

## Speed and test tooling

- **Faster fleet snapshot.** `bin/fm-fleet-snapshot.sh` refills worker slots as workers exit instead of waiting per batch and reads each record with fewer processes. Output is unchanged.
- **Cheaper `--changed` test selection.** `bin/fm-test-run.sh --changed` scans the suite once per name, which cuts a shared-library change from minutes to seconds on macOS. Its default base is local `main` when that descends from upstream's, so a fork's own commits are not charged to every branch.
- **Hermetic test fixtures.** Fixture repositories ignore a worker's inherited git hooks path, which had added 25-30% to some suites. A few fork-only coverage hints and one mock fix keep the existing guards green.

## Scheduled jobs

The captain's recurring jobs are tracked in `local-jobs/` so a rebuilt home gets them back.
Each one is a home-local watcher check that prints a single wake line when it is due and nothing otherwise.

- **backlog-pr-sync** - once a day, names open backlog items whose PR has merged or closed so firstmate syncs them.
- **context-watch** - on every watcher pass, flags a worker whose context passed 250k tokens at hand-back, or a scout that compacted twice since its last hand-back.
- **sb-daily-sync** - daily after 08:00 local, wakes firstmate to run `/sb-sync` across the second-brain projects.
- **weekly-efficiency** - Fridays after 14:00 local, or later that week if missed, wakes firstmate to run the `/weekly-review` plugin from `pelotoncycle/claude-weekly-review` (efficiency, correctness, lessons), append the firstmate-only section from `data/tools/efficiency-report.py` (per-model ship table, most review rounds, workers / validation pipeline / main token split) to one report at `data/efficiency/<week>.md`, then run `/stow`. If the plugin is missing the wake line says to install it with the README's two commands. The tool ships in `local-jobs/tools/`.
- **cf-access** - runs `bin/fm-cf-access-preflight.sh check` so a Cloudflare Access sign-in about to lapse wakes firstmate.
- **contributions** - runs `bin/fm-contributions.sh poll` for the contribution watcher.

Run `local-jobs/install.sh` from the home's checkout to copy the checks into `state/` and register each with `bin/fm-check-register.sh`.
It also copies the efficiency tool into `data/tools/`.
Set `FM_HOME` to install into a different home.
Re-running changes nothing once the copies match.
A differing existing copy is left alone and reported, and `--force` overwrites it.
Stamp files such as `.sb-daily-sync-done` and `.weekly-efficiency-done` are runtime records and stay out of the repository.

## Staying current with upstream

The fork merges upstream's `main` instead of rebasing onto it, so both histories stay connected and the next sync only meets new conflicts.
In a clone of this fork, `origin` is the fork, and upstream is added for fetching only with `git remote add upstream https://github.com/kunchenguid/firstmate`.
A sync fetches `upstream`, merges `upstream/main` into a branch cut from the fork's `main`, and lands that branch through a pull request.

The fork's README replaces upstream's, so any upstream README edit conflicts on every sync. Keep this file when resolving it, and read upstream's README for anything new there.

## Documentation

Which audience each document serves, and where a new fact belongs, is set in [docs/documentation-audiences.md](docs/documentation-audiences.md).
