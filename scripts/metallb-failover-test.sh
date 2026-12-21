#!/usr/bin/env bash
# MetalLB Layer 2 failover test (runbook 06, step 5). Runs on the workstation.
#
# Finds the node that announces a LoadBalancer IP, reboots that node over SSH, keeps requesting
# the IP twice a second, and reports how long requests failed and which node took over.
# It only reads the cluster, so it uses the read-only kubeconfig from runbook 04 by default.
# Written for macOS's /bin/bash 3.2 and BSD tools (no bash 4 features, no GNU-only flags).
#
#   scripts/metallb-failover-test.sh              # test hello by name through Traefik on 192.168.1.30
#   scripts/metallb-failover-test.sh --dry-run    # everything except the reboot (30 s of probes)
#   scripts/metallb-failover-test.sh --help
set -u

# Traefik's Service holds the LAN address; the Host header picks hello behind it (runbook 07).
IP="192.168.1.30"
NAMESPACE="traefik"
SERVICE="traefik"
HOST="hello.lab.home.arpa"   # empty: request the bare IP (for a Service that serves it directly)
MAX_SECONDS=600          # give up waiting after this long
HEALTHY_STREAK=20        # this many 200s in a row (about 10 s) counts as recovered
DRY_RUN=0
KC_FILE="${HOMELAB_READONLY_KUBECONFIG:-$HOME/.kube/homelab-claude.yaml}"

usage() {
  cat <<EOF
Usage: $0 [--ip IP] [--host NAME] [--namespace NS] [--service NAME] [--max-seconds N] [--dry-run]

  --ip           LoadBalancer IP to test (default $IP)
  --host         Host header to send, for a router like Traefik (default $HOST; "" for none)
  --namespace    namespace of the Service (default $NAMESPACE)
  --service      name of the Service (default $SERVICE)
  --max-seconds  stop waiting for recovery after N seconds (default $MAX_SECONDS)
  --dry-run      don't reboot; probe for 30 s and print the summary (tests the script)

Kubeconfig: \$HOMELAB_READONLY_KUBECONFIG, default ~/.kube/homelab-claude.yaml (read-only is enough).
SSH: uses your ~/.ssh/config host names (hl-node1, hl-node2); sudo asks for your password.
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --ip) IP="$2"; shift 2 ;;
    --host) HOST="$2"; shift 2 ;;
    --namespace) NAMESPACE="$2"; shift 2 ;;
    --service) SERVICE="$2"; shift 2 ;;
    --max-seconds) MAX_SECONDS="$2"; shift 2 ;;
    --dry-run) DRY_RUN=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

kc() { kubectl --kubeconfig="$KC_FILE" --request-timeout=3s "$@"; }
probe() {
  if [ -n "$HOST" ]; then
    curl -s -o /dev/null -w '%{http_code}' --max-time 1 -H "Host: $HOST" "http://$IP/" 2>/dev/null
  else
    curl -s -o /dev/null -w '%{http_code}' --max-time 1 "http://$IP/" 2>/dev/null
  fi
}
now() { date +%s; }

# The node currently announcing the Service, from MetalLB's ServiceL2Status objects.
announcer() {
  kc -n metallb-system get servicel2statuses \
    -o jsonpath='{range .items[*]}{.status.serviceNamespace}{" "}{.status.serviceName}{" "}{.status.node}{"\n"}{end}' 2>/dev/null \
    | awk -v ns="$NAMESPACE" -v svc="$SERVICE" '$1 == ns && $2 == svc { print $3; exit }'
}

node_ready() {
  kc get node "$1" -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null
}

die() { echo "ERROR: $*" >&2; exit 1; }

# --- Checks before touching anything ---------------------------------------------------------
command -v kubectl >/dev/null || die "kubectl not found"
command -v curl >/dev/null || die "curl not found"
[ -r "$KC_FILE" ] || die "can't read kubeconfig $KC_FILE (runbook 04, or set HOMELAB_READONLY_KUBECONFIG)"

svc_ip=$(kc -n "$NAMESPACE" get svc "$SERVICE" -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null)
[ "$svc_ip" = "$IP" ] || die "Service $NAMESPACE/$SERVICE has external IP '${svc_ip:-none}', expected $IP"

code=$(probe)
[ "$code" = "200" ] || die "http://$IP/${HOST:+ (Host: $HOST)} answers '$code' before the test; fix that first"

OLD_NODE=$(announcer)
[ -n "$OLD_NODE" ] || die "no MetalLB node announces $NAMESPACE/$SERVICE (kubectl -n metallb-system get servicel2statuses)"

echo "Service:   $NAMESPACE/$SERVICE on http://$IP/${HOST:+ (Host: $HOST)} (answers 200)"
echo "Announcer: $OLD_NODE"
if [ "$OLD_NODE" = "hl-node1" ]; then
  echo "Note:      hl-node1 is also the k3s server, so the API is down while it reboots."
  echo "           Pods on it stay in the Service until it's back, so expect a longer outage."
fi

if [ "$DRY_RUN" -eq 0 ]; then
  printf 'Reboot %s now? [y/N] ' "$OLD_NODE"
  read -r answer
  case "$answer" in y|Y|yes) ;; *) echo "Cancelled."; exit 0 ;; esac
fi

# --- Probe loop in the background: one "epoch code" line per probe ---------------------------
LOG=$(mktemp "${TMPDIR:-/tmp/}metallb-failover.XXXXXX") || die "mktemp failed"
( while :; do printf '%s %s\n' "$(now)" "$(probe)" >> "$LOG"; sleep 0.5; done ) &
LOOP_PID=$!
trap 'kill "$LOOP_PID" 2>/dev/null' EXIT INT TERM
sleep 3   # a few good probes before anything happens

if [ "$DRY_RUN" -eq 1 ]; then
  echo "Dry run: not rebooting; probing for 30 s."
  T0=$(now)
else
  echo "Rebooting $OLD_NODE (sudo asks for your password on the node)..."
  T0=$(now)
  ssh -t "$OLD_NODE" 'sudo reboot'   # the connection drops as the node goes down; that's expected
fi

# --- Wait for recovery ------------------------------------------------------------------------
seen_failure=0
NEW_NODE=""
RECOVERED_AT=""
while :; do
  sleep 2
  elapsed=$(( $(now) - T0 ))
  last=$(tail -n 1 "$LOG" | awk '{print $2}')
  failures=$(awk -v t0="$T0" '$1 >= t0 && $2 != "200"' "$LOG" | wc -l | tr -d ' ')
  [ "$failures" -gt 0 ] && seen_failure=1
  current=$(announcer); [ -n "$current" ] || current="? (API unreachable)"
  printf '\r+%3ss  last=%s  failed probes=%s  announcer=%s      ' "$elapsed" "$last" "$failures" "$current"

  streak_ok=$(tail -n "$HEALTHY_STREAK" "$LOG" | awk '$2 != "200" { bad = 1 } END { print (NR >= '"$HEALTHY_STREAK"' && !bad) ? 1 : 0 }')
  if [ "$DRY_RUN" -eq 1 ] && [ "$elapsed" -ge 30 ]; then break; fi
  if [ "$DRY_RUN" -eq 0 ] && [ "$seen_failure" -eq 1 ] && [ "$streak_ok" -eq 1 ]; then
    RECOVERED_AT=$elapsed; NEW_NODE=$current; break
  fi
  if [ "$DRY_RUN" -eq 0 ] && [ "$seen_failure" -eq 0 ] && [ "$elapsed" -ge 120 ]; then
    NEW_NODE=$current; break   # no failure at all within 2 minutes
  fi
  if [ "$elapsed" -ge "$MAX_SECONDS" ]; then echo; echo "Gave up after $MAX_SECONDS s."; break; fi
done
echo

# Wait (briefly) for the rebooted node to be Ready again, so the summary can say so.
READY_AT=""
if [ "$DRY_RUN" -eq 0 ]; then
  echo "Waiting up to 5 minutes for $OLD_NODE to be Ready again..."
  ready_deadline=$(( $(now) + 300 ))
  while [ "$(now)" -lt "$ready_deadline" ]; do
    # Skip the first 20 s: right after the reboot the node may still report its old Ready status.
    if [ $(( $(now) - T0 )) -gt 20 ] && [ "$(node_ready "$OLD_NODE")" = "True" ]; then
      READY_AT=$(( $(now) - T0 )); break
    fi
    sleep 5
  done
fi

kill "$LOOP_PID" 2>/dev/null
# --- Summary ----------------------------------------------------------------------------------
total=$(awk -v t0="$T0" '$1 >= t0' "$LOG" | wc -l | tr -d ' ')
failed=$(awk -v t0="$T0" '$1 >= t0 && $2 != "200"' "$LOG" | wc -l | tr -d ' ')
first_fail=$(awk -v t0="$T0" '$1 >= t0 && $2 != "200" { print $1 - t0; exit }' "$LOG")
last_fail=$(awk -v t0="$T0" '$1 >= t0 && $2 != "200" { t = $1 - t0 } END { if (t != "") print t }' "$LOG")

echo
echo "=== MetalLB failover summary ==="
echo "Service:              $NAMESPACE/$SERVICE on $IP"
[ "$DRY_RUN" -eq 1 ] && echo "Mode:                 dry run (no reboot)"
echo "Announcer before:     $OLD_NODE"
echo "Announcer at the end: ${NEW_NODE:-$(announcer)}"
# The live line can't see moves while the API is down; MetalLB's events record each one.
# (Kubernetes keeps events for about an hour, so this works right after the test.)
moves=$(kc -n "$NAMESPACE" get events --sort-by=.lastTimestamp \
  --field-selector "involvedObject.kind=Service,involvedObject.name=$SERVICE,reason=nodeAssigned" \
  -o jsonpath='{range .items[*]}{.lastTimestamp}{" "}{.message}{"\n"}{end}' 2>/dev/null \
  | while read -r ts msg; do
      e=$(date -j -u -f '%Y-%m-%dT%H:%M:%SZ' "$ts" +%s 2>/dev/null) || continue
      [ "$e" -ge "$T0" ] && echo "                      +$(( e - T0 ))s  $msg"
    done)
if [ -n "$moves" ]; then
  echo "Announcement moves:"
  echo "$moves"
else
  echo "Announcement moves:   none recorded"
fi
echo "Probes after start:   $total, of which failed: $failed"
if [ -n "$first_fail" ]; then
  echo "First failure:        +${first_fail}s"
  echo "Last failure:         +${last_fail}s (outage window about $(( last_fail - first_fail + 1 ))s, mixed results inside it)"
else
  echo "Failures:             none"
fi
[ -n "$RECOVERED_AT" ] && echo "Recovered (${HEALTHY_STREAK} OK):  +${RECOVERED_AT}s"
[ -n "$READY_AT" ] && echo "$OLD_NODE Ready again: +${READY_AT}s"
echo "Raw probe log:        $LOG (epoch seconds, HTTP code; 000 = no answer)"
