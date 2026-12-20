# apps

Phase 7. One folder per app (`vaultwarden/`, `immich/` or `nextcloud/`, `jellyfin/`, `tailscale/`), each with its own namespace, resource limits, storage, backup schedule and an `HTTPRoute` on Traefik's shared Gateway ([ADR-0013](../docs/decisions/0013-gateway-api-for-routing.md)).

`hello/` (Phase 3) is the nginx smoke test that proves GitOps works ([runbook 05](../docs/runbooks/05-argocd-bootstrap.md)).
