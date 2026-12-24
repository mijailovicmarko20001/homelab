# 08: Temporary desktop workload on hl-node1

Gives a second user a desktop on `hl-node1` with Vivado 2020.1, for a Digilent Nexys A7-100T FPGA board, while k3s keeps running. They work at the laptop itself: its own screen, keyboard and USB port. Remote access with X2Go is set up too, but it was too slow to use from a Windows VM (step 13). Nothing in the lab is reinstalled or stopped: everything here is added on top, and step 17 removes it again. Run it after [07-traefik](07-traefik.md), from your workstation and `hl-node1`.

Why: [ADR-0014](../decisions/0014-temporary-desktop-on-hl-node1.md) (a container next to k3s, with limits, instead of a reinstall, a dual boot or stopping the lab).

The pieces:

| Piece | What it does |
| --- | --- |
| XFCE and a minimal X server | A desktop on the laptop's own screen. It starts after a password login at the text console; there's no display manager, so the node still boots to a text login |
| X2Go server | Optional remote access to the same desktop over SSH |
| The account `DESKTOP_USER` | No sudo. A password for the console only (sshd accepts keys only), plus your key and optionally theirs for SSH |
| [`bootstrap/host/user-slice-limits.conf`](../../bootstrap/host/user-slice-limits.conf) | Caps user sessions at 16 GB and gives k3s priority on the CPU |
| [`bootstrap/host/polkit-desktop-no-power.rules`](../../bootstrap/host/polkit-desktop-no-power.rules) | Stops the account from powering off, rebooting or suspending the cluster's only server |
| distrobox `vivado` (Ubuntu 18.04, rootless podman) | Vivado 2020.1 doesn't support Debian 13 and needs older libraries; the container has them. Vivado itself lives in the account's home folder |
| [`bootstrap/desktop/`](../../bootstrap/desktop/) | A `vivado` command that runs Vivado in the container, desktop icons, and the auto-start of the desktop |
| Vivado's USB cable rules | Let the account program the board, from inside the container |
| Firefox ESR | Webmail, file transfers and documentation, next to Vivado |

Versions: Vivado **2020.1** (Vivado HL WebPACK, the free edition, which covers the Artix-7 100T), container image `docker.io/library/ubuntu:18.04`. Debian 13 packages: x2goserver 4.1.0.6, distrobox 1.8.1.2, podman 5.4.2, iptables 1.8.11 (whatever `apt` installs; the versions don't matter beyond step 4's iptables check).

**Have ready before you start:** a free AMD account, for the Vivado download (step 2).

Most `hl-node1` steps use these definitions. Paste them into every new SSH session for this runbook, like `K3S_VERSION` in [runbook 03](03-k3s-install.md); the commands that need them stop with an error if they're missing.

```bash
# on hl-node1, in every new SSH session for this runbook
DESKTOP_USER=REPLACE_ME     # the second user's account name; never committed
DESKTOP_PKGS="xfce4 xfce4-terminal dbus-x11 dbus-user-session x2goserver x2goserver-xsession podman distrobox uidmap passt xserver-xorg-core xserver-xorg-input-libinput xinit firefox-esr"
# Packages that would fight the node's setup, if an install or upgrade pulled them in.
UNWANTED='^Remv|network-manager|connman|systemd-resolved|power-profiles-daemon|xfce4-power-manager|lightdm|gdm3|sddm|iptables|nftables'
# The host settings this runbook must not change: TLP, k3s, boot target, lid, address, DNS.
host_state() {
  systemctl is-active tlp k3s; systemctl get-default
  grep '^HandleLidSwitch' /etc/systemd/logind.conf.d/lid.conf
  ip -4 -br addr | grep -v '^lo'; grep '^nameserver' /etc/resolv.conf
}
installed_pkgs() { dpkg-query -W -f '${db:Status-Abbrev} ${Package}\n' | awk '$1 == "ii" { print $2 }' | LC_ALL=C sort; }
```

## 1. Preflight

Record the host as it is now: its settings and every installed package (step 17 compares against both).

```bash
# on hl-node1
host_state | tee ~/host-state-before.txt
installed_pkgs > ~/packages-before.txt
df -h /
```

**Verify:**

- `host_state` prints `active` twice, `graphical.target` (Debian's default; without a display manager it still means a text login) and the three `HandleLidSwitch...=ignore` lines.
- It prints `192.168.1.11/24` on the Ethernet interface. `flannel.1` and `cni0` (k3s's pod network) appear too, which is normal.
- Then the DNS servers.
- `df` shows at least 100 GB available: the installer takes about 36 GB, as much again unpacked, and Vivado about 30 GB.

Then simulate the install with fresh package lists, without recommended packages, and look for anything that would fight the node's setup:

```bash
# on hl-node1
sudo apt-get update
apt-get install -s --no-install-recommends ${DESKTOP_PKGS:?paste the definitions at the top first} \
  | grep -E '^(Inst|Remv)' | grep -E "${UNWANTED:?}" || echo "nothing unwanted"
```

**Verify:** one line, `Inst iptables (1.8.11-...)`. Podman's network plugins depend on it, and step 4 checks it agrees with k3s. Anything else, stop here and tell Claude what it printed:

- **NetworkManager, connman or systemd-resolved** would take over DNS.
- **power-profiles-daemon** would remove TLP.
- **A desktop power manager or a display manager** could override the lid setting ([ADR-0006](../decisions/0006-laptop-power-and-lid.md)).
- **`nftables`, or an `iptables` version other than 1.8.11,** could change how k3s's networking writes its firewall rules.

## 2. Download the installer onto the node

The installer is about 36 GB. Downloading it straight onto `hl-node1` saves copying it across the network afterwards.

1. In a browser on any computer, sign in to AMD's download page for **Vivado 2020.1** (the Downloads archive, version 2020.1).
2. Pick **Xilinx Unified Installer 2020.1: Linux/Windows Single-File Download** (`Xilinx_Unified_2020.1_0602_1208.tar.gz`, TAR/GZIP, about 35.5 GB) and fill in the export form.
3. When the browser starts the download, open its download list, copy the download link, and cancel the download in the browser.

The link is signed for your account and expires within a day: never commit it or paste it anywhere public. Start the download in the background, so it survives the SSH session. The command starts with a space, which keeps it, and the link, out of your shell history (Debian's default `HISTCONTROL=ignoreboth`):

```bash
# on hl-node1 (your own user)
 cd ~ && nohup curl -fL -o Xilinx_Unified_2020.1_0602_1208.tar.gz 'PASTE_THE_LINK' > ~/vivado-download.log 2>&1 &
```

Steps 3 to 8 can run while it downloads. To see how far it is:

```bash
# on hl-node1 (your own user)
ls -lh ~/Xilinx_Unified_2020.1_0602_1208.tar.gz
pgrep -a curl || echo "download finished"
```

When it's finished, check the archive is whole. AMD's page may show no checksum for this file; `gzip -t` reads the whole archive and checks gzip's own built-in checksums instead (several minutes):

```bash
# on hl-node1 (your own user)
tail -c 300 ~/vivado-download.log; echo
gzip -t ~/Xilinx_Unified_2020.1_0602_1208.tar.gz && echo "archive OK"
```

**Verify:** `ls -lh` shows about `36G`, and `archive OK`. If AMD's page does list an MD5 or SHA-256, compare `md5sum` or `sha256sum` of the file too. If `curl` stopped early, the log says why; an expired link needs a fresh one (items 1-3 above).

## 3. Copy the bootstrap files

```bash
# on workstation, from the repo root
ssh hl-node1 'rm -rf ~/homelab-bootstrap' && scp -r bootstrap hl-node1:homelab-bootstrap
ssh hl-node1 'ls ~/homelab-bootstrap/host/user-slice-limits.conf ~/homelab-bootstrap/desktop/'
```

**Verify:** the path, then `profile-start-desktop.sh`, `vivado-wrapper.sh` and `vivado.desktop`.

## 4. Install the desktop, X2Go and podman

```bash
# on hl-node1
sudo apt-get install -y --no-install-recommends ${DESKTOP_PKGS:?paste the definitions at the top first}
host_state | diff ~/host-state-before.txt - && echo "host unchanged"
```

**Verify:** `host unchanged`. Any difference means a package changed a lab setting: tell Claude before going on.

Then check the new `iptables` agrees with k3s. k3s ships its own copy and uses the host's when there is one, so both must be the same version and write through the same backend (nf_tables). `iptables` lives in `/usr/sbin`, which isn't on your `PATH`, hence `sudo`:

```bash
# on hl-node1
sudo iptables --version
sudo /var/lib/rancher/k3s/data/current/bin/aux/iptables --version
update-alternatives --query iptables | grep '^Value'
sudo iptables -t nat -S | grep -c KUBE
```

**Verify:** `iptables v1.8.11 (nf_tables)` twice, `Value: /usr/sbin/iptables-nft`, and a count well above `0` (about 150): the host's `iptables` sees the rules k3s already wrote.

## 5. The account

```bash
# on hl-node1
sudo adduser --disabled-password --comment "" "${DESKTOP_USER:?paste the definitions at the top first}"
grep "^$DESKTOP_USER:" /etc/subuid /etc/subgid
sudo install -d -m 700 -o "$DESKTOP_USER" -g "$DESKTOP_USER" "/home/$DESKTOP_USER/.ssh"
sudo install -m 600 -o "$DESKTOP_USER" -g "$DESKTOP_USER" ~/.ssh/authorized_keys "/home/$DESKTOP_USER/.ssh/authorized_keys"
```

Your own key goes into the account, and stays there. Rootless podman needs a real login as the account: `sudo -iu` doesn't start the account's own systemd and runtime folder, and `distrobox` fails without them. An SSH login as the account does, so that's how you set up and fix the container. Their own key comes later, only if they want remote access (step 13).

The second user types a password, for the laptop's text console:

```bash
# on hl-node1
sudo passwd "$DESKTOP_USER"
sudo sshd -T | grep -E '^(passwordauthentication|kbdinteractiveauthentication) '
```

**Verify:**

- The `grep` on `subuid`/`subgid` prints one line from each file (`/etc/subuid:NAME:165536:65536` or similar): rootless podman needs these ID ranges.
- `passwordauthentication no` and `kbdinteractiveauthentication no`: over the network, sshd still accepts keys only, so the password works only at the laptop's own keyboard.

From your workstation (replace `DESKTOP_USER`):

```bash
# on workstation
ssh DESKTOP_USER@hl-node1 'id'
```

It prints the account and its groups, and the groups don't include `sudo`.

## 6. Limits for user sessions

```bash
# on hl-node1
sudo install -D -m 644 ~/homelab-bootstrap/host/user-slice-limits.conf /etc/systemd/system/user.slice.d/90-homelab-desktop.conf
sudo systemctl daemon-reload
sudo systemctl set-property --runtime user.slice $(grep -E '^(MemoryMax|CPUWeight)=' ~/homelab-bootstrap/host/user-slice-limits.conf)
systemctl show user.slice -p MemoryMax -p CPUWeight
cat /sys/fs/cgroup/user.slice/memory.max /sys/fs/cgroup/user.slice/cpu.weight
```

`daemon-reload` makes the file count from the next boot, but doesn't change the slice that's already running (your SSH session is in it). `set-property --runtime` applies the same values, read from the file, now, without restarting anything, and only until the next boot, when the file takes over. Never restart `user.slice`: that ends every session, yours included.

**Verify:** the values from the file, in bytes for memory: with 16G, `MemoryMax=17179869184` and `CPUWeight=50`, and the kernel's own values, `17179869184` and `50`.

Why `user.slice` and not just the second user: CPU weight only divides the CPU between siblings, and k3s runs in `system.slice` and its pods in `kubepods`, next to `user.slice`. Your own SSH sessions fall under the same cap. When a build reaches it, your session can feel slow too, though the kernel will most likely kill the build, the biggest process, rather than your shell.

## 7. Keep the power buttons away from the cluster

At the laptop's own keyboard, the account has an "active local" session, and polkit's default lets such a user power off, reboot or suspend without a password. One click on **Shut Down** would stop the cluster's only control plane. The rule says no to anyone outside the `sudo` group; you keep the default behaviour.

```bash
# on hl-node1
dpkg-query -W -f='${Status}\n' polkitd
id -nG | grep -qw sudo && echo "you are in the sudo group"
sudo install -D -m 644 ~/homelab-bootstrap/host/polkit-desktop-no-power.rules /etc/polkit-1/rules.d/50-homelab-desktop-no-power.rules
sudo journalctl -u polkit --since -2min --no-pager | tail -5
```

At the text login screen, Ctrl+Alt+Del reboots the node, a reflex for many people when a screen looks stuck. Turn it off:

```bash
# on hl-node1
sudo systemctl mask ctrl-alt-del.target
systemctl is-enabled ctrl-alt-del.target
```

**Verify:**

- `install ok installed`, and `you are in the sudo group`.
- polkit reloads its rules by itself: the log shows `Finished loading, compiling and executing … rules` and no error.
- `masked`.
- Step 12 checks the rule from the account's own desktop.

The laptop's physical power button isn't covered: logind handles it directly, without asking polkit, and it shuts the node down cleanly. Tell the second user not to press it.

## 8. The Vivado container

Log in as the account from your workstation (replace `DESKTOP_USER`), and run this step and the next from there:

```bash
# on workstation
ssh DESKTOP_USER@hl-node1
```

If commands print Perl warnings about the locale (`LC_CTYPE=UTF-8`), the Mac's SSH passed a locale name Linux doesn't know: run `export LC_ALL=C.UTF-8` in that session.

```bash
# on hl-node1, as DESKTOP_USER (SSH from the workstation)
podman info --format '{{.Host.Security.Rootless}} {{.Host.CgroupsVersion}}'
distrobox create --name vivado --image docker.io/library/ubuntu:18.04 --yes
distrobox enter vivado -- grep VERSION= /etc/os-release
```

**Verify:** `true v2`, then (after the image download and the first start) `VERSION="18.04.6 LTS (Bionic Beaver)"`.

Install the libraries Vivado 2020.1 expects, and the locale it wants. `sudo` here works without a password, and only inside the container: root in a rootless container is the account itself on the host, so it still has no sudo on `hl-node1`.

```bash
# on hl-node1, as DESKTOP_USER (SSH from the workstation)
distrobox enter vivado -- sudo apt-get update
distrobox enter vivado -- sudo apt-get install -y libtinfo5 libncurses5 libx11-6 libxrender1 libxtst6 libxi6 libfreetype6 fontconfig locales
distrobox enter vivado -- sudo locale-gen en_US.UTF-8
```

**Verify:** the last command prints `en_US.UTF-8... done`.

## 9. Install Vivado 2020.1

Once step 2's download is checked, move it into the account's home (the same disk, so it's instant):

```bash
# on hl-node1 (your own user)
sudo mv ~/Xilinx_Unified_2020.1_0602_1208.tar.gz "/home/${DESKTOP_USER:?paste the definitions at the top first}/"
sudo chown "$DESKTOP_USER:$DESKTOP_USER" "/home/$DESKTOP_USER/Xilinx_Unified_2020.1_0602_1208.tar.gz"
rm -f ~/vivado-download.log
```

Unpack it and generate an install configuration. `tar` prints nothing for several minutes while it unpacks 36 GB; that's normal:

```bash
# on hl-node1, as DESKTOP_USER (SSH from the workstation)
cd ~ && tar -xzf Xilinx_Unified_2020.1_0602_1208.tar.gz
cd ~/Xilinx_Unified_2020.1_0602_1208
distrobox enter vivado -- ./xsetup -b ConfigGen
```

**Verify:** `ConfigGen` asks for a product: type the number for **Vivado**, then the one for **Vivado HL WebPACK**. It ends with `Config file available at /home/<the account>/.Xilinx/install_config.txt`.

Install into the home folder, with only the Artix-7 device family, and without menu, desktop or file shortcuts. Those would start Vivado directly on Debian 13, outside the container, where it lacks its libraries (step 10 adds shortcuts that use the container):

```bash
# on hl-node1, as DESKTOP_USER (SSH from the workstation)
sed -i "s|^Destination=.*|Destination=$HOME/Xilinx|" ~/.Xilinx/install_config.txt
sed -i -E '/^Modules=/ { s/:1/:0/g; s/Artix-7:0/Artix-7:1/ }' ~/.Xilinx/install_config.txt
sed -i -E 's/^(CreateProgramGroupShortcuts|CreateDesktopShortcuts|CreateFileAssociation)=1/\1=0/' ~/.Xilinx/install_config.txt
grep -E '^(Edition|Destination|Modules|CreateProgramGroupShortcuts|CreateDesktopShortcuts|CreateFileAssociation)=' ~/.Xilinx/install_config.txt
```

**Verify:** `Edition=Vivado HL WebPACK`, `Destination=/home/<the account>/Xilinx`, `Artix-7:1` with every other `Modules` entry `:0`, and the three shortcut settings `=0`.

```bash
# on hl-node1, as DESKTOP_USER (SSH from the workstation), from ~/Xilinx_Unified_2020.1_0602_1208
distrobox enter vivado -- ./xsetup --agree XilinxEULA,3rdPartyEULA,WebTalkTerms --batch Install --config ~/.Xilinx/install_config.txt
distrobox enter vivado -- env LC_ALL=en_US.UTF-8 ~/Xilinx/Vivado/2020.1/bin/vivado -version
```

The install takes a while (tens of minutes). A warning that cable drivers need root is expected: step 11 installs them. If `xsetup` rejects a term name after `--agree`, it lists the right ones. Vivado needs a locale the container knows, hence `LC_ALL`: without it, it aborts with `locale::facet::_S_create_c_locale name not valid`.

**Verify:** the last command prints `Vivado v2020.1 (64-bit)`. Then free the space:

```bash
# on hl-node1, as DESKTOP_USER (SSH from the workstation)
rm -rf ~/Xilinx_Unified_2020.1_0602_1208 ~/Xilinx_Unified_2020.1_0602_1208.tar.gz
df -h /
```

## 10. The `vivado` command, icons and auto-start

From [`bootstrap/desktop/`](../../bootstrap/desktop/), into the account's home:

- `vivado-wrapper.sh` becomes `~/.local/bin/vivado`: a normal command on the host that runs Vivado in the container, with a valid locale.
- `vivado.desktop` is a menu entry and a desktop icon for it, starting in `~/projects`, where Vivado writes its log and journal files. Firefox gets an icon too.
- `profile-start-desktop.sh` goes at the end of `~/.profile`: after a password login at the laptop's first console, the desktop starts by itself. SSH and X2Go logins stay text-only. It goes in `~/.profile`, not a new `~/.bash_profile`: bash would then skip `~/.profile`, which is where Debian puts `~/.local/bin` on the `PATH`.
- X2Go sessions start through Debian's `Xsession`, which reads `~/.xsessionrc` instead, so the `PATH` line goes there too.

The folders are created as the account (`sudo -u`), so it owns them; `install -D` would make them root's.

```bash
# on hl-node1 (your own user)
U="${DESKTOP_USER:?paste the definitions at the top first}"
sudo -u "$U" mkdir -p "/home/$U/.local/bin" "/home/$U/.local/share/applications" "/home/$U/Desktop" "/home/$U/projects"
sudo install -m 755 -o "$U" -g "$U" ~/homelab-bootstrap/desktop/vivado-wrapper.sh "/home/$U/.local/bin/vivado"
sudo install -m 644 -o "$U" -g "$U" ~/homelab-bootstrap/desktop/vivado.desktop "/home/$U/.local/share/applications/vivado.desktop"
sudo install -m 755 -o "$U" -g "$U" ~/homelab-bootstrap/desktop/vivado.desktop "/home/$U/Desktop/vivado.desktop"
sudo install -m 755 -o "$U" -g "$U" /usr/share/applications/firefox-esr.desktop "/home/$U/Desktop/firefox-esr.desktop"
sudo grep -q 'Runbook 08' "/home/$U/.profile" || sudo tee -a "/home/$U/.profile" < ~/homelab-bootstrap/desktop/profile-start-desktop.sh > /dev/null
sudo grep -qs 'local/bin' "/home/$U/.xsessionrc" || echo 'export PATH="$HOME/.local/bin:$PATH"' | sudo -u "$U" tee -a "/home/$U/.xsessionrc" > /dev/null
sudo ls -l "/home/$U/.local/bin/vivado" "/home/$U/Desktop"
sudo tail -8 "/home/$U/.profile"
```

**Verify:** the three files are owned by the account and executable (`-rwxr-xr-x`), and `tail` ends with the snippet, starting with `# Runbook 08`. Then, from your workstation (replace `DESKTOP_USER`):

```bash
# on workstation
ssh DESKTOP_USER@hl-node1 '~/.local/bin/vivado -version'
```

It prints `Vivado v2020.1 (64-bit)`.

## 11. USB cable rules and the board

Vivado ships udev rules that let a normal user reach the board's programming cable. They go on the host, because the host's udev sets up the device files the container sees. The home folder is private (mode 700), so a root shell expands the file names:

```bash
# on hl-node1 (your own user)
sudo sh -c "install -m 644 /home/${DESKTOP_USER:?paste the definitions at the top first}/Xilinx/Vivado/2020.1/data/xicom/cable_drivers/lin64/install_script/install_drivers/52-xilinx-*.rules /etc/udev/rules.d/"
ls /etc/udev/rules.d/52-xilinx-*.rules
sudo udevadm control --reload-rules
```

**Verify:** `ls` lists the `52-xilinx-...` rules (digilent, ftdi, pcusb). The rules apply to devices plugged in from now on, so no `udevadm trigger` is needed: replaying events for every device on the control-plane node would be pointless here.

Plug the Nexys A7 into a USB port on `hl-node1` (its `PROG UART` micro-USB port) and switch it on:

```bash
# on hl-node1
grep -il -e digilent -e 'future technology' /sys/bus/usb/devices/*/manufacturer
```

**Verify:** one path at least: the board's USB chip announces itself as Digilent or as FTDI (`Future Technology Devices International`).

Then ask Vivado itself, without a desktop, through a short Tcl script in batch mode:

```bash
# on hl-node1, as DESKTOP_USER (SSH from the workstation)
printf 'open_hw_manager\nconnect_hw_server\nopen_hw_target\nputs "DEVICES: [get_hw_devices]"\n' > ~/hwcheck.tcl
cd ~/projects && ~/.local/bin/vivado -mode batch -nojournal -nolog -source ~/hwcheck.tcl
pkill -u "$USER" hw_server; pkill -u "$USER" cs_server; rm ~/hwcheck.tcl
pgrep -u "$USER" -l 'hw_server|cs_server' || echo "no hardware servers left"
```

**Verify:** a line `DEVICES: xc7a100t_0`, then `no hardware servers left`. Batch mode leaves Vivado's hardware servers running (`hw_server` on port 3121, `cs_server` on 3042), and they listen on the network, hence the `pkill`.

## 12. First login at the laptop

The second user, at `hl-node1`:

1. Open the lid and press a key. The text console blanks after 60 seconds (`consoleblank=60`, runbook 02).
2. Log in with the account name and its password. The desktop starts by itself.
3. Open a terminal (Applications, then Terminal Emulator) and check the power rule from step 7:

```bash
# on hl-node1, as DESKTOP_USER (terminal in the local desktop)
for m in CanPowerOff CanReboot CanSuspend CanHibernate CanHybridSleep; do busctl call org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager $m; done
```

**Verify:**

- `s "no"` five times. If any says `yes`, log out and tell Claude before the desktop is used.
- The desktop shows **Vivado 2020.1** and **Firefox ESR** icons. The first double-click on each may ask about an "untrusted application launcher": **Mark Executable** answers it once.
- Vivado opens. **Open Hardware Manager**, **Open Target**, **Auto Connect** shows `xc7a100t_0`.

What to tell the second user:

- **To finish, use Log Out** in the XFCE menu. It also ends the console login. Shut Down and Restart are refused.
- **Never press the laptop's power button.** It shuts down the cluster's server.
- **No screen lock is installed.** Log out when walking away.
- **The board stays plugged into `hl-node1`.** Projects go in `~/projects`.
- **Firefox** is for webmail, uploads and documentation. Log out of mail and other accounts when done: you, as the node's admin, can technically reach anything left in their home folder.

## 13. Optional: remote access with X2Go

Tried on 2026-12-24 from a Windows VM over Wi-Fi: it connected, but typing a short command took minutes, and `distrobox enter` failed inside the X2Go session (`OCI permission denied`, see step 16). Use the laptop itself; this step stays for a better-connected computer, and for copying files over SSH.

On the second user's computer (Windows 10 or 11, which include OpenSSH), in PowerShell, create a key just for this (set a passphrase when asked) and print the public half:

```powershell
# on the second user's computer (PowerShell)
mkdir "$HOME\.ssh" -Force
ssh-keygen -t ed25519 -f "$HOME\.ssh\id_ed25519_hlnode1" -C "hl-node1 desktop"
Get-Content "$HOME\.ssh\id_ed25519_hlnode1.pub"
```

They send you that one line, starting with `ssh-ed25519`. It goes onto the node only, never into Git. Add it **below** your own key. `SUDO_EDITOR=vim` makes `sudoedit` open `vim` (Debian's default editor is `nano`); in it, type `:set paste`, then `G` (last line), `o` (new line below), paste, `Esc`, `:wq`.

```bash
# on hl-node1 (your own user)
SUDO_EDITOR=vim sudoedit "/home/${DESKTOP_USER:?paste the definitions at the top first}/.ssh/authorized_keys"
sudo chmod 600 "/home/$DESKTOP_USER/.ssh/authorized_keys"
sudo awk '{print NR": "$1, $NF}' "/home/$DESKTOP_USER/.ssh/authorized_keys"
```

**Verify:** two numbered lines, each a key type and comment, the second ending in `desktop`. One line only means the new key got stuck onto the end of yours: split them in `sudoedit`. Then, on their computer (replace `DESKTOP_USER`):

```powershell
# on the second user's computer (PowerShell)
ssh -i "$HOME\.ssh\id_ed25519_hlnode1" DESKTOP_USER@192.168.1.11 id
```

It asks to trust the host the first time (`yes`), then the passphrase, and prints the account. If it refuses the key with `UNPROTECTED PRIVATE KEY FILE` or "permissions are too open", check `-i` names the file without `.pub`, then let only their own account read the key:

```powershell
# on the second user's computer (PowerShell)
$key = "$HOME\.ssh\id_ed25519_hlnode1"
icacls $key /inheritance:r
icacls $key /remove "Everyone" "BUILTIN\Users" "NT AUTHORITY\Authenticated Users"
icacls $key /grant:r "${env:USERDOMAIN}\${env:USERNAME}:F"
icacls $key
```

`icacls` should list only their account (`SYSTEM` and `Administrators` are fine). Keep the key on the computer's own disk, not in a folder shared from a VM's host, where Windows can't set these permissions.

Copying files off the node works with the same key: `scp -i "$HOME\.ssh\id_ed25519_hlnode1" DESKTOP_USER@192.168.1.11:projects/FILE .`, or WinSCP, which offers to convert the key to its own format.

For the desktop, install the [X2Go client](https://wiki.x2go.org/doku.php/download:start) (on macOS it also needs [XQuartz](https://www.xquartz.org/)). PuTTY's key tools aren't needed: X2Go reads the OpenSSH key directly, and can't use PuTTY's `.ppk` format. Create a session:

- **Host:** `192.168.1.11`, **Login:** the account name, **SSH port:** `22`.
- **Use RSA/DSA key for ssh connection:** the private key, `id_ed25519_hlnode1` (not the `.pub`).
- **Session type:** `XFCE`. **Connection:** `ADSL` (compression helps over Wi-Fi). **Input/Output:** a fixed size such as 1280×800. **Media:** sound off.

On first connect, Windows asks whether X2Go's `sshd.exe` and VcXsrv may use the network: allow **private networks** only. X2Go runs its own `sshd.exe` so the node can reach shared folders back through the SSH connection; nothing on a public network needs it. A message about the deprecated option `UsePrivilegeSeparation` comes from that bundled `sshd.exe`, and is harmless.

**Verify:** an XFCE desktop opens in a window, and on the node:

```bash
# on hl-node1
sudo x2golistsessions_root
```

It lists one session for the account. In the X2Go desktop, step 12's `busctl` check prints `s "challenge"` or `s "no"`: a remote session isn't "local", so polkit asks for an admin password, which the account doesn't have. Closing the X2Go window only suspends the session; Log Out ends it. Use the laptop and X2Go one at a time: end the X2Go session before logging in at the laptop.

## 14. Check the lab during a build

Start a synthesis or implementation run in Vivado, and meanwhile:

```bash
# on workstation (Claude runs the same checks with plain kubectl and its read-only identity)
klab get nodes
klab -n argocd get applications
curl -s --resolve hello.lab.home.arpa:80:192.168.1.30 http://hello.lab.home.arpa/ | grep '<title>'
```

```bash
# on hl-node1
systemd-cgtop -b -m -n 1 --depth=1 | head -8
sudo journalctl -u k3s --since -15min | grep -icE 'took too long|slow fdatasync'
sudo ss -tlnp | grep -v -E '127\.0\.0\.|\[::1\]'
```

**Verify:**

- Both nodes `Ready`, every application `Synced` and `Healthy`, and hello's title prints.
- `systemd-cgtop` shows the build's memory under `user.slice`, below 16G.
- The `journalctl` count is `0`, or a handful during the heaviest phase. These are etcd's own warnings about slow disk writes. Many of them: tell Claude. The first fix is fewer build threads, with `set_param general.maxThreads 4` in Vivado's Tcl console.
- `ss` lists what listens on the network, as before the desktop: `sshd` (22), `rpcbind` (111, from runbook 02's `nfs-common`), k3s (6443, 10250, and etcd's 2379 and 2380), MetalLB's speaker (7946, 9120) and Traefik's health check port (32121). With Vivado's Hardware Manager open, `hw_server` (3121) and `cs_server` (3042) appear too. They're meant for programming boards over the network, so they're reachable from the home network while they run. That's acceptable at home, and they stop when Vivado closes. Anything else new: tell Claude.

## 15. While it's installed

Before running `node-prep.sh` or a full upgrade on `hl-node1`, simulate it and run it through the same filter as step 1. A full upgrade can pull in newly recommended packages:

```bash
# on hl-node1
apt-get full-upgrade -s | grep -E '^(Inst|Remv)' | grep -E "${UNWANTED:?paste the definitions at the top first}" || echo "nothing unwanted"
```

**Verify:** `nothing unwanted`, or only an `iptables` upgrade (check step 4 again afterwards); otherwise, don't upgrade yet and tell Claude.

Nothing graphical runs while the second user is logged out. A reboot of `hl-node1` ends their session; the files stay. Firefox gets its security updates with the node's unattended upgrades.

## 16. If something is stuck

- **The desktop doesn't start after the console login:** press Ctrl+Alt+F2 for a second console, log in there, and read `~/.local/share/xorg/Xorg.0.log` for `(EE)` lines. Or log in over SSH as the account. Check step 10's `tail` shows the snippet.
- **`ConfigGen` seems to hang:** it's usually still `tar` unpacking, which prints nothing for minutes. `ls ~/Xilinx_Unified_2020.1_0602_1208` from a second session shows it growing.
- **Perl warnings about the locale over SSH:** `export LC_ALL=C.UTF-8` in that session (step 8).
- **Vivado aborts with `_S_create_c_locale name not valid`:** start it through `~/.local/bin/vivado`, which sets the locale, or check step 8's `locale-gen` ran.
- **The installer stops or hangs at "Generating installed device list":** `libtinfo5` or the locale is missing in the container (step 8).
- **The Vivado icon does nothing:** run `vivado` in a terminal in the desktop, which shows the error the icon can't.
- **`distrobox enter` fails with `OCI permission denied` in an X2Go session:** seen on 2026-12-24, not in a console or SSH session. Likely cause: the X2Go session starts its own D-Bus, so podman can't reach the account's systemd to place the container, and falls back to managing cgroups itself, which a normal user may not. Test in the X2Go terminal with `DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$(id -u)/bus" distrobox enter vivado -- true`. If that works, set the same variable in `vivado-wrapper.sh`.
- **X2Go connects, then shows a black screen or closes:** check the session type is `XFCE`, and look at `~/.xsession-x2go-*-errors`. XFCE's window compositing is the usual cause. Turn it off from an SSH login as the account, with `xfconf-query -c xfwm4 -p /general/use_compositing -n -t bool -s false`, or in Settings, Window Manager Tweaks, Compositor.
- **`distrobox create` fails with `newuidmap` or `subuid` errors:** step 5's `grep` found no line. Add ranges that don't overlap the existing lines in `/etc/subuid` and `/etc/subgid`, with `sudo usermod --add-subuids START-END --add-subgids START-END "$DESKTOP_USER"`, then log in again.
- **Hardware Manager finds no target:** the board is off or on the wrong port, or it was plugged in before step 11's rules. Unplug it, plug it in again, and repeat step 11's `grep`.
- **A build is killed:** `sudo journalctl -k | grep -i oom` shows whether it hit the 16 GB cap. The cap worked as intended. Raise `MemoryMax` in the bootstrap file (commit, then repeat step 6), or use fewer threads.

## 17. Remove it all

First, the second user copies anything worth keeping (`~/projects`) to their own computer (step 13's `scp`, or a USB stick). Then, with the definitions from the top of this runbook:

```bash
# on hl-node1 (your own user)
uid=$(id -u "${DESKTOP_USER:?paste the definitions at the top first}") && echo "uid $uid"
sudo loginctl terminate-user "$DESKTOP_USER" || true
sudo deluser --remove-home "$DESKTOP_USER"
sudo rm -f /etc/udev/rules.d/52-xilinx-*.rules && sudo udevadm control --reload-rules
sudo rm -f /etc/polkit-1/rules.d/50-homelab-desktop-no-power.rules
sudo systemctl unmask ctrl-alt-del.target
sudo rm -f /etc/systemd/system/user.slice.d/90-homelab-desktop.conf
sudo rmdir /etc/systemd/system/user.slice.d 2>/dev/null; sudo systemctl daemon-reload
# back to systemd's defaults now, as step 6 did the other way (until the next boot, which has no limit at all)
sudo systemctl set-property --runtime user.slice MemoryMax=infinity CPUWeight=100
# purge only what step 4 added, not what was there before
sudo apt-get purge -y $(for p in ${DESKTOP_PKGS:?}; do grep -qx "$p" ~/packages-before.txt || echo "$p"; done)
apt-get autoremove -s --purge | grep -E '^(Remv|Purg)'
```

Deleting the home folder also deletes the container, its image, Vivado, the icons and the second user's key, which all live there.

Read the `autoremove` preview: it should list only desktop, X server, X2Go, Firefox and podman leftovers (xfce, gtk, xorg, mesa, x2go, nx, perl, podman, containers libraries), and `iptables`: step 4 added it, and k3s falls back to its own bundled copy, the same version. If anything looks like a lab package (`tlp`, `openssh`, `curl`, `lm-sensors`), don't run the next block; tell Claude.

```bash
# on hl-node1
sudo apt-get autoremove -y --purge
LC_ALL=C comm -13 ~/packages-before.txt <(installed_pkgs)
getent passwd x2gouser && sudo deluser --system x2gouser
getent group x2gouser && sudo delgroup --system x2gouser
grep "^$DESKTOP_USER:" /etc/subuid /etc/subgid || echo "no ID ranges left"
sudo find / -xdev \( -uid "$uid" -o -nouser -o -nogroup \) -print 2>/dev/null | head
```

**Verify:**

- `comm` prints packages installed since step 1 that are still there: none, apart from kernel or security updates installed in the meantime. apt keeps leftovers that another package merely recommends. Purge any desktop leftover by name with `sudo apt-get purge -y NAME`.
- `getent` prints nothing (or the `deluser`/`delgroup` lines ran): X2Go's own system account is gone.
- `no ID ranges left`.
- `find` prints nothing: no files owned by the deleted account, or by nobody, are left behind. Anything it lists can be deleted.

```bash
# on hl-node1
host_state | diff ~/host-state-before.txt - && echo "host unchanged"
systemctl cat user.slice | grep 90-homelab || echo "no drop-in"
cat /sys/fs/cgroup/user.slice/memory.max /sys/fs/cgroup/user.slice/cpu.weight
ls /etc/polkit-1/rules.d/ | grep homelab || echo "no polkit rule"
systemctl is-enabled ctrl-alt-del.target
id "$DESKTOP_USER" 2>&1 | grep -q 'no such user' && echo "account gone"
```

**Verify:** `host unchanged`, `no drop-in`, `max` and `100` (no cap, default weight), `no polkit rule`, anything but `masked` (`alias` or `static`), and `account gone`. Then check the lab with step 14's workstation commands. Only then delete the records from step 1:

```bash
# on hl-node1
rm ~/host-state-before.txt ~/packages-before.txt
```

## 18. Record it

After step 12:

- Tick **set up** under "Side quests" in the [plan](../plan.md).
- Write a journal entry for the day: what worked, what didn't, how long a build took and what step 14 showed.

After step 17:

- Tick **removed** in the plan.
- Take the "temporarily" notes out of hl-node1's role in the [inventory](../hardware-inventory.md), and out of [`docs/architecture.md`](../architecture.md) (the nodes section, the SSH key row and the weak spot).
- In [`bootstrap/README.md`](../../bootstrap/README.md), mark the rows for `user-slice-limits.conf`, `polkit-desktop-no-power.rules` and the `desktop/` files as removed, with the date. Keep the files: [ADR-0014](../decisions/0014-temporary-desktop-on-hl-node1.md) points at them, and they're ready if the desktop comes back.
- Write a journal entry for the removal.
- Commit, and push.
