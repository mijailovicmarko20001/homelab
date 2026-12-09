# 0001: Debian stable as host OS on all nodes

- **Status:** accepted
- **Date:** 2026-12-08

## Context

The nodes are two ThinkPad T14s Gen 1 laptops now and a mini PC later. We want a boring, well-documented host OS that k3s supports and that is easy to automate later with Ansible.

## Options

1. **Debian stable**: minimal, stable, huge documentation base, long support window.
2. **Ubuntu Server**: similar, but snaps and more moving parts by default.
3. **Talos Linux**: immutable, API-driven, great for Kubernetes, but a steeper learning curve and no shell to debug laptop quirks (lid, battery, sensors).

## Decision

Debian 13 "trixie", headless (no desktop), SSH server only, on every node.

## Consequences

- Laptop tweaks (logind, TLP, lm-sensors) are straightforward.
- We patch the OS ourselves (unattended-upgrades for security updates).
- Talos stays on the list as a sandbox experiment on the mini PC.
