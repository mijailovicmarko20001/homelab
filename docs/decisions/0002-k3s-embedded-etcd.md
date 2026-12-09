# 0002: k3s with embedded etcd from day one

- **Status:** accepted
- **Date:** 2026-12-08

## Context

k3s defaults to SQLite when started as a single server. We plan to grow to 3 servers (HA) when the mini PC arrives. Converting SQLite to etcd later is possible but is an extra migration step.

## Options

1. **SQLite (default)**: lightest, but single-server only.
2. **Embedded etcd (`cluster-init: true`)**: slightly more resource use, but adding servers later is just a join.
3. **External datastore (Postgres/MySQL)**: needs another always-on service; overkill here.

## Decision

Start `hl-node1` with `cluster-init: true` so the datastore is etcd from the beginning.

## Consequences

- Going HA in Phase 8 is a join, not a migration.
- With only one server, etcd has no quorum to lose, but also no redundancy. Take k3s etcd snapshots (on by default, every 12h, in `/var/lib/rancher/k3s/server/db/snapshots`) and copy them off the node.
- Never run exactly 2 servers: etcd needs an odd number (1 or 3) to tolerate failure.
