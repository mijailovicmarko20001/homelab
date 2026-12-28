# 2026-12-28: Traefik ends TLS, and re-encrypts to Argo CD

## Goal

Phase 4's "Traefik ends TLS itself" ([plan](../plan.md)): HTTPS for every `*.lab.home.arpa` app with a certificate from the lab's CA, and Argo CD's UI moved from TLS passthrough to an HTTPRoute ([ADR-0017](../decisions/0017-tls-at-traefik-re-encrypt-to-argocd.md), [runbook 13](../runbooks/13-traefik-tls.md)).

## What happened

- Chose re-encryption over `server.insecure` (plain HTTP inside the cluster) and over keeping passthrough. Argo CD gets its own certificate from the lab's CA, and Traefik checks it with a BackendTLSPolicy.
- The HTTPS listener became a ListenerSet in a separate Application, `traefik-tls` (wave `-4`), not a listener in Traefik's values. Argo CD's built-in health check marks a Gateway Degraded while any listener's certificate is missing, and Traefik syncs at `-8`, before cert-manager: a listener there would have stalled every later wave.
- Before the first commit, the repo reviewer caught that `traefik-tls` at wave `-2` would have waited for the Bitwarden token on a rebuilt cluster. It moved to `-4`, and `argocd-routes` to `-3`.
- Exported the CA's public certificate (`CN=homelab internal CA`, valid until 2036-12-23) and trusted it in the Mac's System keychain. Committed it in the ConfigMap `homelab-ca`; the private key stayed in the cluster.
- Merged as pull request #22 after three review rounds. Most findings were docs the change made stale, such as runbook 07's passthrough step, the Application counts, and runbook 13 steps 2 and 3 still describing the ConfigMap's placeholder.
- After the merge, all twelve Applications were Synced and Healthy within minutes. Both certificates were Ready, the ListenerSet was Programmed, and the BackendTLSPolicy was Accepted. `hello` answered on HTTPS, and plain HTTP to Argo CD got a `301`.
- Argo CD itself answered `500 Internal Server Error` over HTTPS (below). Fixed in pull request #23; after that, `https://argocd.lab.home.arpa` returned the Argo CD page, with `openssl` verifying the chain to the lab's CA. The Mac's browser opened it with no certificate warning.

## What broke and how I fixed it

- Symptom: `https://argocd.lab.home.arpa` returned `500 Internal Server Error` (21 bytes). Everything else passed.
  - Cause: Traefik's log said `tls: failed to verify certificate: x509: certificate signed by unknown authority` on the second hop. Argo CD's log showed it last loaded its TLS settings from `argocd-secret` (its self-signed certificate) and never from `argocd-server-tls`. Argo CD v3.6.6 reads that Secret by name, but reloads its settings only when an object labelled `app.kubernetes.io/part-of=argocd` changes. cert-manager's Secret had no labels, so Argo CD never noticed it. Argo CD's TLS docs say it hot-reloads the Secret and don't mention the label; the source code shows it.
  - Fix: the Certificate's `secretTemplate` sets the label. About a minute after the sync, Argo CD logged `Loading TLS configuration from secret argocd/argocd-server-tls`, without a restart. A restart alone would have worked only until the first renewal: Argo CD would have kept the old certificate until it expired at day 90.
  - Runbook 13 step 4 now checks which certificate Argo CD loaded.
- Symptom: CI's `pre-commit` failed on #23 with `giving up after 3 attempt(s)` for four schemas, none in the changed files.
  - Cause: kubeconform's schema downloads from raw.githubusercontent.com. It's the same flake as before.
  - Fix: reran the failed job, and it passed. The lasting fix, vendoring the CRD schemas, is still open (follow-ups below).

## Follow-ups

- [ ] Trust the lab's CA on other devices (phones) once local DNS gives them the names (Phase 4).
- [ ] Watch the first renewal of `argocd-server-tls` and `lab-wildcard` around 2027-02-26: Argo CD's log should show a new `Loading TLS configuration` line, and HTTPS should keep working.
- [ ] Vendor kubeconform's CRD schemas, so CI stops depending on raw.githubusercontent.com (tooling).
