# 2026-12-26: Secrets from Bitwarden, and cert-manager with the lab's own CA

## Goal

Decide where the cluster's secrets live (Phase 4, [ADR-0015](../decisions/0015-cluster-secrets.md)), then install what that decision needs first: cert-manager with the lab's own CA ([runbook 10](../runbooks/10-cert-manager.md)).

## What happened

- **The decision changed direction.** The first draft of ADR-0015 leaned towards Sealed Secrets. Committing even encrypted secrets to a public repo felt wrong, so external stores were compared instead.
  - GitHub Actions secrets were ruled out: they are write-only, readable only by workflows, so nothing in the cluster can pull from them.
  - The choice became External Secrets Operator with Bitwarden Secrets Manager: free, already familiar, and nothing secret in Git, not even encrypted. Its ESO provider is alpha, and Sealed Secrets stays the fallback.
- **cert-manager comes first, without a domain.** Bitwarden's SDK server, which External Secrets talks to, serves only HTTPS. Its certificate is for an in-cluster name, which no public CA would sign anyway, so the lab's own CA signs it.
- **Each pull request got two reviews: the local `repo-consistency-reviewer` before committing, and the agent review in CI after pushing.** Between them they found:
  - `openssl x509 -ext` in the runbook fails with macOS's own LibreSSL 3.3.6. It only worked here because Homebrew's OpenSSL comes first in PATH.
  - Since cert-manager 1.18, a certificate gets a new key on every renewal by default. For a CA, that would make every client holding the old CA certificate reject everything signed after its renewal. Fixed with `rotationPolicy: Never`.
  - Runbook 09's merge block force-deleted the branch even when nothing had merged, and turned on auto-merge even right after the checks failed. Both are now split into steps with a verify in between.
- **Install:** Argo CD synced `cert-manager` (wave -6) and `cert-manager-config` (wave -5) about 90 seconds after the merge. The CA was Ready a few seconds later, valid until 2036-12-23. A throwaway certificate was issued by `homelab-ca` for exactly the requested name, then deleted.
- **Footprint, idle:** controller 29 MiB, cainjector 34 MiB, webhook 13 MiB, 1m CPU each. All are well under their requests (64, 64 and 32 MiB), so the values stay. All three pods landed on hl-node1; with one replica each, that's fine.

## What broke and how I fixed it

- Symptom: the first CI run on the cert-manager pull request failed `pre-commit`. kubeconform "failed downloading schema ... giving up after 3 attempt(s)" for three files, one of them MetalLB's unchanged IP pool.
- Cause: a download problem on GitHub's runner, not the files. The same URLs answered normally from the workstation, and local hooks passed. Probably `raw.githubusercontent.com`'s request limit, since the runners share addresses (not confirmed).
- Fix: rerunning the failed job (`gh run rerun RUN_ID --failed`) passed.
- It came back on `main` right after the next merge, this time for 18 of 25 files, so it wasn't a one-off. The lasting fix keeps the schemas: the hook caches them in `.cache/kubeconform` (git-ignored) and runs as one process instead of one per CPU, each downloading the same schemas, and CI keeps that folder between runs with `actions/cache`. The repo needs only 14 schemas (1.8 MB); they're pinned to commits, so keeping them can't go stale. Locally, a second run takes 0.3 s.

## Follow-ups

- [x] If kubeconform's schema downloads fail again in CI, cache the schemas between runs in `checks.yml`. They did, and they are now.
- [x] Runbook 11: External Secrets with Bitwarden, including the `bw`/`bws` deny rules in the permission template. Done, see [External Secrets with Bitwarden](2026-12-26-external-secrets.md).
- [ ] The agent review's comment once began with its own status line ("Checks are done; I'm writing up the review comment now."). The prompt could ask for the comment only.
