# 0010: Node prep script until Ansible

- **Status:** accepted
- **Date:** 2026-12-14

## Context

Runbook 02 has about a dozen on-node steps, run on each node by copying commands from the runbook. Doing that on two nodes was slow and error-prone: a typo in a bootstrap file went unnoticed until a verify step, and long pastes are easy to get half-right. A third node (the mini PC) and the Phase 6 rebuild will need the same steps again.

[ADR-0004](0004-manual-install-then-ansible.md) says to do things by hand first and automate with Ansible in Phase 6. Both nodes have now been through most of runbook 02 by hand (up to step 9), so the learning part is done. Ansible is still several phases away (Phase 6 in `docs/plan.md`).

## Options

1. **Keep copying from the runbook**: nothing new to maintain, but every rerun or new node repeats the slow, error-prone part.
2. **A bash script in `bootstrap/`, run on the node**: one command per node, safe to rerun, and it checks its own result. Bash is already on every node, so there is nothing to install. It is another copy of the steps to keep in sync with the runbook, and bash gets awkward if it grows beyond one host.
3. **Ansible now (bring Phase 6 forward)**: the long-term tool, and idempotent by design. It means learning Ansible before the cluster even exists, which breaks the phase order.

## Decision

Option 2: `bootstrap/host/node-prep.sh` runs the on-node steps of runbook 02 (fixed IP and steps 5-14) with the node name as input. The runbook stays the spec: each step is still written out, and the script names the step it implements.

## Consequences

- A rerun is safe: each step checks first and changes only what differs, then the script prints a pass/fail check list.
- The runbook and the script must change together; `repo-consistency-reviewer` checks for drift between them.
- The workstation steps (SSH key, bootstrap copy, `~/.ssh/config`) stay manual: they run once, on the Mac.
- Phase 6 replaces the script with Ansible playbooks; the script is then deleted, and this ADR is marked superseded.
- To reverse: delete the script and follow the runbook by hand; nothing on the nodes depends on the script.
