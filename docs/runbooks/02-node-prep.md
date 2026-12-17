# 02: Prepare a node for Kubernetes

Run on **each** node after [01-os-install](01-os-install.md). All of it runs over SSH from your workstation; you only need the node's keyboard if step 3 goes wrong.

Steps 1, 2 and 4 run on your workstation. The on-node steps (3 and 5-14) are also in a script, [`node-prep.sh`](../../bootstrap/host/node-prep.sh) ([ADR-0010](../decisions/0010-node-prep-script.md)): see [the quick path](#quick-path-the-node-prep-script) after step 2. The steps below stay the spec: they say what the script does, and you can follow them by hand.

Replace `YOUR_USER` with the user you created in the installer. Commands marked `# on workstation` run on your Mac; `# on the node` means the node you are preparing (`hl-node1` or `hl-node2`).

Config files are never typed in here: they come from [bootstrap/](../../bootstrap/), which step 2 copies onto the node.

| Node | Address now (from runbook 01) | Fixed address after step 3 ([ADR-0009](../decisions/0009-static-node-ips.md)) |
| --- | --- | --- |
| `hl-node1` | its DHCP address, `192.168.1.10x` | `192.168.1.11` |
| `hl-node2` | its DHCP address, `192.168.1.10x` | `192.168.1.12` |

Until step 3, use the node's current DHCP address in place of `DHCP_IP` below.

## 1. SSH keys

```bash
# on workstation: create a key just for the homelab (once); set a passphrase when asked
ls ~/.ssh/id_ed25519_homelab.pub || ssh-keygen -t ed25519 -f ~/.ssh/id_ed25519_homelab -C "homelab"

# on workstation: copy it to the node
ssh-copy-id -i ~/.ssh/id_ed25519_homelab.pub YOUR_USER@DHCP_IP

# on workstation: verify you get in with the key
ssh -i ~/.ssh/id_ed25519_homelab YOUR_USER@DHCP_IP 'hostname'
```

**Verify:** the last command prints the node's name. It may ask `Enter passphrase for key ...` (that's your key, fine), but not `YOUR_USER@...'s password:` (that would mean the key wasn't used).

A separate key keeps the lab apart from your other SSH access: you can replace or revoke it without touching anything else. SSH only tries default key names (`id_ed25519` and so on) on its own, so until step 4 sets up `~/.ssh/config`, each command names the key with `-i`.

## 2. Copy the bootstrap files to the node

```bash
# on workstation, from the repo root
ssh -i ~/.ssh/id_ed25519_homelab YOUR_USER@DHCP_IP 'rm -rf ~/homelab-bootstrap'
scp -i ~/.ssh/id_ed25519_homelab -r bootstrap YOUR_USER@DHCP_IP:homelab-bootstrap
```

**Verify:** `ssh -i ~/.ssh/id_ed25519_homelab YOUR_USER@DHCP_IP 'ls ~/homelab-bootstrap/host'` lists the `.conf` files, `network-static.tmpl` and `node-prep.sh`. (The quotes matter: without them, `~` would expand to your home folder on the Mac.)

If you change a file in `bootstrap/` later, commit it and copy the folder again (with `hl-node1` in place of `YOUR_USER@DHCP_IP` once step 4 is done) before re-installing it.

## Quick path: the node-prep script

After steps 1 and 2, one command does steps 3 and 5-14 on the node. Give it the node's name; it looks up the fixed IP (`.11` or `.12`) and refuses to run if the name doesn't match the machine.

The script checks that your user has an SSH key on the node, but not which one. If you did step 1 with another key, run step 1 again so the node has `id_ed25519_homelab`; step 4's SSH config offers only that key.

```bash
# on workstation: log in (use the DHCP address if step 3 isn't done yet, or hl-node1 after step 4)
ssh -i ~/.ssh/id_ed25519_homelab YOUR_USER@DHCP_IP
```

```bash
# on the node
sudo bash ~/homelab-bootstrap/host/node-prep.sh hl-node1      # hl-node2 on the other node
```

Keep the SSH session open until it finishes: a session cut during the package upgrade can leave `apt` half done (rerun the script to finish it).

It is safe to run again: each step checks first and changes only what differs, so it also finishes a node that is halfway through the runbook. Options: `--help`, `--ip` (a new node not yet in the script), `--console-blank` (step 7's optional screen timeout).

**Verify:** the script ends with a check list where every line says `ok`. A `FAILED` line names a setting; the matching step below shows how to do it by hand.

If the script asks you to reboot, do it. After the reboot that applies the fixed IP, run the after-reboot check in step 3 (it is the only test that DNS works), then step 4 on your workstation, and step 15.

## 3. Fixed IP address

The node gets its permanent address ([ADR-0009](../decisions/0009-static-node-ips.md)). Nothing changes until the reboot at the end, so all of this runs over SSH from your workstation, connected to the DHCP address.

```bash
# on workstation
ssh -i ~/.ssh/id_ed25519_homelab YOUR_USER@DHCP_IP
```

First install `resolvconf`, which applies the DNS settings from the static config:

```bash
# on the node
sudo apt update && sudo apt install -y resolvconf
```

Then write the static config. Set `NODE_IP` for the node you are on:

```bash
# on the node
NODE_IP=192.168.1.11      # 192.168.1.12 on hl-node2
IFACE=$(ip -o route get 192.168.1.1 | sed -n 's/.* dev \([^ ]*\).*/\1/p')
[ -n "$IFACE" ] && echo "interface: $IFACE" || echo "ERROR: no interface found, stop here"
```

**Verify:** it prints `interface: enx...` or `interface: enp...` (the Ethernet adapter), not `wlp...` and not `ERROR`. Write the name into the local inventory file.

```bash
# on the node
# keep the installer's original once; a second run won't overwrite it
[ -e /etc/network/interfaces.orig ] || sudo cp /etc/network/interfaces /etc/network/interfaces.orig

sed -e "s/@IFACE@/$IFACE/g" -e "s/@ADDRESS@/$NODE_IP/g" \
  ~/homelab-bootstrap/host/network-static.tmpl | sudo tee /etc/network/interfaces.d/10-homelab >/dev/null

# switch off the installer's DHCP setup for this interface
sudo sed -i "/^[^#].*$IFACE/ s/^/#/" /etc/network/interfaces
```

**Verify** before rebooting:

```bash
# on the node
grep '^source /etc/network/interfaces.d' /etc/network/interfaces    # the .d folder is read
grep "$IFACE" /etc/network/interfaces                               # only commented (#) lines
cat /etc/network/interfaces.d/10-homelab                            # your interface and address, no @...@ left
```

Then reboot. The SSH session closes, and the node comes back on its new address:

```bash
# on the node
sudo reboot
```

**Verify** about a minute later, from your workstation:

```bash
# on workstation, in Terminal.app (192.168.1.12 for hl-node2)
ping -c 3 192.168.1.11
ssh -i ~/.ssh/id_ed25519_homelab YOUR_USER@192.168.1.11 'ip -br addr; ip route | grep default; getent hosts deb.debian.org'
```

Expect: replies to the ping; then the Ethernet interface with `192.168.1.11/24`, `default via 192.168.1.1`, and an address for `deb.debian.org` (so DNS works). SSH asks you to confirm the host again because the address is new; answer `yes`.

**If the node doesn't come back**, go to its keyboard, log in, and undo it; the node returns to DHCP:

```bash
# on the node, at its console
sudo cp /etc/network/interfaces.orig /etc/network/interfaces
sudo rm /etc/network/interfaces.d/10-homelab
sudo reboot
```

## 4. SSH names

Add both nodes to `~/.ssh/config` on your workstation (once), so `ssh hl-node1` just works. The rest of the runbooks rely on these names. Do this after step 3 on both nodes, because the names point at the fixed addresses.

Replace `YOUR_USER` with the user you created on the nodes in the installer, not your workstation's user. The command adds the block only if it isn't there yet:

```bash
# on workstation
mkdir -p ~/.ssh && touch ~/.ssh/config && chmod 600 ~/.ssh/config
grep -q '^Host hl-node1' ~/.ssh/config && echo "already there, edit ~/.ssh/config by hand" || cat >> ~/.ssh/config <<'EOF'

Host hl-node1 hl-node2
  User YOUR_USER
  IdentityFile ~/.ssh/id_ed25519_homelab
  # offer only this key, not every key you have
  IdentitiesOnly yes
  AddKeysToAgent yes
  # macOS: remember the key's passphrase in the Keychain
  UseKeychain yes
Host hl-node1
  HostName 192.168.1.11
Host hl-node2
  HostName 192.168.1.12
EOF
```

**Verify:** `ssh hl-node1 hostname` prints `hl-node1` (and `ssh hl-node2 hostname` prints `hl-node2`). If it logs in as the wrong user, an earlier `Host *` block in `~/.ssh/config` sets `User` first (the first value wins); move this block above it.

## 5. Base packages and updates

```bash
# on the node
sudo apt update && sudo apt full-upgrade -y
sudo apt install -y curl vim htop git tlp lm-sensors rfkill \
  unattended-upgrades open-iscsi nfs-common
```

`open-iscsi` and `nfs-common` are for Longhorn in Phase 4; installing them now saves a trip.

## 6. Turn off password SSH login

Only after step 1 works, or you will lock yourself out.

```bash
# on the node
sudo install -m 644 ~/homelab-bootstrap/host/sshd-hardening.conf /etc/ssh/sshd_config.d/10-homelab.conf
sudo sshd -t && sudo systemctl reload ssh
```

**Verify** in a *new* terminal before closing the current one: `ssh hl-node1` (or `ssh hl-node2`) still works. And this one is refused:

```bash
# on workstation
ssh -o PubkeyAuthentication=no hl-node1      # expect: Permission denied (publickey)
```

## 7. Ignore lid close

```bash
# on the node
sudo install -D -m 644 ~/homelab-bootstrap/host/logind-lid.conf /etc/systemd/logind.conf.d/lid.conf
sudo systemctl restart systemd-logind
```

**Verify:** close the lid, wait 30 seconds, then `ping -c 3 192.168.1.11` (`.12` for hl-node2) from your workstation. It should keep answering. (`ping` doesn't use the names from `~/.ssh/config`; only `ssh` and `scp` do.)

Optional: turn the console screen off after 60 s so the display doesn't stay lit:

```bash
# on the node
grep -q consoleblank /etc/default/grub || \
  sudo sed -i 's/^GRUB_CMDLINE_LINUX_DEFAULT="\(.*\)"/GRUB_CMDLINE_LINUX_DEFAULT="\1 consoleblank=60"/' /etc/default/grub
sudo update-grub
```

## 8. Battery cap at 80% (TLP)

```bash
# on the node
sudo install -D -m 644 ~/homelab-bootstrap/host/tlp-battery.conf /etc/tlp.d/90-homelab.conf
sudo systemctl enable --now tlp
sudo tlp start
```

**Verify:**

```bash
# on the node
sudo tlp-stat -b | grep -Ei 'charge_control|thresh'
```

You should see start 75 and stop 80. If the battery is above 80% it won't drain down by itself; it just stops charging until it falls below 75%.

`USB_AUTOSUSPEND=0` in that file matters: without it, USB power saving can drop the USB Ethernet adapter at random.

## 9. Temperature sensors

```bash
# on the node
sudo sensors-detect --auto
sensors
```

Normal idle CPU temperatures are roughly 40-55 °C. If you see 80 °C+ at idle with the lid closed, improve ventilation (stand them on their side, or open the lid a little).

## 10. Swap off

Kubernetes expects no swap.

```bash
# on the node
sudo swapoff -a
sudo sed -i '/\sswap\s/ s/^/#/' /etc/fstab
```

**Verify:** `free -h` shows `Swap: 0B`.

## 11. Wi-Fi and IPv6 off

Wi-Fi off, so the node never accidentally uses Wi-Fi for cluster traffic:

```bash
# on the node
sudo rfkill block wifi
```

This persists across reboots. **Verify:** `ip -br addr` shows no IP on any `wlp...` interface.

IPv6 off, because the router gives each node a public IPv6 address that may be reachable from the internet, and the cluster is IPv4-only ([ADR-0011](../decisions/0011-ipv6-off-on-nodes.md)). Do this over the node's IPv4 address (`ssh hl-node1` uses it), not over IPv6:

```bash
# on the node
sudo install -D -m 644 ~/homelab-bootstrap/host/sysctl-ipv6-off.conf /etc/sysctl.d/90-homelab-ipv6-off.conf
sudo sysctl -q -p /etc/sysctl.d/90-homelab-ipv6-off.conf
```

**Verify:**

```bash
# on the node
cat /proc/sys/net/ipv6/conf/{all,default,lo}/disable_ipv6    # all, default, lo
ip -6 addr show scope global
```

Expect `1`, `1`, `0`, and nothing from the second command; `::1` on `lo` stays, because it never leaves the machine. Reading `/proc` works without `sudo`, unlike `sysctl`, which is in `/usr/sbin` and only on root's PATH. Step 15 checks it again after a reboot.

## 12. Automatic security updates

```bash
# on the node
sudo dpkg-reconfigure -plow unattended-upgrades   # answer Yes
```

**Verify:**

```bash
# on the node
apt-config dump APT::Periodic::Unattended-Upgrade    # expect: APT::Periodic::Unattended-Upgrade "1";
```

(`systemctl status unattended-upgrades` shows active even when the daily job is switched off, so it isn't proof.)

## 13. Name resolution between nodes

Until local DNS exists (Phase 4), add the nodes to `/etc/hosts` on **every** node. The `grep` guard makes it safe to run twice. It looks for the IP, not the name, because the installer already put a `127.0.1.1 hl-nodeX.home.arpa` line in:

```bash
# on the node
grep -q '^192\.168\.1\.12\s' /etc/hosts || sudo tee -a /etc/hosts >/dev/null <<'EOF'
192.168.1.11 hl-node1.home.arpa hl-node1
192.168.1.12 hl-node2.home.arpa hl-node2
EOF
```

Debian may already have a `127.0.1.1 hl-nodeX` line for the node itself; that's fine.

## 14. Time sync and time zone

Both nodes must use the same time zone. The installer picks one from the language you chose (English (US) gives a US zone), so set it explicitly. UTC is the usual choice for servers: no daylight-saving jumps, and Kubernetes logs in UTC anyway.

```bash
# on the node
sudo timedatectl set-timezone Etc/UTC
timedatectl
```

**Verify:** `Time zone: Etc/UTC` and `System clock synchronized: yes`. If the clock isn't synchronized: `sudo apt install -y systemd-timesyncd`.

## 15. Final check and reboot

Skip the reboot if the node has just rebooted (for example after the script).

```bash
# on the node
sudo reboot
```

After it comes back:

```bash
# on the node
ping -c 3 hl-node2      # from hl-node1 (and vice versa)
free -h                 # no swap
sensors                 # sane temps
sudo tlp-stat -b | grep -i thresh
ip -6 addr              # only lo, with ::1 (IPv6 stayed off through the boot)
```

Tick the Phase 1 boxes in the [plan](../plan.md) and go to [03-k3s-install](03-k3s-install.md).
