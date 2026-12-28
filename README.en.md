# BootFlow 🚀

A boot toolset to reinstall, rescue, or boot a cloud server from an ISO | "From BIOS to System, Simply Boot."

[中文说明](README.md) · [CNB](https://cnb.cool/Mintimate/tool-forge/bootflow) · [GitHub](https://github.com/Mintimate/bootflow)

## Which script do I need?

| Goal | Command | When to use |
| --- | --- | --- |
| Reinstall the system disk from an image URL in rescue mode | `bash boot2rescue.sh dd` | Your cloud provider offers a rescue mode (or Live Linux) |
| Add an Alpine rescue entry to GRUB | `bash boot2rescue.sh alpine` | Your provider has no rescue mode |
| Boot an ISO stored on an attached data disk | `bash boot2cbs.sh -i <ISO>` | You have an extra cloud disk attached to hold the ISO |

> If your provider already offers a rescue mode (e.g. Tencent Cloud), boot straight into rescue mode and run `bash boot2rescue.sh dd` — no Alpine entry needed.

---

## Reinstall from an image link (`boot2rescue.sh dd`)

### Direct DD vs. QEMU Installer — at a glance

`bash boot2rescue.sh dd` automatically picks one of two routes based on the image:

| Image type | Supported formats & examples | How it installs | Needs a 5G scratch partition or GUI? |
| --- | --- | --- | --- |
| **Whole-disk / Cloud image**<br/>(already has a partition table & bootloader) | `.raw`, `.img`, `.qcow2`, `.dd`<br/>Optional `.gz` / `.xz` / `.bz2` or single-disk `.tar.*`<br/>(including Ubuntu `.img` qcow2 cloud images & Kali/Debian `genericcloud.tar.xz`) | **Direct DD (no QEMU)**<br/>Streams/unpacks, verifies checksums & partition table, writes directly, reads back to verify | **No**<br/>Pure CLI, confirm `WRITE` once |
| **Installer ISO**<br/>(contains an OS installer) | `*.iso`<br/>(standard Linux installer ISOs, NAS ISOs such as FygoOS / fnOS) | **QEMU VM installer**<br/>Borrows `5G` at the end of the disk for the ISO & tools, runs the installer in QEMU, then reclaims the `5G` | **Yes**<br/>Complete the installer in VNC |

> **Recommendation**: For standard Linux distros on cloud servers (Debian, Ubuntu, Kali, Rocky, Fedora), **prefer official Cloud Images via Direct DD** — downloads are ~200–600 MiB and `cloud-init` configures networking and root expansion automatically on first boot. Use the ISO + QEMU route when the OS only ships an installer ISO.

```mermaid
flowchart TB
    A("Run in rescue VNC:<br/>bash boot2rescue.sh dd") --> B{"Auto-detect image"}
    B -->|".img / .raw / .qcow2 / .tar.xz"| C["Direct DD (no QEMU)<br/>Verify image → Write disk → Read back"]
    B -->|"*.iso installer"| D["QEMU Installer<br/>Borrow 5G tail → Run installer → Test boot → Reclaim 5G"]
    C --> E("Exit rescue mode and boot from disk")
    D --> E
```

### Before you start

1. **Back up first**: Target disk data will be overwritten. Create a snapshot or custom image and confirm it can be restored.
2. **Run from a separate rescue/live Linux via VNC**: Run as `root` on a local console or provider VNC (SSH sessions are refused).

### Quick start

Download and verify the script in the rescue terminal:

```bash
work=$(mktemp -d) && cd "$work" &&
curl -fL --proto '=https' --proto-redir '=https' -o bootflow.download \
  https://cnb.cool/Mintimate/tool-forge/bootflow/-/git/raw/main/boot2rescue.sh &&
grep -Fxq '# BootFlow-Image-API: 2' bootflow.download &&
mv bootflow.download boot2rescue.sh &&
sha256sum boot2rescue.sh
```

Launch (pass `--sha256 <HEX>` whenever you have an official checksum):

```bash
bash boot2rescue.sh dd
```

Paste a direct **HTTPS URL** (or absolute local path) and press Enter. Input is hidden to protect signed URLs; leading/trailing spaces on HTTPS URLs are trimmed automatically.

---

### Route 1: Direct DD (Cloud & Whole-disk Images)

When given `.img`, `.raw`, `.qcow2`, or single-disk `.tar.xz`, BootFlow skips the 5G prompt and QEMU altogether:

1. **Read-only preflight**: Unpacks and inspects the virtual disk (auto-detecting `qcow2` headers even under a `.img` filename), checking capacity, `0x55aa` boot signature, MBR/GPT layout, and SHA-256 before any disk write.
2. **Confirm**: Verify the printed target device and enter `WRITE <device> <maj:min>`.
3. **Write & readback**: Writes verified blocks, reads back the full written range to match SHA-256, and runs `sgdisk -e` if a smaller GPT image was written onto a larger disk. Exit rescue once `DONE` is printed.

> **Notes**:
> - Without `--workdir`, HTTPS links are streamed twice so the image never has to fit in RAM; pass `--workdir /mnt/data` on a separate volume to cache single-use links.
> - Official cloud images rely on `cloud-init` for initial SSH keys/passwords; if your host lacks `cloud-init` metadata, mount the root partition and configure credentials before leaving rescue.
> - `qcow2` support covers standalone, unencrypted v2/v3 images using standard `deflate/zlib` clusters (external `backing_file` and `data_file` chains are refused).

---

### Route 2: QEMU Installer (ISO Media)

On a **40G single disk**, BootFlow reserves the last `5G` for the ISO and tools by default, exposes the first **35G** to the QEMU installer, test-boots the result, and reclaims the `5G` afterward:

| Step | Prompt to type | What happens |
| --- | --- | --- |
| 1. Before disk changes | `BACKUP VERIFIED <device> <maj:min>` | Creates the temporary tail partition and launches the installer in QEMU |
| 2. After installer reboot | `INSPECT` (or `REPAIR N`) | Test-boots the installed OS without the ISO (writes go to a disposable snapshot); `REPAIR N` rebuilds `initrd` on ext4 partition `N` |
| 3. After test-boot shutdown | `BOOTED` | Confirms the OS booted standalone after shutting it down cleanly |
| 4. Reclaim space | `CLEAR STAGE <device> <maj:min>` | Wipes the 5G staging area and automatically grows an eligible trailing `ext4` root partition |

**Notes**:
- **Single-disk limits**: Tail staging requires **legacy BIOS + MBR guest layout + disk < 2 TiB**. For UEFI, ARM64, or GPT installers, attach a separate volume or tmpfs with `--workdir /mnt/data` so the installer gets the entire target disk.
- **Do not reboot from the cloud console** when the installer finishes — confirm reboot inside the installer so QEMU exits cleanly back to BootFlow.
- **Check NIC names on first boot**: Systems using `ifupdown` may bind DHCP to QEMU's virtual NIC (e.g. `ens3`); if offline after exiting rescue, check `ip -br link` in VNC and update `/etc/network/interfaces`.

---

### Options & Recovery

<details>
<summary>Common options</summary>

| Option | Route | Description |
| --- | --- | --- |
| `--target /dev/vda` | Both | Select target whole disk when multiple disks exist |
| `--sha256 <HEX>` | Both | Verify download SHA-256 (strongly recommended) |
| `--workdir <DIR>` | Both | Scratch directory on a separate volume (caches DD downloads once; enables full-disk UEFI/GPT ISO installs) |
| `--format raw\|qcow2\|iso` | Both | Specify image type when the URL has no standard suffix |
| `--dry-run` | Both | Inspect target and layout without writing |
| `--boot-size 6G` | ISO | Size of the temporary tail partition (default `5G`) |
| `--keep-free` | ISO | Leave reclaimed space unallocated instead of growing root |
| `--memory <MiB>` / `--cpus <N>` | ISO | Override auto-sized guest RAM (with optional `1G` zram) and vCPU count |
| `--display gtk\|curses` | ISO | `gtk` GUI via Xorg (default) or `curses` for VGA text mode |
| `--tools auto\|native\|apt` | ISO | Use host QEMU or install into an isolated OverlayFS workspace |
| `--md5 <HEX>` | ISO | Legacy transfer check when only MD5 is published |

</details>

<details>
<summary>Recovering an interrupted ISO session</summary>

Do not delete `/run/bootflow-install.lock` to force a rerun. Check the printed `Retained: work=...` path and its `log/` folder:

1. **Interrupted ISO download**: Retries up to twice automatically (resumes byte ranges when `--sha256` is supplied).
2. **Resume post-install inspection/repair in the same rescue boot** (after the previous process exits):
   ```bash
   bash boot2rescue.sh dd --resume /mnt/bootflow.XXXXXXXX --target /dev/vda --sha256 <ISO_SHA256>
   ```
   (Include matching `--boot-size` if non-default.) Type `RESUME` to return to `INSPECT` / `REPAIR N` without repartitioning.
3. **Rerun a failed installer**: Append `--retry-installer` (and optional `--memory`) to the `--resume` command above and confirm `RETRY INSTALLER`.
4. **When in doubt**: Wait for disk I/O to stop, exit rescue, and restore your snapshot or custom image.

</details>

<details>
<summary>Run offline tests</summary>

Offline tests only touch regular files in temporary directories:

```bash
bash -n boot2rescue.sh
shellcheck boot2rescue.sh
python3 -B -m unittest discover -s tests -v
```

</details>

---

## Add the Alpine rescue entry (`boot2rescue.sh alpine`)

For servers whose cloud provider has **no standalone rescue mode**: adds an **Alpine Linux Minimal** entry to GRUB so you can boot into RAM and free the system disk.

```bash
bash boot2rescue.sh alpine
```

![Installation Process](assets/img/installShell.webp)

> Systems like Debian 12 may need `reboot -f` so the VNC console catches the GRUB menu in time.

![Grub Selection Page](assets/img/grubUI.webp)

---

## Boot from an ISO on a data disk (`boot2cbs.sh`)

With an extra cloud disk attached, place an ISO on it and add a **Boot from ISO** GRUB menu entry:

```bash
wget https://cnb.cool/Mintimate/tool-forge/bootflow/-/git/raw/main/boot2cbs.sh
bash boot2cbs.sh -i <ISO path or URL>
```

![Mount ISO for Grub Boot](assets/img/mountISO.webp)

![Grub ISO Selection](assets/img/grubUI-ISO.webp)

---

## License

[![GPLv3](gplv3.png)](LICENSE)
