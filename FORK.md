# How this fork differs from upstream

This is a personal fork of [Firstmate](https://github.com/kunchenguid/firstmate). Everything in the upstream README still applies. This page lists only what is different, in one place. The [README](README.md) describes each item in full.

Measured against upstream `main`, the fork changes about 104 files: 72 modified and 32 added.

## Changed behavior

| Area | Upstream | This fork |
| --- | --- | --- |
| Voice | Plain first mate | The supervisor speaks as a White House chief of staff and addresses you as "POTUS" in chat. Commits, PRs and briefs stay neutral. |
| Worker briefs | Task-specific instructions | Each brief carries a pstack section, and a worker's `done` is refused until it names the principles it applied. Code ships also need a no-comments pass. |
| Questions | Workers stop at a decision | Workers write a numbered question round, keep working on everything not downstream of it, and the answer closes the decision. |
| Dispatch | Profiles guide the choice | `fm-spawn.sh --rule` refuses a harness, model or effort outside the named rule unless a reason is given. |
| Task tagging | None | Each task carries a second-brain portfolio tag, inherited by follow-ups and by captain holds. |
| Merge safety | Green checks | A PR touching a sensitive path is refused until a blast-radius report names the head about to merge. |
| Deploys | Merge is the end | A deploy watch polls prod until it contains the merge commit, and wakes you if it never does. |
| hc backend | Workers cannot be relaunched | `fm-control exit` and `relaunch` work, so an oversized worker is replaced in the same terminal. |
| Session hooks | None | A long sleep is refused in favor of the armable wait, a live review board is never reopened, status questions are answered from the record, and an opt-in guard stops a question to you that has no card on Chartroom. |
| Wake handling | Repeats unchanged alarms | Unchanged open decisions fold into one count, and one sweep's stale alarms close a single cycle. |
| Speed | Per-batch worker slots | The fleet snapshot refills slots as workers exit, and `--changed` test selection scans once per name. |
| Keep-awake | None | The watcher holds `caffeinate -i` while work is in flight on macOS. |

## Added

- **Skills:** a grilling interview skill, vendored from mattpocock/skills (MIT).
- **Scheduled jobs in `local-jobs/`:** backlog PR sync, context watch, daily second-brain sync, Friday efficiency review, Cloudflare Access sign-in check and a contribution poll. `local-jobs/install.sh` registers them.
- **One-step companion setup:** `local-jobs/setup-companions.sh` installs second-brain and Chartroom next to the clone.
- **Cloudflare Access preflight:** `bin/fm-cf-access-preflight.sh` warns before a sign-in lapses.

## Companion projects

Both are optional and live outside this repository.

- **second-brain:** a local notebook of what is true about your work. Each person keeps their own store; see "Bring your own second brain" in the README.
- **Chartroom:** a local board at `http://127.0.0.1:4391/` showing where each task stands, with answer and merge buttons that send the same words to firstmate.

## Not changed

The supervisor contract's safety rules are the same: no merge without your word, no teardown of unlanded work, and no writing into projects. Nothing here is pushed to upstream.
