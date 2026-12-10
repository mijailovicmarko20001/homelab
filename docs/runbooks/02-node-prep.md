# 02: Prepare a node for Kubernetes

Run on **each** node after [01-os-install](01-os-install.md). Everything here is over SSH from your workstation.

Replace `YOUR_USER` with the user you created in the installer. The IPs are the ones in the [inventory](../hardware-inventory.md). Commands marked `# on workstation` run on your Mac; `# on the node` means the node you are preparing (`hl-node1` or `hl-node2`).

Config files are never typed in here: they come from [bootstrap/](../../bootstrap/), which step 2 copies onto the node.

## 1. SSH keys

Shown for `hl-node1` (`192.168.1.11`); for `hl-node2` use `192.168.1.12`.

```bash
# on workstation: create a key if you don't have one
ls ~/.ssh/id_ed25519.pub || ssh-keygen -t ed25519 -C "homelab"

# on workstation: copy it to the node
ssh-copy-id YOUR_USER@192.168.1.11

# on workstation: verify you get in WITHOUT a password prompt
ssh YOUR_USER@192.168.1.11
```

Add both nodes to `~/.ssh/config` on your workstation (once), so `ssh hl-node1` just works. The rest of the runbooks rely on these names.

```text
# ~/.ssh/config on workstation
Host hl-node1
  HostName 192.168.1.11
  User YOUR_USER
Host hl-node2
  HostName 192.168.1.12
  User YOUR_USER
```

**Verify:** `ssh hl-node1 hostname` prints `hl-node1`.

## 2. Copy the bootstrap files to the node

```bash
# on workstation, from the repo root (replace hl-node1 with the node you are preparing)
ssh hl-node1 'rm -rf ~/homelab-bootstrap'
scp -r bootstrap hl-node1:homelab-bootstrap
```

**Verify:** `ssh hl-node1 'ls ~/homelab-bootstrap/host'` lists the three `.conf` files. (The quotes matter: without them, `~` would expand to your home folder on the Mac.)

If you change a file in `bootstrap/` later, commit it and run these two commands again before re-installing it.

## 3. Base packages and updates

```bash
# on the node
sudo apt update && sudo apt full-upgrade -y
sudo apt install -y curl vim htop git tlp lm-sensors rfkill \
  unattended-upgrades open-iscsi nfs-common
```

`open-iscsi` and `nfs-common` are for Longhorn in Phase 4; installing them now saves a trip.

## 4. Turn off password SSH login

Only after step 1 works, or you will lock yourself out.

```bash
# on the node
sudo install -m 644 ~/homelab-bootstrap/host/sshd-hardening.conf /etc/ssh/sshd_config.d/10-homelab.conf
sudo sshd -t && sudo systemctl reload ssh
```

**Verify** in a *new* terminal before closing the current one: `ssh hl-node1` still works. And this one is refused:

```bash
# on workstation
ssh -o PubkeyAuthentication=no hl-node1      # expect: Permission denied (publickey)
```

## 5. Ignore lid close

```bash
# on the node
sudo install -D -m 644 ~/homelab-bootstrap/host/logind-lid.conf /etc/systemd/logind.conf.d/lid.conf
sudo systemctl restart systemd-logind
```

**Verify:** close the lid, wait 30 seconds, then `ping -c 3 hl-node1` from your workstation. It should keep answering.

Optional: turn the console screen off after 60 s so the display doesn't stay lit:

```bash
# on the node
grep -q consoleblank /etc/default/grub || \
  sudo sed -i 's/^GRUB_CMDLINE_LINUX_DEFAULT="\(.*\)"/GRUB_CMDLINE_LINUX_DEFAULT="\1 consoleblank=60"/' /etc/default/grub
sudo update-grub
```

## 6. Battery cap at 80% (TLP)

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

## 7. Temperature sensors

```bash
# on the node
sudo sensors-detect --auto
sensors
```

Normal idle CPU temperatures are roughly 40-55 °C. If you see 80 °C+ at idle with the lid closed, improve ventilation (stand them on their side, or open the lid a little).

## 8. Swap off

Kubernetes expects no swap.

```bash
# on the node
sudo swapoff -a
sudo sed -i '/\sswap\s/ s/^/#/' /etc/fstab
```

**Verify:** `free -h` shows `Swap: 0B`.

## 9. Wi-Fi off

So the node never accidentally uses Wi-Fi for cluster traffic.

```bash
# on the node
sudo rfkill block wifi
```

This persists across reboots. **Verify:** `ip -br addr` shows no IP on any `wlp...` interface.

## 10. Automatic security updates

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

## 11. Name resolution between nodes

Until local DNS exists (Phase 4), add the nodes to `/etc/hosts` on **every** node. The `grep` guard makes it safe to run twice:

```bash
# on the node
grep -q 'hl-node2.home.arpa' /etc/hosts || sudo tee -a /etc/hosts >/dev/null <<'EOF'
192.168.1.11 hl-node1.home.arpa hl-node1
192.168.1.12 hl-node2.home.arpa hl-node2
EOF
```

Debian may already have a `127.0.1.1 hl-nodeX` line for the node itself; that's fine.

## 12. Time sync and time zone

Both nodes must use the same time zone. The installer picks one from the language you chose (English (US) gives a US zone), so set it explicitly. UTC is the usual choice for servers: no daylight-saving jumps, and Kubernetes logs in UTC anyway.

```bash
# on the node
sudo timedatectl set-timezone Etc/UTC
timedatectl
```

**Verify:** `Time zone: Etc/UTC` and `System clock synchronized: yes`. If the clock isn't synchronized: `sudo apt install -y systemd-timesyncd`.

## 13. Final check and reboot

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
```

Tick the Phase 1 boxes in the [plan](../plan.md) and go to [03-k3s-install](03-k3s-install.md).

---

## Static IP fallback

Only if your router can't do DHCP reservations. Debian's installer uses `ifupdown`, configured in `/etc/network/interfaces`.

```bash
# on the node, while it still has its DHCP address: ifupdown only applies dns-nameservers with resolvconf installed
sudo apt install -y resolvconf
```

```bash
# on the node, at its console (not over SSH, in case of a typo)
ip -br link     # get your Ethernet interface name, e.g. enx001122334455
sudo cp /etc/network/interfaces /etc/network/interfaces.bak
sudoedit /etc/network/interfaces
```

Replace the `iface <name> inet dhcp` line for the Ethernet interface with:

```text
auto enx001122334455
iface enx001122334455 inet static
    address 192.168.1.11/24
    gateway 192.168.1.1
    dns-nameservers 192.168.1.1
```

Then `sudo systemctl restart networking` or reboot. Pick an IP outside the router's DHCP pool.

**Verify:**

```bash
# on the node
ip -br addr                     # the Ethernet interface shows 192.168.1.11/24
getent hosts deb.debian.org     # prints an address, so DNS works
```
