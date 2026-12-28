# 13: Traefik ends TLS, with the lab's CA

Makes Traefik serve HTTPS for every `*.lab.home.arpa` app with a wildcard certificate from the lab's CA, and redirects plain HTTP to HTTPS. Argo CD's UI moves from TLS passthrough to an HTTPRoute: Traefik ends the browser's TLS, then re-encrypts to Argo CD, which gets its own certificate from the same CA. Your Mac trusts the CA once, and the certificate warning is gone. Like the earlier components, it is installed by merging a pull request. Run it after [10-cert-manager](10-cert-manager.md), from your workstation.

Why: [ADR-0017](../decisions/0017-tls-at-traefik-re-encrypt-to-argocd.md) (re-encrypt to Argo CD, and why the HTTPS listener is a ListenerSet), building on [ADR-0013](../decisions/0013-gateway-api-for-routing.md).

The files:

| File | What it does |
| --- | --- |
| [`infrastructure/traefik/values.yaml`](../../infrastructure/traefik/values.yaml) | The Gateway drops its passthrough listener on 443 and accepts ListenerSets from the `traefik` namespace |
| [`clusters/homelab/apps/traefik-tls.yaml`](../../clusters/homelab/apps/traefik-tls.yaml) | Application for `infrastructure/traefik/tls/`, sync wave `-4`, after cert-manager |
| [`infrastructure/traefik/tls/`](../../infrastructure/traefik/tls/) | The wildcard certificate `lab-wildcard`, the ListenerSet `lab-https` (HTTPS on 443 with that certificate), and the redirect from HTTP to HTTPS |
| [`clusters/homelab/apps/argocd-routes.yaml`](../../clusters/homelab/apps/argocd-routes.yaml) | Moves from sync wave `-7` to `-3`, after `traefik-tls` |
| [`infrastructure/argocd/routes/`](../../infrastructure/argocd/routes/) | Argo CD's HTTPRoute (replacing the TLSRoute), its server certificate `argocd-server-tls`, the BackendTLSPolicy that makes Traefik re-encrypt and check that certificate, and the ConfigMap `homelab-ca` with the CA's public certificate (step 2) |
| [`apps/hello/httproute-hello.yaml`](../../apps/hello/httproute-hello.yaml) | hello attaches to the HTTPS listener too, and keeps plain HTTP for the earlier runbooks' checks |

How it fits together:

- **The wildcard certificate** covers every `*.lab.home.arpa` name, so a new app gets HTTPS just by attaching its HTTPRoute to the listener `lab-https`. cert-manager renews it every 90 days, and Traefik picks up the new one by itself.
- **The ListenerSet `lab-https`** adds the HTTPS listener to Traefik's Gateway. It isn't in Traefik's own values because Traefik syncs before cert-manager. A Gateway listener pointing at a certificate that doesn't exist yet makes Argo CD mark the Gateway Degraded, which would stall every later sync wave. Inside `traefik-tls`, the certificate syncs first (wave `0`) and the ListenerSet once it is Ready (wave `1`).
- **Argo CD** gets two TLS connections: browser to Traefik with the wildcard certificate, then Traefik to `argocd-server` with Argo CD's own certificate. The **BackendTLSPolicy** tells Traefik to use TLS on that second hop, and to accept only a certificate signed by the lab's CA for `argocd-server.argocd.svc.cluster.local`. For that check, Traefik needs the CA's public certificate in a ConfigMap. Nothing in the cluster copies it there, so step 2 does, by hand.
- **Plain HTTP** to any `*.lab.home.arpa` name gets a redirect to HTTPS. hello's own route names its host exactly, which wins over the wildcard, so `http://hello.lab.home.arpa` keeps working.

Versions: nothing new is installed. Traefik **v3.8.3** (chart 43.4.0) supports ListenerSets and BackendTLSPolicy, and k3s ships the Gateway API CRDs **v1.7.0**, where both are in the standard channel.

## 1. Export the CA's certificate, and trust it on the Mac

The CA's public certificate is in the Secret `homelab-ca`, next to its private key. Copy only the certificate out; it's public by design. Claude can't read Secrets, so you do this step.

```bash
# on workstation
klab -n cert-manager get secret homelab-ca -o jsonpath='{.data.tls\.crt}' | base64 -d > ~/homelab-ca.crt
openssl x509 -in ~/homelab-ca.crt -noout -subject -enddate
```

**Verify:** the subject contains `homelab internal CA`, and `notAfter` is about ten years after the CA was created (December 2036 for the current one). If either is missing, the export picked up something else: run the first line again.

Trust it for the whole Mac. Safari, Chrome and most command-line tools use the System keychain:

```bash
# on workstation
sudo security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain ~/homelab-ca.crt
security verify-cert -c ~/homelab-ca.crt
```

**Verify:** the last command ends with `certificate verification successful`. Firefox uses its own store, unless `security.enterprise_roots.enabled` is on in `about:config` (the default on macOS in recent versions).

## 2. Put the CA's certificate in Git

Traefik checks Argo CD's certificate against the ConfigMap `homelab-ca`. Its file in Git holds the CA's public certificate: the one from 2026-12-28, added together with this runbook's other files. Compare it with the cluster's CA, exported in step 1:

```bash
# on workstation, from the repo root
git switch main && git pull --ff-only
f=infrastructure/argocd/routes/configmap-homelab-ca.yaml
sed -n '/BEGIN CERTIFICATE/,/END CERTIFICATE/p' "$f" | sed 's/^    //' | openssl x509 -noout -fingerprint -sha256
openssl x509 -in ~/homelab-ca.crt -noout -fingerprint -sha256
```

**Verify:** both lines print a `sha256 Fingerprint=...`. If they're the same, Git already has the right certificate: skip to step 4. If they differ (a rebuilt cluster has a new CA), replace it on a new branch:

```bash
# on workstation, from the repo root
git switch -c lab-ca-certificate
f=infrastructure/argocd/routes/configmap-homelab-ca.yaml
{ sed '/^  ca\.crt: |$/q' "$f"; sed 's/^/    /' ~/homelab-ca.crt; } > "$f.new" && mv "$f.new" "$f"
sed -n '/BEGIN CERTIFICATE/,/END CERTIFICATE/p' "$f" | sed 's/^    //' | openssl x509 -noout -fingerprint -sha256
```

**Verify:** the last line prints the same fingerprint as `~/homelab-ca.crt` above. If it prints an error, the file lost its indentation. Restore it, then run the whole block above again, without its first line (the branch exists already):

```bash
# on workstation, from the repo root
git checkout -- infrastructure/argocd/routes/configmap-homelab-ca.yaml
```

## 3. Merge the new certificate

Only when step 2 replaced the certificate. Commit it and open a pull request ([runbook 09](09-ci.md) step 7 explains each command):

```bash
# on workstation, from the repo root, on the branch lab-ca-certificate
git add infrastructure/argocd/routes/configmap-homelab-ca.yaml
git commit -m "Replace the lab CA's public certificate for Argo CD's backend TLS (runbook 13)"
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

**Verify:** this prints `MERGED`. Auto-merge waits for the checks, so it can take a minute:

```bash
# on workstation, from the repo root
gh pr view --json state --jq .state
```

Then clean up:

```bash
# on workstation, from the repo root
git switch main
git pull --ff-only
git branch -D lab-ca-certificate
```

## 4. Watch Argo CD switch over

The first time, the switch starts when the pull request that added this runbook's files is merged. Within about 3 minutes, Argo CD syncs Traefik's new Gateway, creates `traefik-tls`, and moves `argocd-routes`. For a minute or two during the switch, `https://argocd.lab.home.arpa` doesn't answer, and `hello` and `argocd-routes` can show Degraded while their HTTPS listener doesn't exist yet. If you need the UI in that time, use the port-forward from [runbook 05](05-argocd-bootstrap.md).

```bash
# on workstation
klab -n argocd get applications                     # traefik-tls is new; all twelve Synced and Healthy
klab get certificate -A                             # lab-wildcard and argocd-server-tls: READY True
klab -n traefik get listenerset lab-https -o jsonpath='{.status.conditions[?(@.type=="Programmed")].status}{"\n"}'
klab -n argocd get backendtlspolicy argocd-server -o jsonpath='{.status.ancestors[*].conditions[?(@.type=="Accepted")].status}{"\n"}'
klab -n argocd logs deploy/argocd-server | grep 'Loading TLS' | tail -1
```

**Verify:**

- All twelve Applications are `Synced` and `Healthy`.
- Both new certificates show `READY` `True`, next to `homelab-ca` and `bitwarden-tls-certs`.
- The ListenerSet prints `True` (programmed into Traefik).
- The BackendTLSPolicy prints `True` (accepted by Traefik).
- Argo CD's last `Loading TLS configuration` line ends with `argocd/argocd-server-tls`: it switched to the lab CA's certificate. If it still ends with `argocd-secret`, see step 6.

## 5. Check HTTPS from the Mac

```bash
# on workstation
curl -s --resolve argocd.lab.home.arpa:443:192.168.1.30 https://argocd.lab.home.arpa/ | grep '<title>'
curl -s --resolve hello.lab.home.arpa:443:192.168.1.30 https://hello.lab.home.arpa/ | grep '<title>'
curl -sI --resolve argocd.lab.home.arpa:80:192.168.1.30 http://argocd.lab.home.arpa/ | grep -iE '^HTTP|^location'
curl -s --resolve hello.lab.home.arpa:80:192.168.1.30 http://hello.lab.home.arpa/ | grep '<title>'
```

**Verify:**

- The first line prints `<title>Argo CD</title>`, with no `-k`: the certificate is trusted, and Traefik's second hop to Argo CD works.
- The second prints `<title>Welcome to nginx!</title>`.
- The third prints a `301` and `location: https://argocd.lab.home.arpa/`.
- The fourth still prints `<title>Welcome to nginx!</title>`, over plain HTTP.

If the first line prints nothing, run it without `| grep` and `-s`: a certificate error means step 1 isn't done (or the Mac's `curl` doesn't use the keychain: add `--cacert ~/homelab-ca.crt` to tell). An `Internal Server Error` or `Bad Gateway` means the second hop failed (step 6).

See which certificate Traefik serves:

```bash
# on workstation
openssl s_client -connect 192.168.1.30:443 -servername argocd.lab.home.arpa -CAfile ~/homelab-ca.crt </dev/null 2>/dev/null | grep 'Verify return code'
openssl s_client -connect 192.168.1.30:443 -servername argocd.lab.home.arpa </dev/null 2>/dev/null | openssl x509 -noout -text | grep -E 'Issuer:|DNS:|Not After'
```

**Verify:** `Verify return code: 0 (ok)`. The certificate's issuer is `homelab internal CA`, its name is `DNS:*.lab.home.arpa`, and it expires about 90 days from now.

The browser needs the name too. Until local DNS exists (Phase 4), the Mac's `/etc/hosts` provides it. Runbook 07 added this line in a step it now skips, so add it here if it's missing:

```bash
# on workstation
grep -q 'argocd\.lab\.home\.arpa' /etc/hosts || echo '192.168.1.30 argocd.lab.home.arpa' | sudo tee -a /etc/hosts
dscacheutil -q host -a name argocd.lab.home.arpa
```

**Verify:** `dscacheutil` prints `ip_address: 192.168.1.30`.

Then open <https://argocd.lab.home.arpa> in the browser: no warning, and the lock shows a certificate issued by `homelab internal CA`. Log in as before.

## 6. If something is stuck

| Symptom | Likely cause | Look at |
| --- | --- | --- |
| `traefik-tls` stays `Progressing` | The wildcard certificate isn't issued, so its ListenerSet waits (wave `1`) | `klab -n traefik describe certificate lab-wildcard`, and cert-manager's logs: `klab -n cert-manager logs deploy/cert-manager --tail=50` |
| The ListenerSet isn't `Accepted` | Traefik's Gateway doesn't allow it yet (the `traefik` Application hasn't synced the new values) | `klab -n traefik describe listenerset lab-https`; `klab -n traefik get gateway traefik-gateway -o yaml` shows `allowedListeners` |
| HTTPS shows `TRAEFIK DEFAULT CERT` | No listener serves that name with a certificate: the ListenerSet isn't programmed, or the name isn't under `*.lab.home.arpa` | The ListenerSet's status (step 4) and Traefik's logs: `klab -n traefik logs deploy/traefik --tail=50` |
| Argo CD answers `Internal Server Error` or `Bad Gateway` | Traefik doesn't accept Argo CD's certificate: the ConfigMap holds another CA's certificate (step 2's fingerprints differ), or Argo CD still serves its own self-signed one: `argocd-server-tls` isn't issued yet, or Argo CD didn't reload (its Secret lacks the label `app.kubernetes.io/part-of: argocd` that the Certificate's `secretTemplate` sets) | Traefik's log names the reason: `klab -n traefik logs deploy/traefik --tail=50 \| grep 500` (`unknown authority`: a certificate from another CA). Argo CD's log says which certificate it loaded: `klab -n argocd logs deploy/argocd-server \| grep 'Loading TLS'` should end with `argocd-server-tls`, not `argocd-secret`. Then `klab -n argocd get certificate argocd-server-tls`, and step 2's fingerprints |
| The browser still warns | The Mac doesn't trust the CA (step 1's verify), Firefox uses its own store, or the browser cached the old certificate | Step 1; reload the page, or restart the browser |
| `hello` or `argocd-routes` stays Degraded for more than 5 minutes | Their HTTPS listener doesn't exist: `traefik-tls` isn't Healthy | The rows above |

**On a rebuilt cluster,** the lab's CA is new. Its certificate in Git and on your Mac are then the old one's: Argo CD's UI answers with an error, and browsers warn. Remove the old CA from the Mac, then do steps 1 to 3 again:

```bash
# on workstation
sudo security delete-certificate -c "homelab internal CA" /Library/Keychains/System.keychain
```

**Verify:** after step 1 has exported and trusted the new CA, this ends with `certificate verification successful`:

```bash
# on workstation
security verify-cert -c ~/homelab-ca.crt
```

## 7. Record it

- Tick **Traefik ends TLS itself** in Phase 4 of the [plan](../plan.md).
- Update [`docs/architecture.md`](../architecture.md):
  - the Argo CD children: `traefik-tls` (wave -4) is new, and `argocd-routes` moves to wave -3;
  - how a request reaches Argo CD (re-encrypted, no longer passed through) and the diagram's label;
  - "Where state and credentials live": the CA's public certificate, in Git and in the Mac's System keychain;
  - the weak spot "HTTPS isn't trusted yet": trusted on the Mac now, on other devices once they trust the CA;
  - the Certificates bullet: Traefik and Argo CD now serve certificates from the CA.
- Update [`docs/networking.md`](../networking.md):
  - the sync-wave table (`-4`, `-3`) and the retry sentence after it;
  - "or the TLS SNI for passthrough" near the top;
  - section 8: the passthrough text, the TLSRoute row of the objects table, and the `websecure` row of the listeners table;
  - the Argo CD section's "UI through Traefik" bullet;
  - section 10's ports table (443 and 8443);
  - the troubleshooting rows about TLSRoutes and `TRAEFIK DEFAULT CERT`;
  - "What changes next".
- Update [runbook 07](07-traefik.md):
  - the file table at the top: the `values.yaml` row (no passthrough listener), and the `argocd-routes` and `infrastructure/argocd/routes/` rows (wave `-3`, an HTTPRoute with a BackendTLSPolicy);
  - "How it fits together": the Gateway has only the `web` listener, and HTTPS comes from the ListenerSet;
  - step 2: `argocd-routes` is wave `-3`, after cert-manager, so it doesn't come up with Traefik;
  - step 6 already says that this runbook replaces it: rewrite it to describe the HTTPS route through Traefik, or shorten it to a pointer here, and update step 7's TLSRoute row the same way.
- Write a journal entry for the day.
- Commit on a branch, and open a pull request.
