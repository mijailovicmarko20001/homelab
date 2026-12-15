#!/usr/bin/env bash
# Prepares a Debian node for k3s: the on-node steps of runbook 02 (fixed IP, then steps 5-14).
# Safe to run again: every step checks first and changes only what differs (ADR-0010).
# Packages are upgraded on every run, like runbook 02 step 5.
#
# Usage, on the node, after runbook 02 steps 1-2 (SSH key, bootstrap copy):
#   sudo bash ~/homelab-bootstrap/host/node-prep.sh hl-node1
#
# Options:
#   --ip ADDRESS     use this address instead of the one in NODE_IPS below (for a new node)
#   --console-blank  turn the built-in screen off after 60 s (changes GRUB, needs a reboot)
#   -h, --help       show this help
set -euo pipefail

# Node name -> fixed IP. Must match docs/hardware-inventory.md (ADR-0009).
declare -A NODE_IPS=(
  [hl-node1]=192.168.1.11
  [hl-node2]=192.168.1.12
)
GATEWAY=192.168.1.1
DOMAIN=home.arpa

# The SSH session from a Mac may carry LC_CTYPE=UTF-8, which Debian doesn't know; perl tools
# (tlp-stat, sensors-detect) then print locale warnings. C.UTF-8 always exists on Debian.
export LC_ALL=C.UTF-8
export DEBIAN_FRONTEND=noninteractive

BOOTSTRAP=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
NEED_REBOOT=0

step() { printf '\n== %s\n' "$*"; }
ok() { printf '   ok: %s\n' "$*"; }
changed() { printf '   changed: %s\n' "$*"; }
die() { printf '\nERROR: %s\n' "$*" >&2; exit 1; }
usage() { sed -n '2,/^set -euo/p' "${BASH_SOURCE[0]}" | sed -e '$d' -e 's/^# \{0,1\}//'; }

# Copy a bootstrap file into place. Returns 0 if it changed, 1 if it was already there.
install_conf() {
  local src="$BOOTSTRAP/$1" dest="$2"
  [[ -f "$src" ]] || die "missing $src; copy the bootstrap folder again (runbook 02 step 2)"
  if [[ -f "$dest" ]] && cmp -s "$src" "$dest"; then
    ok "$dest is up to date"
    return 1
  fi
  install -D -m 644 "$src" "$dest"
  changed "installed $dest"
}

# The three IPv6 settings from sysctl-ipv6-off.conf (all, default, lo); "1 1 0 " means applied.
ipv6_values() {
  sysctl -n net.ipv6.conf.all.disable_ipv6 net.ipv6.conf.default.disable_ipv6 \
    net.ipv6.conf.lo.disable_ipv6 | tr '\n' ' '
}

# --- Arguments and safety checks -------------------------------------------------------

NODE="" IP="" CONSOLE_BLANK=0
while (( $# )); do
  case "$1" in
    --ip) [[ $# -ge 2 ]] || die "--ip needs an address"; IP="$2"; shift 2 ;;
    --console-blank) CONSOLE_BLANK=1; shift ;;
    -h|--help) usage; exit 0 ;;
    -*) die "unknown option $1 (see --help)" ;;
    *) [[ -z "$NODE" ]] || die "give one node name only"; NODE="$1"; shift ;;
  esac
done

[[ -n "$NODE" ]] || { usage; die "give the node name, for example: sudo bash $0 hl-node1"; }
[[ $EUID -eq 0 ]] || die "run it with sudo"
# Guards against running hl-node1's settings on hl-node2, which would give both the same IP.
[[ "$(hostname)" == "$NODE" ]] || die "this machine is '$(hostname)', not '$NODE'"
IP="${IP:-${NODE_IPS[$NODE]:-}}"
[[ -n "$IP" ]] || die "no IP known for $NODE; add it to NODE_IPS or pass --ip"
# .11-.19 is the node range in docs/hardware-inventory.md (.1 gateway, .10 VIP, .30-.49 MetalLB).
[[ "$IP" =~ ^192\.168\.1\.1[1-9]$ ]] || die "$IP must be in the node range 192.168.1.11-.19"
NODE_IPS[$NODE]="$IP"    # so /etc/hosts (step 13) also lists a node set up with --ip

# Key-only SSH (step 6) locks out password logins, so a key must already be in place.
LOGIN_USER="${SUDO_USER:-}"
[[ -n "$LOGIN_USER" && "$LOGIN_USER" != root ]] || die "run it with sudo from your own user, not as root"
LOGIN_HOME=$(getent passwd "$LOGIN_USER" | cut -d: -f6)
[[ -s "$LOGIN_HOME/.ssh/authorized_keys" ]] || die "$LOGIN_USER has no SSH key yet; do runbook 02 step 1 first"

echo "Preparing $NODE with fixed IP $IP (bootstrap files from $BOOTSTRAP)"

# --- Step 5: packages ------------------------------------------------------------------

step "Packages (runbook 02 step 5; resolvconf from step 3)"
apt-get update -q
# --force-confold keeps config files we've already changed when a package upgrade ships a new one.
apt-get full-upgrade -y -q -o Dpkg::Options::=--force-confold
# open-iscsi and nfs-common are for Longhorn (Phase 4); resolvconf applies the static DNS settings.
apt-get install -y -q curl vim htop git tlp lm-sensors rfkill unattended-upgrades \
  open-iscsi nfs-common resolvconf
ok "packages installed and up to date"

# --- Step 3: fixed IP ------------------------------------------------------------------

step "Fixed IP (runbook 02 step 3, ADR-0009)"
NET_CONF=/etc/network/interfaces.d/10-homelab
if [[ -f "$NET_CONF" ]]; then
  grep -q "address $IP/24" "$NET_CONF" || die "$NET_CONF exists with another address; fix it by hand (runbook 02 step 3)"
  IFACE=$(awk '/^iface/ {print $2; exit}' "$NET_CONF")
  # A leftover DHCP stanza for the same interface would fight the static one after a reboot.
  if grep -q "^[^#].*$IFACE" /etc/network/interfaces; then
    sed -i "/^[^#].*$IFACE/ s/^/#/" /etc/network/interfaces
    changed "switched off a leftover DHCP setup for $IFACE in /etc/network/interfaces"
    NEED_REBOOT=1
  fi
  ok "$NET_CONF already sets $IP on $IFACE"
else
  IFACE=$(ip -o route get "$GATEWAY" | sed -n 's/.* dev \([^ ]*\).*/\1/p')
  [[ -n "$IFACE" ]] || die "no interface reaches $GATEWAY; is the Ethernet cable in?"
  [[ "$IFACE" != wl* ]] || die "the route to $GATEWAY uses Wi-Fi ($IFACE); plug in Ethernet first"
  grep -q '^source /etc/network/interfaces.d' /etc/network/interfaces \
    || die "/etc/network/interfaces doesn't read interfaces.d; do step 3 by hand"
  # Don't take an address another device uses; the ARP check catches devices that ignore ping.
  if ! grep -q " $IP/" <<<"$(ip -o -4 addr show dev "$IFACE")"; then
    ping -c 2 -W 1 "$IP" >/dev/null 2>&1 || true
    if grep -q lladdr <<<"$(ip neigh show "$IP")"; then
      die "something on the network already uses $IP"
    fi
  fi
  [[ -f "$BOOTSTRAP/host/network-static.tmpl" ]] || die "missing network-static.tmpl; copy the bootstrap folder again"
  # Keep the installer's original once (a guard rather than cp -n, whose behaviour varies by version).
  [[ -e /etc/network/interfaces.orig ]] || cp /etc/network/interfaces /etc/network/interfaces.orig
  # Write to a temp file first, so a failed run can't leave a half-written config behind.
  sed -e "s/@IFACE@/$IFACE/g" -e "s/@ADDRESS@/$IP/g" "$BOOTSTRAP/host/network-static.tmpl" > "$NET_CONF.tmp"
  mv "$NET_CONF.tmp" "$NET_CONF"
  sed -i "/^[^#].*$IFACE/ s/^/#/" /etc/network/interfaces       # switch off the installer's DHCP setup
  changed "$IFACE gets $IP after the reboot (undo: runbook 02 step 3)"
  NEED_REBOOT=1
fi

# --- Steps 6-8: bootstrap config files --------------------------------------------------

step "Key-only SSH (runbook 02 step 6)"
if install_conf host/sshd-hardening.conf /etc/ssh/sshd_config.d/10-homelab.conf; then
  if ! sshd -t; then
    rm -f /etc/ssh/sshd_config.d/10-homelab.conf    # so a later sshd restart doesn't fail
    die "sshd rejected the config; it was removed again and ssh is unchanged"
  fi
  systemctl reload ssh
  changed "ssh reloaded; password logins are now refused"
fi

step "Ignore lid close (runbook 02 step 7)"
if install_conf host/logind-lid.conf /etc/systemd/logind.conf.d/lid.conf; then
  systemctl restart systemd-logind
fi

if (( CONSOLE_BLANK )); then
  step "Console screen off after 60 s (runbook 02 step 7, optional)"
  if grep -q consoleblank /etc/default/grub; then
    ok "already set"
  else
    sed -i 's/^GRUB_CMDLINE_LINUX_DEFAULT="\(.*\)"/GRUB_CMDLINE_LINUX_DEFAULT="\1 consoleblank=60"/' /etc/default/grub
    update-grub
    changed "GRUB updated"
    NEED_REBOOT=1
  fi
fi

step "Battery cap at 80% (runbook 02 step 8)"
install_conf host/tlp-battery.conf /etc/tlp.d/90-homelab.conf || true
systemctl enable --now tlp >/dev/null || die "the tlp service failed to start; see: systemctl status tlp"
tlp start >/dev/null    # cheap, and applies the thresholds even if the file was already there

# --- Steps 9-14 -------------------------------------------------------------------------

step "Temperature sensors (runbook 02 step 9)"
if grep -q '^coretemp' <<<"$(sensors 2>/dev/null)"; then
  ok "CPU sensor already readable"
else
  sensors-detect --auto >/dev/null
  changed "sensors detected"
fi

step "Swap off (runbook 02 step 10)"
swapoff -a
if grep -qE '^[^#].*\sswap\s' /etc/fstab; then
  sed -i -E '/^[^#].*\sswap\s/ s/^/#/' /etc/fstab
  changed "swap commented out in /etc/fstab"
else
  ok "no swap in /etc/fstab"
fi

step "Wi-Fi off (runbook 02 step 11)"
[[ "$(ip -o route get "$GATEWAY")" != *" dev wl"* ]] || die "you are connected over Wi-Fi; blocking it would cut this session"
rfkill block wifi
ok "Wi-Fi blocked (persists across reboots)"

step "IPv6 off (runbook 02 step 11, ADR-0011)"
# This cuts SSH sessions that use IPv6 (IPv4 ones are untouched); the ~/.ssh/config names use IPv4.
v6_ssh=$(ss -Htn6 state established '( sport = :22 )' | grep -v '\[::1\]' || true)
[[ -z "$v6_ssh" ]] || die "an SSH session uses IPv6, which this step would cut; reconnect over IPv4 (ssh hl-node1) and run again"
if install_conf host/sysctl-ipv6-off.conf /etc/sysctl.d/90-homelab-ipv6-off.conf \
    || [[ "$(ipv6_values)" != "1 1 0 " ]]; then
  # Applies it now; at boot the file applies it before the network comes up.
  sysctl -q -p /etc/sysctl.d/90-homelab-ipv6-off.conf || die "sysctl rejected 90-homelab-ipv6-off.conf"
  changed "IPv6 off on the network interfaces (loopback keeps ::1)"
else
  ok "IPv6 already off"
fi

step "Automatic security updates (runbook 02 step 12)"
if grep -q '"1"' <<<"$(apt-config dump APT::Periodic::Unattended-Upgrade)"; then
  ok "already on"
else
  # The same as answering Yes in "dpkg-reconfigure unattended-upgrades".
  echo 'unattended-upgrades unattended-upgrades/enable_auto_updates boolean true' | debconf-set-selections
  dpkg-reconfigure -f noninteractive unattended-upgrades
  changed "switched on"
fi

step "Node names in /etc/hosts (runbook 02 step 13)"
for name in $(printf '%s\n' "${!NODE_IPS[@]}" | sort); do
  if grep -qE "^${NODE_IPS[$name]//./\\.}\s" /etc/hosts; then
    ok "$name already listed"
  else
    echo "${NODE_IPS[$name]} $name.$DOMAIN $name" >> /etc/hosts
    changed "added $name"
  fi
done

step "Time zone and time sync (runbook 02 step 14)"
timedatectl set-timezone Etc/UTC
if [[ "$(timedatectl show -p NTP --value)" != yes ]]; then
  apt-get install -y -q systemd-timesyncd
  timedatectl set-ntp true
  changed "time sync switched on"
fi
ok "time zone Etc/UTC"
# Right after time sync is switched on, it takes a few seconds to report synchronized.
for _ in {1..15}; do
  [[ "$(timedatectl show -p NTPSynchronized --value)" == yes ]] && break
  sleep 2
done

# --- Summary ----------------------------------------------------------------------------

step "Checks"
# Plain grep (no -q) in piped checks: with pipefail, grep -q quitting early can fail the pipe.
# Each node's line in /etc/hosts (not getent: it returns the 127.0.1.1 line for the node itself).
# shellcheck disable=SC2329  # called through check's eval
hosts_ok() {
  local n
  for n in "${!NODE_IPS[@]}"; do
    grep -qE "^${NODE_IPS[$n]//./\\.}\s.*\s$n(\s|$)" /etc/hosts || return 1
  done
}
# Checks the setting, the file for the next boot, and that no global address is left.
# shellcheck disable=SC2329  # called through check's eval
ipv6_off_ok() {
  [[ "$(ipv6_values)" == "1 1 0 " ]] \
    && cmp -s "$BOOTSTRAP/host/sysctl-ipv6-off.conf" /etc/sysctl.d/90-homelab-ipv6-off.conf \
    && [[ -z "$(ip -6 addr show scope global)" ]]
}
check() { if eval "$2" >/dev/null 2>&1; then ok "$1"; else printf '   FAILED: %s\n' "$1"; FAILED=1; fi; }
FAILED=0
check "fixed IP configured ($IP)"   "grep -q 'address $IP/24' $NET_CONF"
check "password SSH refused"        "sshd -T | grep -x 'passwordauthentication no'"
check "lid close ignored"           "grep -qx 'HandleLidSwitch=ignore' /etc/systemd/logind.conf.d/lid.conf"
check "battery charges 75-80%"      "grep -qx 75 /sys/class/power_supply/BAT0/charge_control_start_threshold && grep -qx 80 /sys/class/power_supply/BAT0/charge_control_end_threshold"
check "no swap in use"              "[ -z \"\$(swapon --show)\" ]"
check "Wi-Fi blocked"               "rfkill list wifi | grep 'Soft blocked: yes'"
check "IPv6 off (lo keeps ::1)"     ipv6_off_ok
check "security updates on"         "apt-config dump APT::Periodic::Unattended-Upgrade | grep '\"1\"'"
check "node names in /etc/hosts"    hosts_ok
check "time zone UTC"               "[ \"\$(timedatectl show -p Timezone --value)\" = Etc/UTC ]"
check "clock synchronized"          "[ \"\$(timedatectl show -p NTPSynchronized --value)\" = yes ]"

echo
echo "Temperatures (normal at idle: 40-55 C):"
sensors 2>/dev/null | grep -E '^(Package id 0|Composite):' | sed 's/^/   /' || true
echo
[[ -e /run/reboot-required ]] && NEED_REBOOT=1    # a package upgrade (often the kernel) asks for one
(( FAILED )) && echo "Some checks failed; see above. Runbook 02 has the manual step for each."
if (( NEED_REBOOT )); then
  echo "Reboot to apply the changes: sudo reboot"
  echo "Afterwards the node answers on $IP; check from your workstation: ping -c 3 $IP"
else
  echo "Done. On a first run, reboot once (sudo reboot) and check runbook 02 step 15."
fi
exit "$FAILED"
