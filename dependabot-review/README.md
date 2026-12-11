# dependabot-review

A weekly job that reviews open Dependabot PRs on my personal repos with headless Claude Code, merges the safe ones, fixes easy breakages, splits mixed groups and flags everything else to Todoist.

In scope: repos owned by my account, not forks, not archived, with a `.github/dependabot.yml`. This is re-checked on every run.

## Layout

- `cleanup-archived`: one-off Phase 0 clean-up of Dependabot PRs on archived repos.
- `config-prs`: Phase 1, opens a PR per repo aligning its Dependabot config with `templates/`.
- `run`: scheduler entry point with the run guard, failure and staleness alerts, and logging.
- `review-all`: reviews every open Dependabot PR, one at a time.
- `review-pr`: reviews one PR and carries out the outcome.
- `prompts/`, `verdict-schema.json`: what Claude is asked and must return.
- `config.sh`: dry-run flag, model, caps, cooldown and Todoist IDs. The 10-day staleness limit is set in `nix/home.nix`.
- `nix/home.nix`: tools, plus the hourly launchd agent.

## Setup

Enabling `enableDependabotReview` for a host, then running `./setup.sh <host>` or `dp`, installs the tools and the hourly trigger, then runs `setup-secrets`. That script prompts you to log in to the Claude CLI and for any token not yet in the keychain; run it again any time to finish anything you skipped. Create the tokens first:

- GitHub: a fine-grained token. Set the resource owner to your account and give it access to all repos, with these permissions:
  - Contents, Pull requests: read and write
  - Actions: read and write, to re-run jobs that hit a runner problem
  - Checks, Commit statuses: read

  Don't grant Administration or Workflows.
- Todoist: your API token, from Settings, Integrations, Developer.

They're stored as `dependabot-review-github` and `dependabot-review-todoist`, in the keychain.

The dotfiles install the `claude` CLI at `~/.local/bin/claude`, which is the path the job uses.

## How it runs

The trigger fires hourly, at login and after waking. `run` exits straight away unless no run has succeeded since the most recent Friday 20:00 local time, the network is up and no other run holds the lock. It records each success and failure with `job-health` (see `modules/agents-status.nix`). A failed run sends a macOS notification, at most once a day. If the last success is more than 10 days old, `run` also sends a notification and creates a Todoist task, and `agents-status` reports the job as overdue when a shell starts.

For each PR, `review-pr` checks out the head commit and runs `claude -p` with a pinned model, turn and spend caps, and an allowlist of tools. Claude gets no GitHub or Todoist token and no MCP servers. Builds and tests run through a wrapper that starts a container in a dedicated colima VM. Only `~/.local/state/dependabot-review/work` is mounted into that VM, so containers can't see your home directory, keychain or SSH keys.

Before the review, `review-pr` waits for CI. The checks that gate merging are the base branch's required checks or, in a repo without any, every check on the commit, once all its workflows have finished. If a workflow run had a runner problem, meaning a job was cancelled or failed without running a step, its failed jobs are re-run once. If CI still fails and the PR is behind its base, `review-pr` merges the base into it and waits for CI again, since the failure is often one the base has since fixed.

Claude returns a verdict: merge, fix, split or flag. `review-pr` then checks it against fixed rules before acting:

- It only merges when every gating check passes on the reviewed commit. If the base requires branches to be up to date and the PR is behind, it first merges the base in and waits for the checks to pass again. A commit with no checks at all is never merged.
- Fixes may not touch manifests, lockfiles or `.github`, delete files, add ignore or allow annotations, or remove test assertions. They can also cover CI breakages unrelated to the update, such as a new toolchain lint, with one commit per cause.
- Splits may only change manifests and lockfiles that the original PR changed.

A revision that has already been reviewed is skipped, using a hidden marker in the PR comment. Todoist tasks are deduplicated by PR URL, and at the end of each run, tasks whose PR has been merged or closed are completed.

State, logs (kept for 28 days) and checkouts live in `~/.local/state/dependabot-review/`. The time of the last success is kept by `job-health`, in `~/.local/state/job-health/dependabot-review/`.

## Running by hand

```sh
./review-pr --preview owner/repo 123  # review one PR; print actions instead of taking them
./review-pr owner/repo 123            # review one PR, honouring DRY_RUN
./review-pr --live owner/repo 123     # review one PR and act on it, even while DRY_RUN is on
./review-pr --again owner/repo 123    # review one PR even if its head was already reviewed
./run --force                         # full run now, ignoring the weekly guard
```

These read the tokens from the keychain and start the VM if needed. `review-pr` refuses to run while a scheduled run is in progress.

`cleanup-archived` and `config-prs` use your normal `gh` login, since they need admin rights or the `workflow` scope. `config-prs --dry-run` prints the diffs without opening PRs.

## Dry run

`DRY_RUN=true` in `config.sh` makes the job comment its verdict, label flagged PRs and create Todoist tasks, but never merge, push or open PRs. Set it to `false` and rebuild to go live, since the job runs from the Nix store copy. Dry-run and live reviews leave different markers, so going live re-reviews PRs that only had a dry-run verdict.
