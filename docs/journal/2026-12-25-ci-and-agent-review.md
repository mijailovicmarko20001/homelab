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

### Running runbook 09

- **Secret scanning and push protection** were turned on with one `gh api` call. The Claude token came from `claude setup-token` with the personal Pro account.
- **Pull request #1 passed all four checks on the first run:** `gitleaks` in 6 s, `pre-commit` in 40 s, the agent review in 1 min 13 s, and the comment.
- **The CI review found drift the local reviewer had missed.** Runbook 00 never installed `gh`, the README didn't mention `.github/`, actionlint was missing from two descriptions, and a follow-up still called cert-manager "runbook 09". All were fixed in the same pull request. A second pair of eyes is useful even when both are the same agent: the CI run saw the whole change at once.
- **Claude Code's own log flagged two deny rules as useless.** `Grep(//proc/**)` and `Glob(//proc/**)` do nothing, because `Read(//proc/**)` already covers every tool that reads files. Removed.
- **Usage reporting** was added to the review. Its first real run: 9 turns, an API-price equivalent of $0.28. How much of the Pro plan's limits that used isn't visible to the job, so the report says so instead of guessing.
- **Pull request #1 was merged as a merge commit,** because the ruleset wasn't on yet. From then on the ruleset allows squash merges only.
- **Renovate's first scan** found all five kinds of dependency (`argocd`, `github-actions`, `kubernetes`, `pre-commit`, `regex`). Its first proposals wait for Monday's schedule: gitleaks v8.30.1 (grouped across the hook and CI, as configured), nginx 1.31.11 (since limited to nginx's stable line, so 1.30.9 instead), Node 26 and the `ubuntu-26.04` runner. The Traefik chart 43.4.0 waits out the 3-day minimum release age.
- **All of them went in the same evening**, one pull request at a time, by ticking their boxes on the dashboard:
  - **nginx 1.30.9 (#4):** Argo CD rolled `hello`'s three pods.
  - **gitleaks v8.30.1 (#5):** its check failed on the old checksum, as designed. The new one came from the release's checksums file and matched a second, independent lookup.
  - **Node 26 (#6):** green. Renovate's pull requests skip the agent review, so its real test was the next own pull request (#9), where the review ran fine on Node 26.
  - **`ubuntu-26.04` runner (#7):** the runner works (`gitleaks` passed on it), but actionlint v1.7.12 predates it and rejected the label. `.github/actionlint.yaml` declares it until a newer actionlint knows it.
  - **Traefik chart 43.4.0 (#8):** merged before its 3 days were up, after checking. It ships Traefik v3.8.3, so the image override came out of the values. Rendered with our values, the new chart without the override gave the same objects as the old chart with it, apart from the `helm.sh/chart` label. I predicted that the label would roll the pods. It didn't: the label is on the Deployment but not on its pod template, which stayed identical, so Kubernetes kept both pods running. My check had matched the label in a later document of the rendered file. Argo CD synced 43.4.0, the pods kept their age, and `hello` and Argo CD answered through `.30` throughout. Lesson: to predict a rollout, compare the Deployment's whole pod template (`.spec.template`) in the old and the new render, not a grep of the whole file. Any change there replaces the pods: labels, image, arguments, resources or annotations. Comparing two renders beats comparing with the live object, which also carries defaults the API server filled in.

## What broke and how I fixed it

- Symptom: `gh run view <run-id> --web` failed with `zsh: no such file or directory: run-id`.
  - Cause: zsh reads `<` as "input from a file", so a placeholder in angle brackets breaks copy-paste.
  - Fix: runbook 09 now looks up run and issue numbers itself, and uses `pr=NUMBER` where only you can choose.

- Symptom: the first reviewer run said "agent type not found".
  - Cause: agents are loaded when a Claude Code session starts.
  - Fix: a new session.
- Symptom: yamllint failed on the new agent workflow: a 183-character line.
  - Cause: a long `echo` in the comment header.
  - Fix: split it into two lines.

## Follow-ups

- [x] Runbook 09: secret scanning and push protection on, `CLAUDE_CODE_OAUTH_TOKEN` secret from the personal Pro account, first pull request, ruleset, Renovate app (done 2026-12-25; see "Running runbook 09" above)
- [ ] After a few weeks of PR reviews: is the advisory comment read, and does it find things the local run didn't?
- [ ] Later: an agent summary for Renovate PRs (needs web access, so its own look at prompt injection)
