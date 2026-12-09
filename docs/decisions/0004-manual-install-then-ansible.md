# 0004: Install by hand first, automate with Ansible later

- **Status:** accepted
- **Date:** 2026-12-08

## Context

The goal is to learn the stack, not just to have one running. Automating something you haven't done by hand hides what's going on.

## Options

1. **Ansible from day one**: reproducible immediately, but debugging is harder when you don't know what the playbook does underneath.
2. **By hand, documented, then Ansible**: slower at first, but the runbooks become the spec for the playbooks.

## Decision

Phases 1 and 2 are done by hand, with every command written into `docs/runbooks/`. Phase 6 turns those runbooks into Ansible and proves it with a full rebuild of a node.

## Consequences

- Runbooks must be exact and kept up to date, because they are the spec.
- Files copied onto hosts live in `bootstrap/` so Ansible can reuse them later.
