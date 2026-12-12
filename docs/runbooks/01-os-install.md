# 01: Install Debian on a node

Do this once per laptop: `hl-node1` (32 GB) first, then `hl-node2` (16 GB). Takes about 20-30 minutes per machine.

**You need:** the USB stick, the laptop on AC power, its Ethernet adapter plugged into the switch, and the switch connected to your router.

## Before you start: while Windows is still installed

The installer erases the whole disk, Windows included; there is no separate formatting step. On **each** laptop, before installing:

1. Copy off anything you want to keep. The wipe is final.
2. Optional: update the BIOS with Lenovo Vantage. It takes a few clicks in Windows and more work once Debian is installed.
3. Note the CPU, RAM and SSD size for the [inventory](../hardware-inventory.md) (Windows: Settings > System > About), and the serial number for the local inventory file (on the sticker underneath).

The Windows licence is stored in the firmware, so Windows can be reinstalled later if ever needed.

Make the USB stick (step 2) on `hl-node2` while it still runs Windows, then install `hl-node1` first.

## 1. BIOS settings

1. Power on and press **F1** repeatedly to enter BIOS setup (Enter, then F1, also works).
2. Set:
   - **Config > Power > Power On with AC Attach:** Enabled
   - **Config > Network > Wake On LAN:** AC Only
   - **Security > Virtualization:** Intel VT-x / AMD-V enabled
   - **Security > Secure Boot:** leave Enabled (Debian boots fine with it)
3. Write the **BIOS version** into the [inventory](../hardware-inventory.md) and the **serial number** into the local inventory file (it stays out of the public repo).
4. **F10** to save and exit.

## 2. Make the USB stick (on a laptop still running Windows)

The Mac has no USB-A port, so the stick is written from `hl-node2` before it gets wiped.

1. Download two files from the official folder <https://cdimage.debian.org/debian-cd/current/amd64/iso-cd/> into `Downloads`:
   - **`debian-13.X.Y-amd64-netinst.iso`** (about 700 MB; X.Y is the current point release, 13.8.0 on 2026-12-09). **Not** `debian-mac-...`: that variant is only for old Intel Macs, as the folder's README explains.
   - **`SHA256SUMS`**. Right-click it and choose **Save link as**; a plain click may only open it in the browser. If Windows saves it as `SHA256SUMS.txt`, use that name below.

   Architecture check: Windows Settings > System > About shows "x64-based processor", which is what Debian calls **amd64**.
2. Verify it in PowerShell:
   ```powershell
   # on the Windows laptop, in PowerShell
   cd $HOME\Downloads
   $iso = Get-ChildItem debian-13.*-amd64-netinst.iso
   $expected = ((Select-String -Path SHA256SUMS -Pattern $iso.Name -SimpleMatch).Line -split '\s+')[0]
   (Get-FileHash $iso.FullName -Algorithm SHA256).Hash -eq $expected
   ```
   **Verify:** the last line prints `True`. `False` means a broken or tampered download: delete it and download again. An ISO from any other site is fine only if its hash matches Debian's `SHA256SUMS`.

   No `SHA256SUMS` file? Compare by eye instead: run `(Get-FileHash .\debian-13.X.Y-amd64-netinst.iso -Algorithm SHA256).Hash` and compare with the line for that file name on the `SHA256SUMS` page (case doesn't matter).
3. Write it with **Rufus** (portable version from <https://rufus.ie>, no install needed):
   1. Plug in the stick. Under **Device**, pick it, and check the size: everything on it gets erased.
   2. **SELECT** the Debian ISO.
   3. Leave **everything else at its defaults**: Rufus shows partition scheme **MBR** and target system **BIOS or UEFI** for this image, which is correct. The "Format Options" (file system, cluster size, volume label, quick format) don't matter: in DD mode Rufus copies Debian's image byte for byte and the image brings its own layout. You never format the stick yourself.
   4. **START**. When Rufus asks how to write the "ISOHybrid" image, choose **DD Image mode**, which Debian recommends. Confirm that the stick's data will be destroyed.
   5. When it says **READY**, close Rufus and eject the stick.

   Afterwards Windows may say the stick "needs to be formatted". **Click Cancel.** Windows can't read the Linux layout, and formatting would erase the installer.

The laptop boots the stick in UEFI mode with Secure Boot on, and the installer then creates a GPT layout on the laptop's SSD by itself. You don't choose either anywhere.

On a Mac with a USB-A adapter, the same steps are `shasum -a 256 -c SHA256SUMS --ignore-missing` to verify, then balenaEtcher to write.

## 3. Boot the installer

1. Plug in the USB stick and power on, pressing **F12** for the boot menu. Pick the USB stick.
2. Choose **Install** (the text installer is faster than Graphical install; either works).

## 4. Installer answers

| Screen | Answer |
| --- | --- |
| Language / location / keyboard | Your choice |
| Network interface | Pick the **Ethernet** one (`enx...` or `enp...`), **not** `wlp...`. Write its name and MAC into the local inventory file. |
| Hostname | `hl-node1` (or `hl-node2`) |
| Domain name | `home.arpa` |
| Root password | **Leave empty.** This disables root login and gives your user `sudo`. |
| Full name / username / password | Your user, the same name on every node. Use a strong password; SSH keys come next. |
| Partitioning | Guided - use entire disk > All files in one partition. Confirm and write changes. |
| Package mirror | Your country, `deb.debian.org` |
| Popularity contest | Your choice |
| Software selection | **Untick** "Debian desktop environment" and any desktop (GNOME etc.). **Tick only** "SSH server" and "standard system utilities". |
| GRUB | Install to the primary drive (`/dev/nvme0n1`) |

Remove the USB stick when it says installation complete, and let it reboot.

> Wiping the disk is permanent. Make sure nothing you need is on the laptop.

## 5. First login and find the IP

Log in on the laptop's console, then:

```bash
# on the node, at its console
ip -br addr      # note the Ethernet interface name and its IP
ip -br link      # note its MAC address
```

Write both into the local inventory file (they identify the hardware, so they stay out of the public repo).

## 6. The node's IP for now

The node has a DHCP address (`192.168.1.10x`) for now, and it can change after a reboot. Runbook 02 step 3 gives it a fixed address (`.11` or `.12`) on the node itself, because the provider's router is locked ([ADR-0009](../decisions/0009-static-node-ips.md)). Use the address from step 5 until then.

## 7. Verify from your workstation

```bash
# on workstation, in Terminal.app (replace DHCP_IP with the address from step 5)
ping -c 3 DHCP_IP
ssh YOUR_USER@DHCP_IP      # the user you created in the installer; password login is fine for now, keys come in runbook 02
```

`No route to host` while the router answers means macOS is blocking the app: see [runbook 00, step 5](00-workstation-setup.md#5-allow-local-network-access-macos-15).

Done. Repeat for `hl-node2` with hostname `hl-node2`, then go to [02-node-prep](02-node-prep.md).
