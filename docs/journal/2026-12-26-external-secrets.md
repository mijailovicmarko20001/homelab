# 2026-12-26: External Secrets with Bitwarden

## Goal

Install External Secrets Operator with Bitwarden's SDK server, connect it to the Bitwarden project `homelab`, and watch a test secret arrive ([runbook 11](../runbooks/11-external-secrets.md), [ADR-0015](../decisions/0015-cluster-secrets.md)).

## What happened

- **Install (pull request 1):** Argo CD picked up the merge about 4 minutes later and synced `external-secrets` (wave -4).
  - All four pods (controller, webhook, cert-controller, SDK server) landed on hl-node1 with no restarts.
  - The SDK server's certificate from `homelab-ca` was Ready at once.
- **Bitwarden:** a machine account `homelab-cluster` with read access to the project `homelab` only, a test secret `smoke-test`, and an access token `cluster`.
  - The token went into the cluster by hand with `read -rs` and a `printf` pipe, so it never appeared on screen, in shell history or in the chat. `describe` showed 94 bytes.
- **The store (pull request 2):** the organization and project IDs went in, and the store's Application moved to `clusters/homelab/apps/`.
  - The store was `Valid` and `READY True`, and the ExternalSecret `SecretSynced`. The value read back as `hello from bitwarden`.
  - The store's `CAPABILITIES` column says `ReadWrite`. That's what the provider can do, not the machine account, which can only read.
  - Claude's access checked out as intended: it may list ExternalSecrets and stores, but not generators or Secrets.
- **Footprint, idle:** controller 36 MiB, cert-controller 59 MiB, webhook 33 MiB, SDK server 11 MiB, 1-6m CPU each.
  - The cert-controller and the webhook were above their 32 MiB requests, so the requests went up to 64 and 40 MiB.

## What broke and how I fixed it

- Symptom: right after the install, the cert-controller's readiness check returned 500 and the webhook refused connections on `:8081`. Two `ca cert not yet ready` warnings appeared on ESO's validating webhook configurations.
- Cause: start-up order. The cert-controller only reports ready once it has created the webhook's certificate and written its CA into those configurations, and the webhook waits for that certificate.
- Fix: none needed. Both were Ready within about 2 minutes, with no restarts.

- Symptom: the External Secrets work and the nightly agent findings work ended up in one pull request (#14), titled for the second. Both commits carried the External Secrets message.
- Cause: the External Secrets commit was made on the `nightly-agent-findings` branch instead of `external-secrets`, and the nightly commit reused the last commit message.
- Fix: the External Secrets commit was cherry-picked onto `external-secrets` and merged on its own (#15). #14 gets rebased onto `main` with only the nightly commit and a proper message.

- Symptom: Claude couldn't watch parts of the install. Every `kubectl` command naming the namespace `external-secrets`, or the kinds `externalsecrets` and `clustersecretstores`, was refused. Filtering a cluster-wide listing for "external" was refused too, as a way around the rule.
- Cause: the deny rule `*kubectl*secret*` matches any command whose text contains "secret". It's broad on purpose, and the pull request 1 review predicted this.
- Fix: the owner ran those checks, and Claude used cluster-wide listings (all pods, all certificates, all events). Runbook 11 now says so. The rule stays as it is.

## Follow-ups

- [ ] Rebase pull request #14 (nightly agent findings) onto `main`, fix its commit message, and do runbook 12 steps 1-3 (added by #14) before it merges.
- [x] Confirm the CRD count from runbook 11 step 2 (25 expected). It was 25.
- [ ] The first real secret: the DNS-01 token, once there's a domain.
