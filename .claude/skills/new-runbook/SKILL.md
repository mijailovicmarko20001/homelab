---
name: new-runbook
description: Create a new copy-pasteable runbook in docs/runbooks/ with host markers on every command, verify steps, and links from the runbook index and the plan. Use when the owner is about to do something by hand that should be written down, or asks for a runbook or step-by-step procedure.
argument-hint: "<what the runbook does>"
---

# New runbook

Write a runbook in `docs/runbooks/` following CLAUDE.md rule 2. Topic from the arguments: $ARGUMENTS

## Steps

1. **Find the number.** Runbooks are numbered in the order they are run (`00`, `01`, ...). Take the next free two-digit number unless the owner says where it belongs.
2. **Name the file** `docs/runbooks/NN-short-kebab-title.md`.
3. **Write it in this shape** (see `03-k3s-install.md` as the reference):
   - `# NN: Title`.
   - One paragraph: what it does, on which hosts, and what must be done first (link the earlier runbook).
   - A line linking the ADRs that explain *why*.
   - Numbered `## N. Step` sections.
   - A final "Record it" section: inventory fields to fill, plan boxes to tick, commit.
4. **Every code block:**
   - Is tagged with a language (`bash`, `yaml`, `text`).
   - Starts with a comment naming where it runs: `# on hl-node1`, `# on hl-node2`, `# on each node`, `# on the node`, or `# on workstation`.
5. **After anything that can fail**, add a `**Verify:**` line or block saying the exact command and what the output should look like.
6. **Config files are never retyped.** If a step installs a file, the file lives in `bootstrap/` (add it there and to `bootstrap/README.md` if new), the node gets it via `~/homelab-bootstrap/` (copied in runbook 02 step 2), and the step installs it with `sudo install -D -m <mode> ~/homelab-bootstrap/<path> <destination>`.
7. **Workstation commands must work on macOS** (BSD tools): `sed -i.bak ... && rm *.bak` instead of `sed -i`, `shasum -a 256` instead of `sha256sum`. When `~` must expand on the remote host, quote it: `ssh host 'ls ~/x'`.
8. **No secrets.** Tokens, passwords and kubeconfigs are pasted on the node only (for example with `sudoedit` into a mode-600 file), never into the runbook.
9. **Pin versions** (rule 5): every chart, image or binary version is written out, with where to find the current one.
10. **Index it.** Add a row to `docs/runbooks/README.md` and link the runbook from its phase in `docs/plan.md`.

## Finish

Tell the owner the file path and anything they need to fill in (IPs, versions, MACs). Suggest running the `repo-consistency-reviewer` agent before committing.
