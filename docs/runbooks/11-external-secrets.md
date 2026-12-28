# 11: External Secrets with Bitwarden

Installs External Secrets Operator (ESO), which copies secrets from Bitwarden Secrets Manager into Kubernetes Secrets, so Git only ever holds references. It runs in two pull requests, because the store that connects ESO to Bitwarden needs a token you create by hand in between. You also create one harmless test secret in Bitwarden and watch it arrive in the cluster. Run it after [10-cert-manager](10-cert-manager.md), from your workstation and the Bitwarden web app.

Why: [ADR-0015](../decisions/0015-cluster-secrets.md) (secrets from Bitwarden through External Secrets; nothing secret in Git, not even encrypted).

Before you start, in **https://vault.bitwarden.com**: a free organization with Secrets Manager turned on, and in it a Secrets Manager project called `homelab`, still empty. Don't create a machine account yet; step 4 does that.

The files:

| File | What it does |
| --- | --- |
| [`clusters/homelab/apps/external-secrets.yaml`](../../clusters/homelab/apps/external-secrets.yaml) | Application: the ESO Helm chart plus the SDK server's certificate, sync wave `-4`, namespace `external-secrets` with Pod Security `restricted`, server-side apply (ESO's CRDs are too large for the default) |
| [`infrastructure/external-secrets/values.yaml`](../../infrastructure/external-secrets/values.yaml) | Helm values: the Bitwarden SDK server on, with the security settings `restricted` needs; ESO's kinds kept out of the built-in `view` role; resource limits |
| [`infrastructure/external-secrets/tls/`](../../infrastructure/external-secrets/tls/) | The SDK server's certificate, from the lab's CA (runbook 10), valid 5 years |
| [`infrastructure/external-secrets/config/`](../../infrastructure/external-secrets/config/) | The ClusterSecretStore `bitwarden` and the ExternalSecret `smoke-test`; synced from step 5 on |
| [`clusters/homelab/apps/external-secrets-config.yaml`](../../clusters/homelab/apps/external-secrets-config.yaml) | Application for `config/`, sync wave `-3`. Step 5 moved it here from `infrastructure/external-secrets/`, where nothing synced it, once the token existed |
| [`infrastructure/claude-readonly/clusterrole-claude-cluster-read.yaml`](../../infrastructure/claude-readonly/clusterrole-claude-cluster-read.yaml) | Lets Claude's read-only identity see ExternalSecrets and stores. In this lab they only name secrets; the two ways they could inline a value (a store's Fake provider, literal text in a template) aren't used, and anything they hold comes from the public repo. Claude Code's own rule `*kubectl*secret*` still refuses any `kubectl` command whose text contains "secret", which includes these kinds' names and `-n external-secrets`, so you run those commands yourself |
| [`.claude/settings.local.example.json`](../../.claude/settings.local.example.json) | Denies Claude Bitwarden's CLIs (`bw`, `bws`) and anything naming `BWS_ACCESS_TOKEN` or `BW_SESSION` (step 3) |

How it fits together:

- **Bitwarden Secrets Manager** holds the values, in the project `homelab`. A **machine account** with read access to that project only is how the cluster logs in; its **access token** is the one secret created in the cluster by hand.
- **ESO's controller** watches `ExternalSecret` objects. Each one names a secret in Bitwarden and the Kubernetes Secret to write it to. It refreshes every hour.
- **The Bitwarden SDK server** is a small HTTPS service that does the talking to Bitwarden for ESO (Bitwarden's SDK is too large to build into ESO itself). It serves a certificate from the lab's CA, and ESO trusts it through that CA's certificate.
- **The ClusterSecretStore `bitwarden`** ties it together: Bitwarden's addresses, the organization and project IDs, where the token is, where the SDK server is, and which namespaces may use it (only `external-secrets` for now).

Version: chart `external-secrets` **3.0.0**, which ships ESO **v3.0.0** and the Bitwarden SDK server **v0.6.0** (the version this chart is released with; the newest SDK server release is v0.8.1). Renovate proposes newer charts (runbook 09); to look by hand, see the [releases page](https://github.com/external-secrets/external-secrets/releases).

**On a rebuilt cluster,** everything below is already in Git, and Argo CD syncs all of it at once (the store's Application is already in `clusters/homelab/apps/`):

- Skip steps 1, 3 and 5.
- In step 2, expect twelve Applications (eleven before runbook 13). `external-secrets-config` stays unhealthy, and holds back the later waves (`-1`, `0`), until the token Secret exists.
- In step 4, the machine account, `smoke-test` and the token still exist in Bitwarden: only create the Secret `bitwarden-access-token`, with the token from your password manager. If the token was revoked, create a new one as in step 4 first.
- Then continue with step 6.

## 1. Merge the first pull request

The files are committed on the branch `external-secrets`. Open its pull request; merging it installs ESO and the SDK server, not yet the store ([runbook 09](09-ci.md) step 7 explains each command).

```bash
# on workstation, from the repo root, on the branch external-secrets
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
git branch -D external-secrets        # -D because a squash merge leaves it looking unmerged
git log --oneline -1 -- clusters/homelab/apps/external-secrets.yaml
```

**Verify:** the last command prints the merge commit.

## 2. Watch Argo CD install it

Within about 3 minutes, the root app creates `external-secrets` (wave `-4`). The SDK server's pod waits a few seconds for its certificate, then starts.

```bash
# on workstation
klab -n argocd get applications -w    # Ctrl+C once all ten are Synced and Healthy
```

Expect `external-secrets` next to the nine from before. If it stays `OutOfSync`, `Progressing` or `Degraded` for more than 5 minutes, see step 8.

**Verify** ESO itself:

```bash
# on workstation
klab -n external-secrets get pods -o wide
klab get namespace external-secrets --show-labels
klab -n external-secrets get certificate bitwarden-tls-certs
klab get crds | grep -c external-secrets.io
```

- Pods: `external-secrets-...`, `external-secrets-webhook-...`, `external-secrets-cert-controller-...` and `bitwarden-sdk-server-...`, each `Running` and `1/1`.
- The namespace has `pod-security.kubernetes.io/enforce=restricted`.
- The certificate shows `READY` `True`.
- The count is `25`: ESO's own kinds plus its generators.

## 3. Keep Claude away from Bitwarden's CLIs

Before any Bitwarden token exists on this Mac, bring your own `.claude/settings.local.json` up to date with the template, which now denies Claude `bw`, `bws` and anything naming `BWS_ACCESS_TOKEN` or `BW_SESSION`. This is the check from [runbook 00](00-workstation-setup.md):

```bash
# on workstation, from the repo root
diff <(sed "s#$HOME/#/Users/YOUR_USER/#" .claude/settings.local.json) .claude/settings.local.example.json && echo "up to date"
```

If it prints differences, and they are only the new `bw`/`bws` lines (or other lines you want from the template), copy the template over again:

```bash
# on workstation, from the repo root
cp .claude/settings.local.example.json .claude/settings.local.json
sed -i.bak "s#/Users/YOUR_USER/#$HOME/#" .claude/settings.local.json && rm .claude/settings.local.json.bak
```

**Verify:** the `diff` command now prints `up to date`. Restart Claude Code so it reads the new settings.

## 4. Create the machine account, its token, and the test secret

In **Bitwarden's web app**, in your organization's **Secrets Manager**:

1. **Machine accounts → New**, name `homelab-cluster`.
2. In the new machine account, **Projects** tab: add the project `homelab` with permission **Can read**. Read is all ESO needs to fetch; nothing in the lab writes to Bitwarden.
3. **Secrets → New**, in the project `homelab`: name `smoke-test`, value something harmless such as `hello from bitwarden`.
4. Back in the machine account, **Access tokens** tab: **Create access token**, name `cluster`, and an expiry (**Never** is simplest; you can revoke it any time). Bitwarden shows the token **once**:
   - copy it into a new item in your password manager first, so a rebuilt cluster can get it again;
   - keep the page open for the next command.

Put the token into the cluster as the Secret `bitwarden-access-token`. `read -rs` reads it without showing it or saving it in your shell history, and `printf` (built into the shell) hands it over without it ever appearing in a command line:

```bash
# on workstation
read -rs BW_TOKEN                     # paste the token, press Enter; nothing is shown
printf '%s' "$BW_TOKEN" | klab -n external-secrets create secret generic bitwarden-access-token --from-file=token=/dev/stdin
unset BW_TOKEN
klab -n external-secrets describe secret bitwarden-access-token
```

**Verify:** `describe` shows `token:` followed by a byte count, never the value. A count under 50 means something other than the token was pasted: replace it with the "Replacing the token" block in step 8, which deletes the Secret first. Close the Bitwarden page.

Do this step yourself, in your own terminal: never paste the token into a chat with Claude. Claude's identity can't read Secrets, and its settings deny it Bitwarden's CLIs (step 3).

## 5. Connect the store: the second pull request

Done once in this repo (2026-12-26): the IDs are filled in and the Application is in `clusters/homelab/apps/`. On a rebuilt cluster, skip this step (see the note before step 1).

The store needs your organization's and project's IDs. Both are in the address bar when you open the project `homelab` in Secrets Manager, which looks like `https://vault.bitwarden.com/#/sm/ORGANIZATION-ID/projects/PROJECT-ID/...`; if it looks different, they are the two long codes shaped like `xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx`, the organization's first. They are identifiers, not secrets, and go into the public repo.

Fill them in, and move the store's Application to where Argo CD syncs it. Replace both placeholders in the first two lines with the IDs from the address bar:

```bash
# on workstation, from the repo root, on main
git pull --ff-only                    # pick up anything merged since step 1
org=ORGANIZATION-ID-FROM-THE-ADDRESS-BAR
project=PROJECT-ID-FROM-THE-ADDRESS-BAR
git switch -c external-secrets-config
f=infrastructure/external-secrets/config/clustersecretstore-bitwarden.yaml
sed -i.bak -e "s/ORGANIZATION_ID/$org/" -e "s/PROJECT_ID/$project/" "$f" && rm "$f.bak"
git mv infrastructure/external-secrets/application-external-secrets-config.yaml clusters/homelab/apps/external-secrets-config.yaml
grep -E 'organizationID|projectID' "$f"
```

**Verify:** the last command prints two lines, each ending in an ID shaped like `xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx`. If one still shows a placeholder (`ORGANIZATION_ID`, or the text you were meant to replace), restore the file with `git checkout -- "$f"`, set `org` and `project` again, and rerun the `sed` line.

Commit and open the pull request, then merge it as in step 1:

```bash
# on workstation, from the repo root
git commit -am "Connect External Secrets to the Bitwarden project homelab (runbook 11)"
git push -u origin HEAD
gh pr create --fill
sleep 10; gh pr checks --watch
gh pr view --comments
```

**Verify:** every check passes and the review has no must-fix items. Then `gh pr merge --squash --auto`, wait for `MERGED`, and clean up with `git switch main`, `git pull --ff-only` and `git branch -D external-secrets-config`.

## 6. Watch the test secret arrive

Within about 3 minutes, Argo CD creates `external-secrets-config` (wave `-3`).

```bash
# on workstation
klab -n argocd get applications       # all eleven Synced and Healthy (twelve after runbook 13)
klab get clustersecretstore bitwarden
klab -n external-secrets get externalsecret smoke-test
```

**Verify:**

- `external-secrets-config` is `Synced` and `Healthy`, next to the ten from before (eleven after runbook 13).
- The store shows `STATUS` `Valid` and `READY` `True`: ESO reached the SDK server, which logged in to Bitwarden with the token.
- The ExternalSecret shows `STATUS` `SecretSynced` and `READY` `True`.

Read the value. It is your harmless test value, so printing it is fine; never do this for a real secret:

```bash
# on workstation
klab -n external-secrets get secret smoke-test -o jsonpath='{.data.value}' | base64 -d; echo
```

**Verify:** it prints the value you gave `smoke-test` in step 4.

Check what Claude can and can't see, with the `kc` function from [runbook 04](04-claude-readonly-access.md) step 2:

```bash
# on workstation
kc() { kubectl --kubeconfig="$HOME/.kube/homelab-claude.yaml" "$@"; }
kc auth can-i list externalsecrets.external-secrets.io -n external-secrets   # yes
kc auth can-i list clustersecretstores.external-secrets.io                   # yes
kc auth can-i list fakes.generators.external-secrets.io -n external-secrets  # no: generators can hold values
kc auth can-i get secrets -n external-secrets                                # no
```

**Verify:** `yes`, `yes`, `no`, `no`, in that order.

## 7. Measure what it uses

```bash
# on workstation
klab -n external-secrets top pods
```

**Verify:** each pod uses well under its limit (256 MiB for the controller, 128 MiB for the others). If one is above its request (64 MiB for the controller and the cert-controller, 40 MiB for the webhook, 32 MiB for the SDK server), raise the request in `values.yaml` to about what it uses, in a pull request.

## 8. If something is stuck

- **`bitwarden-sdk-server` stays `ContainerCreating`:** its certificate isn't there yet. `klab -n external-secrets describe certificate bitwarden-tls-certs` says why; the issuer `homelab-ca` must be Ready (runbook 10 step 3).
- **`external-secrets` (the Application) shows a sync error about a CRD's size or an annotation:** server-side apply isn't on. Its `syncOptions` must include `ServerSideApply=true`.
- **The store isn't Ready.** While it isn't, Argo CD holds back the later sync waves (`claude-readonly`, `hello`), so fix it soon. `klab describe clustersecretstore bitwarden` shows the message:
  - `401` or "unauthorized": the token is wrong or revoked. Replace it (below).
  - `403`, "forbidden" or "not found" for the project: the machine account lacks access to `homelab`, or an ID is wrong. Check step 4.2 and the IDs from step 5.
  - "x509" or "certificate": ESO doesn't trust the SDK server's certificate. Check that `bitwarden-tls-certs` is Ready and has `ca.crt`.
- **The ExternalSecret isn't Ready:** `klab -n external-secrets describe externalsecret smoke-test`. "Secret not found" means no secret of that name in the project; "more than one" means two secrets share the name.
- **TLS errors about 5 years after install:** the certificate was renewed at 3 years, but the SDK server reads it only at start-up, and hasn't restarted since: it still serves the old, now expired one. Restart it, and wait for the new pod:

  ```bash
  # on workstation
  klab -n external-secrets rollout restart deployment/bitwarden-sdk-server
  klab -n external-secrets rollout status deployment/bitwarden-sdk-server
  ```

  **Verify:** `successfully rolled out`, and the store is Ready again within a minute (`klab get clustersecretstore bitwarden`).

**Replacing the token** (it leaked, or you want a new one): in the machine account's **Access tokens** tab, revoke the old token and create a new one, save it in your password manager, then replace the Secret:

```bash
# on workstation
klab -n external-secrets delete secret bitwarden-access-token
read -rs BW_TOKEN
printf '%s' "$BW_TOKEN" | klab -n external-secrets create secret generic bitwarden-access-token --from-file=token=/dev/stdin
unset BW_TOKEN
```

**Verify:** within a few minutes the store is Ready again (`klab get clustersecretstore bitwarden`). Nothing in Git changes.

## 9. Record it

- Tick **Secrets** in Phase 4 of the [plan](../plan.md).
- Update [`docs/architecture.md`](../architecture.md):
  - the Argo CD children gain `external-secrets` (wave -4) and `external-secrets-config` (wave -3);
  - "Where state and credentials live" gains two rows: app secrets in the Bitwarden project `homelab`, referenced by ExternalSecrets; the machine account's token in your password manager and in the one hand-made Secret, `bitwarden-access-token`;
  - the weak spots gain the alpha Bitwarden provider (Sealed Secrets is the fallback, ADR-0015);
  - the Certificates bullet says "Nothing serves with them yet: External Secrets uses them first"; now the SDK server serves with one, and only Traefik ending TLS itself is still to come.
- Update the sync-wave table in [`docs/networking.md`](../networking.md) with `-4` and `-3`, and its list of outbound connections with `charts.external-secrets.io`, `api.bitwarden.com` and `identity.bitwarden.com`.
- Reword the secrets sentence in rule 1 of [`CLAUDE.md`](../../CLAUDE.md): the secrets now live in Bitwarden, no longer "will live ... not installed yet".
- In [`docs/networking.md`](../networking.md), the sentence about `retry` after the wave table names MetalLB's and cert-manager's Applications; add External Secrets'.
- If step 7's numbers were far from the requests, note what you changed.
- Tick the "Runbook 11" follow-up in [`docs/journal/2026-12-26-cert-manager.md`](../journal/2026-12-26-cert-manager.md).
- Write a journal entry for the day.
- Commit on a branch, and open a pull request.
