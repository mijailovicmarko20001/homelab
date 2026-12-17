# 0005: GitOps tool: Argo CD or Flux

- **Status:** accepted
- **Date:** 2026-12-08 (proposed), 2026-12-17 (decided)

## Context

From Phase 3 on, the cluster should sync itself from this repo. The agent node has 16 GB RAM, so footprint matters a little. The owner is learning Kubernetes and GitOps, so seeing what the tool does matters more than saving a few hundred MB. The repo is public on GitHub, so the tool can read it without credentials.

## Options

1. **Argo CD**: web UI that shows sync state and diffs, which is great while learning. Heavier (several components, roughly 0.5-1 GB RAM). The most common GitOps tool in job postings.
2. **Flux**: lighter (roughly 200-300 MB), CLI and Git-native, Kustomizations with `dependsOn` map neatly onto `clusters/` -> `infrastructure/` -> `apps/`. No built-in UI (Weave GitOps or Headlamp can add one).

## Decision

Argo CD, installed from the official Helm chart (pinned), with an app-of-apps in `clusters/homelab/` that points at `infrastructure/` and `apps/`. Sync waves give the dependency order. Components that a homelab doesn't need (Dex SSO, notifications) are switched off, and everything gets resource requests and limits.

## Consequences

- The UI (through `kubectl port-forward` until Phase 4 brings an ingress) shows what is in sync, what drifted, and why.
- About 0.5-1 GB RAM goes to Argo CD; fine on `hl-node1` (32 GB).
- The cluster's state lives in Git: changes go through a commit, not `kubectl apply`.
- Argo CD's own install is the one thing done by hand (Helm); it can be handed over to Argo CD itself once the rest works.
- To reverse: uninstall the Helm release; the manifests in `infrastructure/` and `apps/` are plain YAML and Helm references that Flux could also use, with a new layout in `clusters/homelab/`.
