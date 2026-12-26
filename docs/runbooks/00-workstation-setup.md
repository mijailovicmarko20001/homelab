# 00: Set up your workstation

Do this once on the computer you work from (a Mac), before anything else and again on any new clone of the repo. It installs the tools that stop secrets from being committed and sets up Claude Code for this repo.

Why: [ADR-0007](../decisions/0007-secret-scanning.md).

**You need:** [Homebrew](https://brew.sh), and a clone of this repo.

All commands below run on your workstation, from the repo root.

## 1. Install the tools

```bash
# on workstation
brew install pre-commit gitleaks jq go gh
```

- `pre-commit` runs checks before every `git commit` (config in `.pre-commit-config.yaml`).
- `gitleaks` finds secrets in text (config in `.gitleaks.toml`).
- `jq` reads JSON; the Claude Code hook needs it (macOS 15+ already ships one).
- `go` lets pre-commit build kubeconform (the Kubernetes manifest check) and actionlint (the GitHub Actions workflow check), at the versions pinned in the config (written with Go 1.27.1).
- `gh` is GitHub's command line: it signs Git in to GitHub, and [runbook 09](09-ci.md) sets up CI with it.

**Verify:**

```bash
# on workstation
pre-commit --version && gitleaks version && jq --version && go version && gh --version
```

All five print a version.

## 2. Turn on the git hook

```bash
# on workstation, from the repo root
pre-commit install
```

**Verify:**

```bash
# on workstation
pre-commit run --all-files
```

Every line ends in `Passed` or `Skipped`. The first run takes a minute or two while pre-commit downloads the pinned hook versions and builds kubeconform and actionlint. kubeconform downloads schemas on every run, so commits that touch manifests need internet. If `fix end of files` or `trim trailing whitespace` says `Failed`, it has already fixed the files; run the command again and it passes.

## 3. Check that a secret really gets blocked

This feeds a freshly generated fake k3s token to gitleaks. Nothing is written to disk.

```bash
# on workstation, from the repo root
printf 'token: K10%s::server:%s\n' "$(openssl rand -hex 32)" "$(openssl rand -hex 16)" \
  | gitleaks stdin --config .gitleaks.toml --no-banner --redact --verbose
echo "exit code: $?"
```

**Verify:** the output says `leaks found: 1`, shows `RuleID: k3s-join-token`, and the exit code is `1`.

## 4. Claude Code settings for this repo

Two settings files live in `.claude/`:

| File | In Git? | What it does |
| --- | --- | --- |
| `.claude/settings.json` | yes | Runs `.claude/hooks/scan-secrets.sh` before every Claude Write or Edit, and blocks it if gitleaks finds a secret. (Files written by shell commands are caught later, by the git hook.) |
| `.claude/settings.local.json` | no (ignored) | Your own permissions: read-only `kubectl` runs without asking; changes to the cluster (`kubectl apply`, `helm install`, ...), reading kubeconfigs and keys, and Bitwarden's CLIs are denied. Also points `KUBECONFIG` at the homelab cluster so Claude never talks to another cluster from this repo; from [runbook 04](04-claude-readonly-access.md) on, at Claude's own read-only kubeconfig. |

On a fresh clone, create the local file from the template and put your macOS user name into the path:

```bash
# on workstation, from the repo root
cp .claude/settings.local.example.json .claude/settings.local.json
sed -i.bak "s#/Users/YOUR_USER/#$HOME/#" .claude/settings.local.json && rm .claude/settings.local.json.bak
```

**Verify:**

```bash
# on workstation
jq -r '.env.KUBECONFIG' .claude/settings.local.json     # prints your real home path
git check-ignore .claude/settings.local.json            # prints the path, so Git ignores it
```

Restart Claude Code (or open `/hooks` once) so it loads the settings.

In an existing clone, check after a `git pull` whether the template gained rules your local file lacks (the only expected difference is your home path), and copy them over:

```bash
# on workstation, from the repo root
diff <(sed "s#$HOME/#/Users/YOUR_USER/#" .claude/settings.local.json) .claude/settings.local.example.json && echo "up to date"
```

## 5. Allow local network access (macOS 15+)

macOS asks each app for permission before it can talk to devices on your home network. An app without it gets a misleading `No route to host` when it pings or SSHes to a node, even though the router answers fine.

Open **System Settings > Privacy & Security > Local Network** and switch on every app you run lab commands from: **Terminal** (or iTerm), and **Visual Studio Code**, which Claude Code runs inside. Then quit the app (Cmd+Q) and reopen it.

**Verify**, once a node is up (runbook 01):

```bash
# on workstation, from each of those apps
ping -c 3 192.168.1.1          # the router: works even without the permission
ping -c 3 <node IP>            # a node: replies only with the permission
```

## 6. Private details for this public repo

The repo is public, so two things stay out of it.

**The private inventory file.** Serial numbers, MAC addresses and router details live in a git-ignored copy of the inventory template:

```bash
# on workstation, from the repo root
cp docs/hardware-inventory.local.example.md docs/hardware-inventory.local.md
```

**Your work email.** Commits use your GitHub "noreply" address, set for this repo only. Find yours under GitHub > Settings > Emails.

```bash
# on workstation, from the repo root
git config user.email "ID+USERNAME@users.noreply.github.com"
```

**Verify:**

```bash
# on workstation
git check-ignore docs/hardware-inventory.local.md    # prints the path
git config user.email                                # prints the noreply address
```

## Notes for macOS

Your workstation runs macOS, whose command-line tools are the BSD versions, not GNU. The differences that bite in runbooks:

| Task | Linux (GNU) | macOS (BSD) | Works on both |
| --- | --- | --- | --- |
| Edit a file in place | `sed -i 's/a/b/' f` | `sed -i '' 's/a/b/' f` | `sed -i.bak 's/a/b/' f && rm f.bak` |
| Check a SHA-256 sum | `sha256sum -c SUMS` | `shasum -a 256 -c SUMS` | |

Runbook commands marked `# on workstation` are written to work on macOS.

**Perl or `locale` warnings on the nodes** (`Setting locale failed ... LC_CTYPE = "UTF-8"`): macOS Terminal sets `LC_CTYPE=UTF-8`, and SSH passes it to the node, where `UTF-8` alone isn't a valid locale name. It's harmless, but noisy. Turn it off in Terminal: **Settings > Profiles > Advanced**, untick **Set locale environment variables on startup**, then open a new window.

```bash
# on workstation, in the new window (once runbook 02 step 4 is done): verify
ssh hl-node1 'locale 2>&1 | grep -c "Cannot set"'      # expect 0
```
