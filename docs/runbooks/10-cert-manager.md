# 10: cert-manager

Installs cert-manager, which issues and renews TLS certificates inside the cluster, and gives the lab its own certificate authority (CA). Like MetalLB and Traefik, it is installed through Git, now by merging a pull request. External Secrets needs it next: Bitwarden's SDK server only serves HTTPS, and this CA signs its certificate ([runbook 11](11-external-secrets.md)). No domain is needed. Traefik keeps passing Argo CD's TLS through for now: having Traefik end TLS with certificates from this CA is a separate Phase 4 item. Run it after [07-traefik](07-traefik.md) and [09-ci](09-ci.md), from your workstation.

Why: [ADR-0015](../decisions/0015-cluster-secrets.md) (secrets from Bitwarden through External Secrets, with cert-manager first).

The files:

| File | What it does |
| --- | --- |
| [`clusters/homelab/apps/cert-manager.yaml`](../../clusters/homelab/apps/cert-manager.yaml) | Application: the cert-manager Helm chart, sync wave `-6`, namespace `cert-manager` with Pod Security `restricted` |
| [`infrastructure/cert-manager/values.yaml`](../../infrastructure/cert-manager/values.yaml) | Helm values: CRDs installed and kept, everything in its own namespace, no start-up check job, one replica of each part, resource limits |
| [`clusters/homelab/apps/cert-manager-config.yaml`](../../clusters/homelab/apps/cert-manager-config.yaml) | Application: the issuers, sync wave `-5` |
| [`infrastructure/cert-manager/config/`](../../infrastructure/cert-manager/config/) | The `selfsigned` ClusterIssuer, the CA certificate `homelab-ca`, and the `homelab-ca` ClusterIssuer that signs with it |
| [`infrastructure/cert-manager/test/certificate-issuance-test.yaml`](../../infrastructure/cert-manager/test/certificate-issuance-test.yaml) | A throwaway certificate for step 4; not synced |
| [`infrastructure/claude-readonly/clusterrole-claude-cluster-read.yaml`](../../infrastructure/claude-readonly/clusterrole-claude-cluster-read.yaml) | Lets Claude's read-only identity see ClusterIssuers (the chart adds the namespaced kinds to `view` itself) |

How it fits together:

- **cert-manager** runs three pods: the **controller** (turns `Certificate` objects into certificates stored in Secrets, and renews them), the **webhook** (validates cert-manager objects as they are applied) and the **cainjector** (copies CA certificates into the webhook's configuration).
- An **issuer** is "who signs". A `ClusterIssuer` can be used from any namespace.
- The lab's CA is made in two steps, because a new CA has nobody to sign it. The `selfsigned` issuer signs the CA's own certificate, `homelab-ca`, whose key cert-manager generates inside the cluster and keeps in the Secret `homelab-ca`. The `homelab-ca` issuer then signs everything else with that key.
- A client that trusts the CA's certificate once (External Secrets next; later perhaps your Mac) trusts every certificate it signs, including renewals.
- Let's Encrypt becomes a second issuer once the lab has a domain (plan, Phase 4).

Version: chart `cert-manager` **v1.22.0**, which ships cert-manager **v1.22.0**. This chart's versions start with `v`. Renovate proposes newer ones (runbook 09); to look by hand, see the [releases page](https://github.com/cert-manager/cert-manager/releases).

## 1. Merge

The files are committed on the branch `cert-manager`. Open its pull request; merging it is the install ([runbook 09](09-ci.md) step 7 explains each command).

```bash
# on workstation, from the repo root, on the branch cert-manager
git push -u origin HEAD
gh pr create --fill
sleep 10; gh pr checks --watch        # right after a push, it can still show the previous commit's checks
gh pr view --comments                 # the agent review
```

**Verify:** every check passes, and the agent review has no must-fix items. Otherwise, don't merge yet: tell Claude what it found. Then:

```bash
# on workstation, from the repo root
gh pr merge --squash --auto
```

**Verify:** `gh pr view --json state --jq .state` prints `MERGED` (`OPEN` means GitHub is still waiting for the checks: run it again a little later). Then clean up:

```bash
# on workstation, from the repo root
git switch main
git pull --ff-only
git branch -D cert-manager            # -D because a squash merge leaves it looking unmerged
git log --oneline -1 -- clusters/homelab/apps/cert-manager.yaml
```

**Verify:** the last command prints the merge commit.

## 2. Watch Argo CD install it

Within about 3 minutes, the root app creates `cert-manager` (wave `-6`), then `cert-manager-config` (wave `-5`). `claude-readonly` picks up the ClusterIssuer rule at the same time.

```bash
# on workstation
klab -n argocd get applications -w    # Ctrl+C once all nine are Synced and Healthy
```

Expect `cert-manager` and `cert-manager-config` next to the seven from before. If one stays `OutOfSync` or `Degraded` for more than 5 minutes, see step 6.

**Verify** cert-manager itself:

```bash
# on workstation
klab -n cert-manager get pods -o wide
klab get namespace cert-manager --show-labels
klab get crds | grep -c cert-manager.io
```

- Pods: `cert-manager-...`, `cert-manager-cainjector-...` and `cert-manager-webhook-...`, each `Running` and `1/1`.
- The namespace has `pod-security.kubernetes.io/enforce=restricted`.
- The count is `6`: Certificates, CertificateRequests, Issuers, ClusterIssuers, and ACME's Orders and Challenges.

## 3. Check the CA and its issuers

```bash
# on workstation
klab get clusterissuers
klab -n cert-manager get certificate homelab-ca
```

**Verify:**

- Both ClusterIssuers, `selfsigned` and `homelab-ca`, show `READY` `True`.
- The certificate `homelab-ca` shows `READY` `True` and `SECRET` `homelab-ca`.

Look at the CA's certificate. This reads only the Secret's public half, `tls.crt`, never `tls.key`:

```bash
# on workstation
klab -n cert-manager get secret homelab-ca -o jsonpath='{.data.tls\.crt}' | base64 -d | openssl x509 -noout -subject -issuer -enddate
```

**Verify:** subject and issuer are both `CN=homelab internal CA` (it signed itself), and `notAfter` is 10 years from today.

Claude can check the issuers and the certificate's status, but not the Secret: its read-only identity can't read Secrets ([ADR-0012](../decisions/0012-claude-readonly-cluster-identity.md)). Check that with the `kc` function from [runbook 04](04-claude-readonly-access.md) step 2:

```bash
# on workstation
kc() { kubectl --kubeconfig="$HOME/.kube/homelab-claude.yaml" "$@"; }
kc auth can-i list clusterissuers.cert-manager.io                  # yes: the rule added in claude-readonly
kc auth can-i list certificates.cert-manager.io -n cert-manager    # yes: the chart adds it to `view`
kc auth can-i get secrets -n cert-manager                          # no
```

**Verify:** `yes`, `yes`, `no`, in that order.

## 4. Prove the CA issues certificates

A throwaway certificate, applied by hand and deleted right after. It is the only object this runbook creates outside Git, so the clean-up is part of the step.

```bash
# on workstation, from the repo root
klab apply -f infrastructure/cert-manager/test/certificate-issuance-test.yaml
klab -n cert-manager wait --for=condition=Ready certificate/issuance-test --timeout=60s
klab -n cert-manager get secret issuance-test -o jsonpath='{.data.tls\.crt}' | base64 -d | openssl x509 -noout -text | grep -E 'Issuer:|DNS:'
```

**Verify:** the wait prints `condition met`, and the last command prints `Issuer: CN=homelab internal CA` (or `CN = homelab internal CA`, depending on the `openssl` version) and `DNS:issuance-test.lab.home.arpa`.

Clean up. Deleting a Certificate leaves its Secret behind, so delete both:

```bash
# on workstation, from the repo root
klab delete -f infrastructure/cert-manager/test/certificate-issuance-test.yaml
klab -n cert-manager delete secret issuance-test
klab -n cert-manager get certificate,secret issuance-test
```

**Verify:** the last command prints two `NotFound` errors: the test certificate and its Secret are gone.

## 5. Measure what it uses

```bash
# on workstation
klab -n cert-manager top pods
```

**Verify:** each pod uses well under its limit (256 MiB for the controller and the cainjector, 128 MiB for the webhook). Expect a few tens of MiB each. If one is above its request (64, 64 and 32 MiB), raise the request in `values.yaml` to about what it uses, in a pull request.

## 6. If something is stuck

- **`cert-manager-config` shows a sync error mentioning the webhook:** the webhook was still starting. The Application retries for a few minutes by itself. If it gave up, `klab -n argocd describe application cert-manager-config` shows the last error; a click on **Sync** in the Argo CD UI starts it again.
- **The ClusterIssuer `homelab-ca` isn't Ready ("secret not found"):** the CA certificate hasn't been issued yet. Check it with `klab -n cert-manager describe certificate homelab-ca` and `klab -n cert-manager get certificaterequests`.
- **A pod doesn't start:** `klab -n cert-manager get events --sort-by=.lastTimestamp` shows whether Pod Security or the resource limits rejected it.
- **Anything else:** the controller's log, `klab -n cert-manager logs deploy/cert-manager`.

## 7. Record it

- Tick **cert-manager** in Phase 4 of the [plan](../plan.md). Let's Encrypt stays open until there's a domain.
- Update [`docs/architecture.md`](../architecture.md):
  - the Argo CD children gain `cert-manager` (wave -6) and `cert-manager-config` (wave -5);
  - "Where state and credentials live" gains the CA's key: the Secret `homelab-ca` in `cert-manager`, generated in the cluster and never leaving it. A rebuilt cluster gets a new CA, and whatever trusted the old one trusts the new one again.
  - the weak spot "HTTPS isn't trusted yet" stays, reworded: the CA exists, but nothing serves with its certificates yet (Traefik's TLS is a separate Phase 4 item).
- Update the sync-wave table in [`docs/networking.md`](../networking.md) with `-6` and `-5`.
- If step 5's numbers were far from the requests, note what you changed.
- Write a journal entry for the day.
- Commit on a branch, and open a pull request.
