# 0005: GitOps tool: Argo CD or Flux

- **Status:** proposed (decide at the start of Phase 3)
- **Date:** 2026-12-08

## Context

From Phase 3 on, the cluster should sync itself from this repo. The agent node has 16 GB RAM, so footprint matters a little.

## Options

1. **Argo CD**: web UI that shows sync state and diffs, which is great while learning. Heavier (several components, roughly 0.5-1 GB RAM).
2. **Flux**: lighter, CLI and Git-native, Kustomizations with `dependsOn` map neatly onto `clusters/` -> `infrastructure/` -> `apps/`. No built-in UI (Weave GitOps or Headlamp can add one).

## Decision

_Not decided yet._ The repo layout (`clusters/homelab/`, `infrastructure/`, `apps/`) works for either.

## Consequences

To be filled in when decided.
