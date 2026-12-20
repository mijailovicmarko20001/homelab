# 2026-12-17: k3s agent, kubectl on the Mac, smoke test

## Goal

Finish [runbook 03](../runbooks/03-k3s-install.md): join `hl-node2`, use the cluster from the Mac, smoke test, reboot test.

## What happened

- `hl-node2` joined as agent; both nodes `Ready` on `v1.37.3+k3s1`.
- Copied the kubeconfig to `~/.kube/homelab.yaml` and added a `klab` alias (`KUBECONFIG=$HOME/.kube/homelab.yaml kubectl`), so lab commands can't go to another cluster.
- nginx smoke test worked through `port-forward`; both nodes came back by themselves after a reboot. Phase 2 done.
- Chose Argo CD for Phase 3 ([ADR-0005](../decisions/0005-gitops-tool.md)).

## What broke and how I fixed it

- Symptom: the token file on `hl-node2` was `0 bytes`.
  - Cause: `sudoedit` opened nano; I hadn't pasted the token, and nano exited without writing anything.
  - Fix: wrote the token again. Runbook 03 now uses `read -rs` and `sudo tee`, with no editor, and the token doesn't show on screen or land in the shell history.
- Symptom: the agent commands (token file, agent config) were also run on `hl-node1`.
  - Cause: pasted into the wrong SSH window.
  - Fix: on the server, the agent config replaces the server config, which only matters at the next k3s start. Restore it from `~/homelab-bootstrap/k3s/server-config.yaml` and remove the stray token file. Runbook 03 now warns to check the prompt first.
- Symptom: `kubectl label node ...` on `hl-node2` failed with `connection to the server localhost:8080 was refused`.
  - Cause: an agent has no API server and no admin kubeconfig, so `kubectl` fell back to its default address.
  - Fix: run cluster commands on `hl-node1` (`sudo k3s kubectl ...`) or from the Mac.
- Symptom: `kubectl port-forward deploy/hello` said the deployment didn't exist.
  - Cause: in that window `KUBECONFIG` wasn't set, so plain `kubectl` talked to another cluster from `~/.kube/config`.
  - Fix: use `klab` for every lab command; runbook 03 uses it throughout now.

## Follow-ups

- [x] Confirm on `hl-node1`: `/etc/rancher/k3s/config.yaml` matches `server-config.yaml`, and `/etc/rancher/k3s/token` is gone (checked 2026-12-18)
- [x] Deny rules for `klab` in the Claude settings (done 2026-12-18: `klab` is denied for Claude, and the secret rules match anywhere in a `kubectl` command)
- [x] Phase 3: install Argo CD (done 2026-12-18, see [that entry](2026-12-18-argocd-bootstrap.md))
