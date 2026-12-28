# BootFlow 🚀

A boot toolset to reinstall, rescue, or boot a cloud server from an ISO | "From BIOS to System, Simply Boot."

[中文说明](README.md) · [CNB](https://cnb.cool/Mintimate/tool-forge/bootflow) · [GitHub](https://github.com/Mintimate/bootflow)

## Which feature do I need?

BootFlow has three scripts. Pick the one that matches your goal:

| What you want to do | Script | In one line |
| --- | --- | --- |
| Reinstall a cloud disk from a system image link | `boot2rescue.sh dd` | Write an ISO or whole-disk image from a rescue environment |
| Add a rescue boot entry on a server without one | `boot2rescue.sh alpine` | Add an Alpine Linux rescue entry to GRUB |
| Boot the server from an ISO stored on a data disk | `boot2cbs.sh` | Put an ISO on a data disk and add it to the GRUB menu |

> If your provider already offers a rescue mode (e.g. Tencent Cloud), you usually do not need the Alpine entry — use the first option directly.

---

## Reinstall from an image link (`boot2rescue.sh dd`)

### What it does

Free up the cloud server's system disk, boot a separate Linux rescue environment, paste a **HTTPS direct link** to a system image (or a local file path), and BootFlow installs the OS onto the disk before exiting rescue and booting from it.

Two kinds of images are supported, handled differently:

- **Installation ISO** (e.g. `system.iso`): like installing from a USB stick. The script temporarily reserves space at the end of the disk for the installer and ISO, runs the installer in QEMU, then removes that temporary space and returns it to the OS once the install boots successfully.
- **Whole-disk image** (`.img`, `.raw`, `.dd`, or a TAR containing exactly one disk image): the partition table is already in the image, so it is streamed directly to disk with no QEMU and no temporary reservation.

### Before you start

- **This overwrites the target drive.** Verify a restorable backup of the entire disk.
- Boot a separate Linux live or rescue system and work as root on a **local console or VNC** (SSH is not supported).
- The image workflow is experimental.

### Quick start: 3 steps

<details>
<summary>First time? Get the image-aware version</summary>

```bash
work=$(mktemp -d) && cd "$work" &&
curl -fL --proto '=https' --proto-redir '=https' -o bootflow.download \
  https://cnb.cool/Mintimate/tool-forge/bootflow/-/git/raw/main/boot2rescue.sh &&
grep -Fxq '# BootFlow-Image-API: 2' bootflow.download &&
mv bootflow.download boot2rescue.sh &&
sha256sum boot2rescue.sh
```

Stop if you see no script checksum. The marker identifies features. Verify the source and the contents before running anything. Older versions can ignore arguments and edit GRUB, even when given a help flag. Skip the Alpine setup when a rescue environment is already available.

</details>

```bash
bash boot2rescue.sh dd
```

1. Paste a direct HTTPS URL from a trusted source or enter an absolute local file path. Input is hidden to protect signed links. If VNC drops the initial `h`, test the console with a public example URL after the command exits. The prompt ignores surrounding spaces on an HTTPS URL. Do not echo a signed link.
2. For an installation ISO, press Enter to use a temporary **5G** installer or specify a different size. A whole disk image skips this prompt.
3. Check the selected device, total capacity, allocation and device number before confirming. If multiple disks are possible, use `--target` to select one.

```mermaid
flowchart TB
    A("Paste the direct link") --> B["Disk image<br/>e.g. .img.gz"]
    A --> C["Installation ISO"]
    B --> D["Stream, unpack, DD<br/>Read back and compare"]
    C --> E["Reserve 5G temporarily<br/>Run the installer"]
    D --> F("Exit rescue and boot the disk")
    E --> F
```

### Confirmation prompts

As the install proceeds, BootFlow asks you to type a few keywords step by step. Read each prompt before replying:

| Keyword | Meaning |
| --- | --- |
| `BACKUP VERIFIED` / `WRITE` | Confirm the backup and allow overwriting the disk (ISO uses the former, whole-disk image the latter) |
| `INSPECT` | Installation finished; test-boot the new OS without the virtual ISO. Test changes are discarded with the temporary snapshot |
| `BOOTED` | Confirm the OS booted on its own; only then is the temporary area removed |
| `CLEAR STAGE …` | Remove the temporary installer and return space on eligible layouts. Type the full line shown, including the device name and number |
| `GROWN` / `DONE` | Size returned to the OS / everything finished; safe to exit rescue |

**The boot test passed but I cannot connect.** Check the provider console first. You may need to start the server manually. If Linux boots without an IP address, use VNC to run `ip -br addr` and `ip -br link`. The name and address inside the temporary VM may differ from the real interface. On systems using [ifupdown](https://manpages.debian.org/trixie/ifupdown/interfaces.5.en.html), check the activation and DHCP entries in `/etc/network/interfaces` against the actual interface name. Other network managers use different settings. BootFlow leaves the guest network configuration unchanged.

### Example with a 40G drive

By default the last 5G holds the installation ISO and temporary tools. All of the first **35G** is available to the OS. Choosing `8G` instead leaves 32G for the OS. Capacity comes from the actual disk. G denotes GiB.

```mermaid
flowchart TB
    D("40G disk") --- H["35G OS"]
    D --- T["5G installer"]
    H --> R["Verify boot and remove installer"]
    T --> R
    R -->|"Eligible ext4 root"| O["Grow partition<br/>Grow filesystem"]
    R -->|"Other layouts"| F["Leave space free"]
```

The installer only sees the OS portion of the disk. Verify its size and select the language and partition layout. After a successful install, type `INSPECT` to test the disk without the ISO. Changes made during that test are discarded with the temporary snapshot.

**How do I get the 5G back?** Only after the OS boots successfully, exit the test and type `BOOTED` in BootFlow. Read the next prompt, check the disk name and device number, then type the full `CLEAR STAGE …` line shown on your machine.

- `grow verified ext4 root` means BootFlow has verified a compatible root. After cleanup it extends the partition without changing its start and enlarges the filesystem with `resize2fs`. Look for `GROWN` and the number of MiB returned. Wait for `DONE` before leaving rescue mode.
- `leave that space unallocated` means cleanup leaves free space. Only a plain ext4 root at the end of the OS area with a matching UUID in `/etc/fstab` is eligible for automatic growth. Pass `--keep-free` to skip growth explicitly.
- If the OS never reaches a login prompt or reports an error, keep the installer and investigate. Never rerun the installer to reclaim space after leaving the rescue session.

**Single-disk ISO limits:** requires traditional BIOS, MBR, and a target smaller than 2 TiB. Creating the temporary area can destroy existing data immediately. For GPT, UEFI or unknown layouts choose `--workdir /mnt/data` on a separate volume. In that mode the installer can use the full target and no installer area is reserved on it.

### Whole disk images

Use an IMG, RAW or DD file, or a TAR containing exactly one regular disk image. gzip, xz and bzip2 compression are supported, including `.img.gz` and `.tar.xz`. The partition table already exists in the image. No QEMU or temporary 5G installer is involved.

Two streaming passes avoid holding the image in RAM. The first checks geometry and hashes each unpacked block. After confirmation, only matching blocks reach DD in the second pass. BootFlow flushes and verifies the entire written range. Budget two downloads or cache a single-use link with `--workdir` on a separate volume. An interruption will not undo previous writes.

### More details

<details>
<summary>Media, prerequisites and optional arguments</summary>

- Supply a trusted digest for the original download with `--sha256`. Transfer checks alone cannot prove the source is authentic. For missing filename extensions use `--format raw` or `--format iso`.
- To pass an ISO and the temporary disk size directly, use `bash boot2rescue.sh dd "https://example.org/installer.iso" 5G`. With a URL but no explicit size, BootFlow uses 5G. Add `--dry-run` to display the allocation without writing.
- Use Bash, GNU coreutils, util-linux, udev and a target with 512-byte logical sectors. Raw verification requires Python 3.8+ with standard compression modules. A smaller GPT disk image requires `sgdisk` to relocate its backup header without growing its partitions. QCOW2, VHD, VMDK and compressed ISOs cannot be written as raw disk data.
- The provider's rescue Linux frees the original disk. QEMU temporarily boots the installation ISO and maps the chosen disk range as its virtual drive. The installed OS then boots directly from the real disk.
- `--tools auto` prefers existing native tools. Missing tools on Debian or Ubuntu can be installed in an OverlayFS workspace. When the Ubuntu x86_64 BIOS graphical path would install an old QEMU package (before 8), it instead downloads a signed Ubuntu 26.04 QEMU runtime using the Ubuntu archive keyring, extracts it in a separate temporary directory and uses SDL. Use `--tools apt` to stick with the rescue distribution's own packages. The host's APT sources stay intact. Allow space for all temporary tools.
- `--md5` can detect transfer errors for a legacy ISO. It cannot authenticate a download. Prefer official HTTPS links and an independently trusted SHA-256.
- `--display gtk` uses Xorg and xinit on a Linux virtual terminal. `curses` only supports VGA text mode. `--firmware auto|bios|uefi` normally follows the rescue machine. x86_64 supports BIOS or OVMF. Aarch64 requires AAVMF and a graphical console. Choose a matching OS architecture and VirtIO support.
- `--memory` is in MiB and `--cpus` defaults to one. BootFlow sizes the guest from physical RAM and reserves memory for the rescue system. When available, 1G of temporary zram can help a low-memory machine. BootFlow rechecks active compressed swap before writing. Use `--zram off` to disable it. With 1,936 MiB of physical RAM and adequate free memory, for example, the calculation gives 1,536 MiB without zram or 1,664 MiB with 1G of zram. Compressed swap consumes physical memory. Large installation media can still fail to boot. The script does not open ports or add keys.
- At the inspection prompt, `REPAIR N` can rebuild initrd on a verified ext4 root on partition N. Only use this on trusted, inspected installations. Requires a unique matching kernel, valid GRUB and root UUID, /boot on the same partition and initramfs-tools. This executes guest utilities as root. A chroot cannot contain malicious software.
- Before removing the installer, BootFlow checks the filesystem with `e2fsck -fn` and runs `resize2fs -P` in read-only mode. On the automatic Ubuntu path above, if the old utilities report an unknown ext4 feature (`FEATURE_*`), it obtains a verified e2fsprogs package and extracts it into rescue RAM. Those tools are still available after the temporary disk is cleared. Failed preflight checks stop before cleanup. No ext4 features are disabled.
- `GROWN` reports the actual partition size increase. This includes any existing alignment gap up to 1 MiB at the end of the OS portion, so the amount shown can exceed the temporary size by 1 MiB.
- Automatic growth is limited to the single-disk ISO path. It requires sfdisk, Python 3, debugfs, e2fsck, dumpe2fs and resize2fs. Encrypted volumes, LVM roots, extended partitions, another last partition, unverified roots and large existing gaps are left alone.

</details>

<details>
<summary>Recovery and checkpoints</summary>

Check the current phase and disk activity. The printed workspace contains a `log` directory. Stop on unexplained errors. Do not remove locks to force a rerun. Restore the verified backup only after all writes have stopped.

**An ISO download can fail before the installer starts.** For a transient interruption BootFlow tries up to two more times. With a trusted `--sha256` it can request the remaining bytes and verify the entire file before installation. With no SHA-256, or if the server rejects a range, it restarts the download from byte zero. A download retry never recreates the temporary disk. This applies only to staged ISO downloads.

If all attempts fail, keep the rescue session open. Record the retained workspace and wait for the process to stop. Use the recovery arguments below with `--retry-installer` only if the original apt workspace and mounts are intact, the original ISO is complete, and you have a trusted digest. The script rechecks device identity under lock. A guest log without the original OS mapping blocks recovery. Restore the backup if uncertain.

**Continue within one rescue session.** For an inspected single-disk ISO installation with the apt overlay and both original mappings still present, wait until the original process has exited. Verify the guest and all workspace files. Pass `--resume DIRECTORY --target DEVICE --sha256 DIGEST` to `dd`, using the original ISO hash and the same `--boot-size` if nondefault. This resumes inspection without formatting or launching the installer again. Lost mounts, ambiguous UUIDs or a missing original lock stop recovery. Confirm with `RESUME`.

**Restart a failed installer.** Add `--retry-installer` to the recovery arguments only in the same rescue session, after the old process has stopped. The retained ISO must still match its SHA-256. A normal `--resume` only resumes inspection. You can request a different guest RAM size with `--memory`. Restarting requires the explicit `RETRY INSTALLER` target confirmation and may overwrite the OS area. Do not use it to recover space after a successful installation.

The 5G installer area is disk space. The `--memory` setting is RAM used to start the guest kernel, unpack the initial ramdisk and run the installer. Streaming a complete disk image does not require this VM.

With ISO media, data can be overwritten as soon as `BACKUP VERIFIED` is confirmed. Confirm `INSPECT` only after verifying the installation. `BOOTED` requires an actual boot without the ISO. `CLEAR STAGE` removes the installer and returns space on eligible layouts.

</details>

<details>
<summary>Run the offline tests</summary>

The offline tests use ordinary files in a test directory only; they never touch a real disk.

```bash
bash -n boot2rescue.sh
shellcheck boot2rescue.sh
python3 -B -m unittest discover -s tests -v
```

</details>

---

## Add the Alpine rescue entry (`boot2rescue.sh alpine`)

For cloud servers whose provider has no separate rescue mode: adds an **Alpine Linux Minimal** entry to the system's GRUB menu so you can boot into a temporary Alpine Linux to repair or reinstall the original system. Some providers (e.g. Tencent Cloud) already offer a rescue mode, in which case this extra entry is unnecessary.

```bash
bash boot2rescue.sh alpine
```

![Installation Process](assets/img/installShell.webp)

> For high-version systems like Debian 12, the default reboot is a fast reboot, which may require using `reboot -f` to force a reboot to enter the Grub boot interface.

After installation, you can select Alpine in the boot menu:

![Grub Selection Page](assets/img/grubUI.webp)

---

## Boot from an ISO on a data disk (`boot2cbs.sh`)

For installing an OS on a cloud server from an ISO: attach an extra cloud disk first. The script downloads or copies the ISO into that disk's `isos` directory and adds a **Boot from ISO** entry to GRUB, so you can boot into the ISO installer at startup.

Prerequisite: **pre-attach a cloud disk** to hold the ISO file.

```bash
# Download the script
wget https://cnb.cool/Mintimate/tool-forge/bootflow/-/git/raw/main/boot2cbs.sh
# Run it with the ISO file path or download URL
bash boot2cbs.sh -i <ISO file path/ISO download URL>
```

![Mount ISO for Grub Boot](assets/img/mountISO.webp)

After setup, you can select the ISO in the boot menu:

![Grub ISO Selection](assets/img/grubUI-ISO.webp)

---

## License

[![GPLv3](gplv3.png)](LICENSE)
