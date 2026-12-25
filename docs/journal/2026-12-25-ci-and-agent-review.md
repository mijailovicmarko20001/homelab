# 2026-12-25: What the reviewer caught, and CI with an agent review

## Goal

Two items from the [repo tooling track](../plan.md#repo-tooling-track): look back at what the local `repo-consistency-reviewer` caught and missed since 2026-12-08, then decide [ADR-0008](../decisions/0008-agents-in-ci.md) and build CI ([runbook 09](../runbooks/09-ci.md)).

## What happened

### The reviewer, 2026-12-08 to 2026-12-25

It ran 14 times, before almost every commit. The first run failed with "agent type not found": Claude Code loads agents when a session starts, and the agent file had been written in that same session. The other 13 runs produced reports.

What it caught that mattered:

- **A command block that would have wiped the server.** Runbook 03's "useful afterwards" block was tagged `bash`, mixed paths with commands, and ended with `k3s-uninstall.sh`. Pasted whole on hl-node1, it would have taken a snapshot and then removed k3s.
- **Holes in Claude's own permission rules, twice.**
  - `kubectl get secret/NAME -o yaml` slipped past a deny rule written as `kubectl get secret *`.
  - The admin kubeconfig was denied to the Read tool but not to Bash, so `KUBECONFIG=~/.kube/homelab.yaml kubectl delete ...` would have stepped around the read-only identity.

  Both are now deny rules.
- **Steps that pass while doing nothing.**
  - An `/etc/hosts` guard that matched the installer's own line on hl-node2, so the step skipped itself.
  - A removal preview that grepped for `Remv` while `apt-get autoremove --purge` prints `Purg`, so the list before a purge was always empty.
  - `INSTALL_K3S_VERSION="$K3S_VERSION"` being empty in a new SSH session, which installs whatever k3s is current (rule 5).
- **Undo paths that destroy themselves.** Rerunning a `sed -i.bak` step overwrote the backup that the recovery relied on.
- **A commit that linked files it didn't contain** (9281fc6: the runbook, ADR and bootstrap file were still untracked).
- **Drift, every time.** Old IPs (`.49` after Traefik took over), sync-wave tables missing new waves, a phase stated outside `plan.md`, a ticked follow-up nothing had done yet. This was most of every report.

What it missed, found only when the commands ran (from the "what broke" sections of earlier entries):

- A typo in a config key (`START_CHARG_THRESH_BAT0`), which TLP ignores silently.
- `sysctl` and `swapon` not on a normal user's PATH over SSH.
- `sudoedit` opening nano instead of vim, which left the k3s token file empty.
- `daemon-reload` not applying new limits to a slice that's already running.
- The Mac's `LC_CTYPE=UTF-8` crashing Vivado, and `distrobox` failing with `OCI permission denied` only inside an X2Go session.
- The failover script's summary reading the announcer through an API server that was down during the test.

### The pattern

- The reviewer is good at **text against text**: two copies that disagree, a command that's unsafe to paste, a rule with a hole, a guard whose condition is always true.
- It can't see **behaviour**: what a program does with a typo, what a session's environment holds, timing. Only running the verify steps finds those, which is why runbooks have them.
- A few findings were hedged guesses ("as far as I know the chart default is ...") that needed a check against the source before acting on them. It never edited anything, as its instructions say.

That's the case for [ADR-0008](../decisions/0008-agents-in-ci.md)'s split: deterministic checks gate the merge, and the agent comments. Its report is worth reading on every change, but the same diff can get different findings on another run.

### Building CI

- **The gitleaks hook scans nothing in CI.** Its entry is `gitleaks git --pre-commit --staged`, and a CI checkout has nothing staged, so it would always pass. CI skips that hook (`SKIP=gitleaks`) and runs a separate job that scans the whole Git history: 26 commits, no leaks.
- **gitleaks is downloaded with its checksum pinned in the workflow**, not just its version. Renovate can't compute a checksum, so a gitleaks bump will fail the check until the checksum is updated too. The safety is in that failure.
- **Added actionlint** to pre-commit for the new workflow files. It runs shellcheck on `run:` scripts only if shellcheck is installed. GitHub's runners have it and the Mac doesn't, so the same hook would pass locally and fail in CI. Turned off inside actionlint (`-shellcheck=`) to keep both sides the same.
- **The Traefik image tag got a `# renovate:` comment.** Renovate's Helm values manager only finds images written as `repository` plus `tag`, and this override has only the tag.
- **The agent review is built around the token.** The job that runs Claude has a read-only GitHub token and no credentials in `.git/config`. `/proc` is denied, because a process's environment can be read there. The report is checked for the token before a separate job posts it.
- Renovate's own validator accepted the config (`renovate-config-validator --strict`).

## What broke and how I fixed it

- Symptom: the first reviewer run said "agent type not found".
  - Cause: agents are loaded when a Claude Code session starts.
  - Fix: a new session.
- Symptom: yamllint failed on the new agent workflow: a 183-character line.
  - Cause: a long `echo` in the comment header.
  - Fix: split it into two lines.

## Follow-ups

- [ ] Runbook 09: secret scanning and push protection on, `CLAUDE_CODE_OAUTH_TOKEN` secret from the personal Pro account, first pull request, ruleset, Renovate app
- [ ] After a few weeks of PR reviews: is the advisory comment read, and does it find things the local run didn't?
- [ ] Later: an agent summary for Renovate PRs (needs web access, so its own look at prompt injection)
