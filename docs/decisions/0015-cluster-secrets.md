# 0015: Where the cluster's secrets live

- **Status:** accepted
- **Date:** 2026-12-26

## Context

Argo CD deploys only what is in this public repo, but the cluster needs secrets: a DNS provider's API token for cert-manager (DNS-01), app passwords, and in Phase 5 backup credentials. Rule 1 of [CLAUDE.md](../../CLAUDE.md) forbids plaintext secrets in Git, and gitleaks enforces it.

What matters here:

- **Argo CD is installed by hand** ([runbook 05](../runbooks/05-argocd-bootstrap.md)) and doesn't manage itself. Anything that changes Argo CD itself is a manual Helm upgrade, not a commit.
- **An AI assistant runs shell commands on the Mac as the owner.** Its read-only cluster identity can't read Secrets ([ADR-0012](0012-claude-readonly-cluster-identity.md)), and its deny rules match command text, which is best-effort. Whatever the Mac can decrypt or fetch, so can anything running as the owner there.
- **The lab must be rebuildable from Git (Phase 6)**, so whatever unlocks the secrets has to live outside the cluster and be restored first.
- **The owner already knows Bitwarden**, so its tools and its recovery are familiar.
- **16 GB on the agent node**, so components must stay small and have limits.

Versions checked on 2026-12-26:

| Component | Version |
| --- | --- |
| External Secrets Operator | 3.0.0 (chart 3.0.0, released 2026-12-18; bundles the Bitwarden SDK server v0.6.0 as a subchart; the SDK server's newest release is v0.8.1) |
| cert-manager | 1.22.0 |
| Sealed Secrets | 0.41.2 (chart 2.22.0, now at `https://bitnami.github.io/sealed-secrets`) |
| sops | 3.13.3 |
| age | 1.4.0 |
| KSOPS | 4.5.1 |
| sops-secrets-operator | 0.22.5 |

## Options

1. **Sealed Secrets.** Encrypted `SealedSecret`s in Git; only a controller in the cluster can decrypt them.
   - For: Argo CD is unchanged, nothing on the Mac can decrypt, and it's one small pod.
   - Against:
     - Encrypted secrets are published in a public repo forever. Should the sealing key ever leak, every secret ever committed is readable.
     - Kubernetes only.
2. **SOPS + age** (decrypted by KSOPS inside Argo CD, or by sops-secrets-operator). Encrypted files in Git.
   - For: one tool for any file, including Ansible's.
   - Against:
     - Encrypted secrets are published in the repo.
     - The Mac holds a key that decrypts everything.
     - KSOPS needs a custom Argo CD.
     - sops-secrets-operator is essentially one maintainer's project (235 of about 245 human commits).
3. **External Secrets Operator (ESO) with an external store.** Git holds only references (`ExternalSecret`s naming a secret in the store); ESO fetches the values and creates Kubernetes Secrets. Free stores compared:
   - **Google Cloud Secret Manager:** stable in ESO, but needs a billing account.
   - **Bitwarden Secrets Manager:** alpha in ESO, free plan with unlimited secrets, 3 projects and 3 machine accounts.
   - **Infisical:** alpha in ESO.
   - **Doppler:** alpha in ESO.
   - **OpenBao, self-hosted:** alpha in ESO.
4. **GitHub Actions secrets.** Ruled out as a store for the cluster: they are write-only, readable only by workflows at runtime, so nothing in the cluster can pull from them. Pushing from a workflow would mean exposing the API server or running a self-hosted runner on a public repo. They stay the right place for CI's own secrets, such as the agent review's token.

## Decision

**Option 3 with Bitwarden Secrets Manager.** Bitwarden is already familiar to the owner. Nothing secret is published, not even encrypted. And the store's tokens are scoped to one project and can be revoked one by one.

## Consequences

- **What is in Git:**
  - ESO and its Bitwarden SDK server, installed through Argo CD from ESO's chart;
  - one `ClusterSecretStore` with the organization's and project's IDs (identifiers, not secrets);
  - an `ExternalSecret` per secret.
- **What is not in Git:** every secret value, which lives in a dedicated Bitwarden project, `homelab`, in a free Bitwarden organization with Secrets Manager turned on.
- **The bootstrap token:** a Bitwarden machine account with read access to that project only. Its access token is shown once:
  - it is saved in the owner's password manager;
  - it is created in the cluster by hand, as the only hand-made Secret (also again on a rebuild);
  - it is never committed, and Claude never handles it.

  If it leaks, revoke it in Bitwarden and issue a new one. Nothing in Git changes.
- **cert-manager comes first.** The SDK server serves only HTTPS, and ESO's docs recommend cert-manager for its certificate. cert-manager starts with a self-signed internal issuer, which needs no domain. If a domain is bought, Let's Encrypt with DNS-01 follows, and its API token becomes the first real secret fetched from Bitwarden.
- **Alpha provider.** Bitwarden's ESO provider is community-maintained and marked alpha. If it breaks, existing Kubernetes Secrets keep working; only refreshes stop. The fallback is option 1 (Sealed Secrets), with the same `Secret` names, so the apps don't notice.
- **Rules for using it:**
  - Each secret is named in its own `ExternalSecret`, never fetched with `dataFrom.find`, which currently ignores filters and returns every secret in the organization.
  - The refresh interval stays at 1 hour or more, to keep API calls low.
  - ESO's "Bitwarden Password Manager" example is not used: it runs the `bw` tool in the cluster with access to the owner's whole personal vault.
- **Claude and Bitwarden:**
  - Claude's read-only identity still can't read the resulting Secrets.
  - On the Mac, the Bitwarden CLIs (`bw`, `bws`) get deny rules in the permission template (added with the External Secrets runbook), so Claude can't fetch secrets through them, even if a token is set in the shell.
- **Footprint:**
  - cert-manager adds three pods (controller, webhook, cainjector);
  - ESO adds three (controller, webhook, cert-controller) plus the SDK server.

  All get requests and limits (CLAUDE.md rule 7), and the runbooks measure them after install.
- **Phase 6:** Ansible can read the same Bitwarden project through a second machine account, so one store serves both.
- **Reversing it:** move each value to another store (or seal it with option 1), point the `ExternalSecret`s or replacements at it, then remove ESO and the Bitwarden project.
