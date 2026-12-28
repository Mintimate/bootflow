# BootFlow 🚀

给云服务器「装系统、进救援、从 ISO 启动」的引导工具集 | "From BIOS to System, Simply Boot."

[English](README.en.md) · [CNB](https://cnb.cool/Mintimate/tool-forge/bootflow) · [GitHub](https://github.com/Mintimate/bootflow)

## 我该用哪个功能？

BootFlow 有三个脚本，按你的需求选一个就行：

| 你想做的事 | 用哪个 | 一句话说明 |
| --- | --- | --- |
| 手里有系统镜像的直链，想直接给云盘重装系统 | `boot2rescue.sh dd` | 在救援环境里把 ISO 或整盘镜像写进云盘 |
| 云厂商没有救援模式，想给服务器加一个救援启动项 | `boot2rescue.sh alpine` | 在 GRUB 里加一个 Alpine Linux 救援入口 |
| 想让服务器开机时从数据盘上的 ISO 启动安装 | `boot2cbs.sh` | 把 ISO 放到数据盘并加入 GRUB 菜单 |

> 腾讯云等厂商已自带独立救援模式时，通常不需要再配置 Alpine 救援项，直接用第一种方式即可。

---

## 用镜像直链重装系统（`boot2rescue.sh dd`）

### 这是做什么的

把云服务器的系统盘腾出来，从独立的 Linux 救援环境启动，粘贴一个系统镜像的 **HTTPS 直链**（或本地文件路径），BootFlow 会帮你把系统装进云盘，最后退出救援、直接从云盘开机。

它支持两种镜像，操作方式不同：

- **安装光盘 ISO**（如 `system.iso`）：类似用 U 盘装系统。脚本在硬盘末尾临时划出一块空间放安装器和 ISO，用 QEMU 运行安装器，装好并试启动成功后，再把这块临时空间清理掉、还给系统。
- **整盘镜像**（`.img`、`.raw`、`.dd`，或只含一个磁盘文件的 TAR 包）：镜像里已经带好分区表，直接流式写入硬盘即可，不需要 QEMU，也不用预留临时空间。

### 动手前必读

- **会覆盖目标硬盘，请先备份整盘，并确认备份可以恢复。**
- 需要从独立的 Linux Live 系统或云厂商救援环境启动，以 root 身份在**本地控制台或 VNC** 操作（不能通过 SSH）。
- 本功能仍处于实验阶段。

### 快速开始：3 步

<details>
<summary>第一次使用？先获取新版脚本</summary>

```bash
work=$(mktemp -d) && cd "$work" &&
curl -fL --proto '=https' --proto-redir '=https' -o bootflow.download \
  https://cnb.cool/Mintimate/tool-forge/bootflow/-/git/raw/main/boot2rescue.sh &&
grep -Fxq '# BootFlow-Image-API: 2' bootflow.download &&
mv bootflow.download boot2rescue.sh &&
sha256sum boot2rescue.sh
```

如果没有输出脚本摘要就先停下。这个标记只用来区分功能版本，请自行核对来源和代码。历史版本会忽略传入的参数，甚至可能直接修改 GRUB。云厂商已经提供救援模式时，就不用再配置 Alpine。

</details>

```bash
bash boot2rescue.sh dd
```

1. 粘贴可信的 HTTPS 直链，或输入本地镜像的绝对路径。为保护有时效签名的链接，输入时不回显。 如果 VNC 粘贴后提示缺少开头的 `h`，在脚本退出后，用公开的示例网址检查控制台有没有漏掉首字符。输入时会忽略 HTTPS 直链前后的普通空格。请勿回显带有临时签名的链接。
2. 如果是安装 ISO，需要指定临时安装盘大小，默认 **5G**，直接回车即可；整盘镜像会跳过这一步。
3. 看清自动列出的目标设备、容量和分区分配，再确认清盘。如果有多块候选盘，要用 `--target` 指定。

```mermaid
flowchart TB
    A("从救援系统启动，粘贴直链")
    A --> B["整盘镜像<br/>例如 .img.gz"]
    A --> C["安装光盘<br/>例如 system.iso"]
    B --> D["边解压边 DD<br/>写完读回校验"]
    C --> E["临时划出 5G<br/>用安装器装系统"]
    D --> F("退出救援模式，从云盘开机")
    E --> F
    classDef common fill:#EAF0F6,stroke:#627C93,color:#19344A
    classDef raw fill:#E3F6F1,stroke:#328477,color:#114D42
    classDef iso fill:#E8F0FF,stroke:#507BC5,color:#1F447E
    class A,F common
    class B,D raw
    class C,E iso
```

### 屏幕上会让你输入什么

安装过程中脚本会要求你输入几个关键词来逐步确认，按顺序看清再回复：

| 关键词 | 含义 |
| --- | --- |
| `BACKUP VERIFIED` / `WRITE` | 确认已备份、可以覆盖原盘（ISO 用前者，整盘镜像用后者） |
| `INSPECT` | 安装完成，让新系统脱离虚拟光盘试启动；试启动的改动会随临时快照丢弃 |
| `BOOTED` | 确认新系统已能独立启动成功，接下来才清理临时盘 |
| `CLEAR STAGE …` | 清理临时安装盘，并在符合条件时归还空间；按屏幕提示输入完整命令（含设备名和设备号） |
| `GROWN` / `DONE` | 扩容完成、归还的 MiB 数 / 全部完成，可以退出救援模式 |

**试启动成功，退出救援后为什么连不上？** 先从云控制台打开 VNC，看机器是否需要手动开机。能进 Linux 但没拿到地址时，用 `ip -br addr` 和 `ip -br link` 核对实际网卡。安装器里看到的网卡名和地址只属于临时虚拟机。若系统使用 [ifupdown](https://manpages.debian.org/trixie/ifupdown/interfaces.5.en.html)，检查 `/etc/network/interfaces` 里自动启动和 DHCP 指定的接口是否与实际网卡一致。其他系统应查看各自的网络管理设置。BootFlow 不会改写新系统的网络配置。

### 举例：40G 的云盘装 ISO 是怎么分配的

用默认值时，盘尾的 5G 存放 ISO 和临时工具，前面的 **35G 全部分给系统**。如果 ISO 较大，填 `8G` 就分成 8G 和 32G。脚本按实际盘容量计算，G 按 GiB 计量。

```mermaid
flowchart TB
    subgraph RES["① 云服务器仍处于救援模式"]
        L["临时 Linux<br/>从救援光盘启动"] -->|"BootFlow 启动"| V["QEMU 里的安装器"]
        V -->|"写入系统"| H["云盘前 35G<br/>系统盘"]
        V -.->|"读取 ISO"| T["同一块盘后 5G<br/>临时安装盘"]
    end
    H --> R["② 试启动成功后<br/>确认清理临时盘"]
    T --> R
    R -->|"末尾是可扩的 ext4 根分区"| O["自动收回 5G"]
    R -->|"其他布局"| F["保留未分配空间"]
    O --> X("③ 退出救援模式<br/>云服务器从系统盘启动")
    F --> X
    style RES fill:#f7fafc,stroke:#9eb2c2,color:#21344b
    classDef drive fill:#EEF2F6,stroke:#657C8F,color:#19344A
    classDef sys fill:#E3F6F1,stroke:#328477,color:#114D42
    classDef scratch fill:#E8F0FF,stroke:#507BC5,color:#1F447E
    class L,V,R,F drive
    class H,O,X sys
    class T scratch
```

安装器只能看见分给系统的那部分硬盘。核对目标容量，选好语言和分区。安装成功后输入 `INSPECT` 试启动；试启动时的改动会随临时快照一起丢弃。

**怎样收回那 5G？** 只在看到新系统正常启动后退出试启动，回到 BootFlow，输入 `BOOTED`。检查下一步的提示，确认设备名和设备号，再按屏幕要求输入完整的 `CLEAR STAGE …`。

- `grow verified ext4 root` 表示脚本已核对根分区。清理临时盘后，它会保留起点并延长该分区，用 `resize2fs` 扩大文件系统。看到 `GROWN` 以及归还的 MiB 数，再等 `DONE` 后退出救援模式。
- `leave that space unallocated` 表示清理后保留未分配空间。只有紧挨着临时盘、UUID 与 `/etc/fstab` 一致的普通 ext4 根分区才会自动扩容。加入 `--keep-free` 可以主动跳过扩容。
- 如果看不到登录提示或系统出现错误，保留临时盘，先排查启动问题。已经退出救援环境的机器，切勿为了扩容重新运行安装命令。

**单盘 ISO 模式的限制：** 仅支持传统 BIOS、MBR 和小于 2 TiB 的磁盘，而且创建临时区时就会破坏原盘数据。如果是 UEFI、GPT，或无法确定安装器的分区方式，请改用独立工作卷 `--workdir /mnt/data`：这时整个目标盘都交给安装器，无须再分 5G。

### 写入已经做好的整盘镜像

支持 `.img`、`.raw`、`.dd`，也可以是只含一个普通磁盘文件的 TAR 包；支持 gzip、xz 和 bzip2 压缩，比如 `.img.gz`、`.tar.xz`。镜像已经有分区表，直接按流解包和 DD，不需要 QEMU，也不用预留 5G。

默认分两遍读取：第一遍核对解压后的容量、分区和摘要；确认写入后，第二遍只把逐块比对一致的数据交给 DD，完成后读回整个写入范围。这样不必把镜像全部装进内存。直链要能下载两次，流量也按两次计算；一次性链接需要用独立工作卷缓存。中途失败不能自动撤销已写入的内容。

### 更多细节

<details>
<summary>镜像校验、环境要求和可选参数</summary>

- `--sha256` 接受下载文件的可信摘要。只给链接时，脚本可以核对数据是否一致，无法自行确认镜像来源。无后缀的地址使用 `--format raw` 或 `--format iso`。
- 可在 `dd` 后直接带网址和可选的临时盘大小，例如 `bash boot2rescue.sh dd "https://example.org/installer.iso" 5G`。传入网址但省略大小时默认 5G。`--dry-run` 仅查看目标和分配结果。
- 两种方式都需要 Bash、GNU coreutils、util-linux、udev 和可信安装源。仅支持 512 字节逻辑扇区。整盘镜像校验还需 Python 3.8 以上，GPT 镜像小于目标盘时需 `sgdisk` 移动备份表头，分区大小不变。不要把 QCOW2、VMDK、VHD 或压缩 ISO 当成 RAW。
- 云厂商提供的救援系统负责把原系统盘腾出来。QEMU 在这个 Linux 里运行 ISO 的安装器，虚拟硬盘映射到选定的实际磁盘范围。装好后从物理盘启动，运行中的系统不需要 BootFlow 的 QEMU。
- `--tools auto` 优先使用已有的 QEMU。Debian 和 Ubuntu 救援系统缺少工具时，通过 OverlayFS 安装临时依赖。使用临时安装工具时，若 Ubuntu x86_64 BIOS 图形环境的软件源仅提供 QEMU 8 以前的版本，脚本会单独下载 Ubuntu 26.04 的 QEMU 和运行库，沿用 Ubuntu 签名密钥，解包到临时目录并使用 SDL。`--tools apt` 可以只用当前发行版的包。这个选择不会改变宿主的软件源。相关文件都要能放进临时盘。
- 只提供 MD5 的旧版 ISO 可用 `--md5` 核对传输错误。它不能证明镜像来自官方。优先选官方 HTTPS 直链并用可信 SHA-256 检查。
- `--display gtk` 用 Xorg 和 xinit 在 Linux 虚拟终端显示图形安装器。`curses` 只适合 VGA 文本模式。`--firmware auto|bios|uefi` 默认跟随救援主机，x86_64 可用 BIOS 或 OVMF，aarch64 需要 AAVMF 和图形界面。镜像需与宿主同架构，并支持 VirtIO。
- `--memory` 以 MiB 计，`--cpus` 默认 1。脚本按救援机实际可见的物理内存分配。低内存主机在条件允许时启用 1G 临时 zram，会先给救援系统留出空间，再在写盘前核对 zram 是否生效。可以用 `--zram off` 禁用。以本轮实测的 1,936 MiB 主机为例，在可用内存充足时，无 zram 的计算结果为 1,536 MiB，启用 1G zram 后为 1,664 MiB。zram 本身也占用内存。该计算不保证任意 ISO 都能启动。不会在宿主开放端口或配置密钥。
- 确认安装器的输出和根分区后，如需重建启动镜像，使用 `REPAIR N`，N 是实际 ext4 根分区号。需要可匹配的单一内核、可核对的 GRUB 和根 UUID、同卷 /boot、initramfs-tools。仅对信任的系统使用。此步骤会以 root 运行客户机工具，chroot 不能隔离恶意代码。
- 清理前先用 `e2fsck -fn` 检查文件系统，再用 `resize2fs -P` 做只读容量预检。在上面的 Ubuntu 自动安装环境里，如果旧工具把 ext4 特性显示为 `FEATURE_*`，会用发行版密钥校验新版 e2fsprogs 包，把它单独解到救援内存。即使清掉临时安装盘，扩容工具也还在。兼容性预检出错就停止，保留安装盘，不关闭 ext4 特性。
- `GROWN` 显示新旧分区的实际容量差。脚本允许旧分区与临时盘之间存在最多 1 MiB 的对齐余量，因此显示值可能多出 1 MiB。
- 自动扩容只用于单盘 ISO 安装，并要求 sfdisk、Python 3、debugfs、e2fsck、dumpe2fs、resize2fs 等工具可用。遇到加密、LVM、扩展分区、尾部另有分区、无法核实的 fstab 或较大的原有空闲区，都不自动扩大文件系统。

</details>

<details>
<summary>安装中断怎么办？</summary>

先从控制台确认当前阶段和磁盘活动。工作区路径显示在屏幕上，`log` 里有安装和试启动记录。遇到未知错误立即停下。不要删除安装锁强行重跑。确定所有写入已经停止后再使用快照或私有镜像恢复。

**安装器还没启动，ISO 下载就中断了。** BootFlow 遇到连接重置等临时错误时，最多再试两次。提供可信的 `--sha256` 后，才会尝试按字节续传，并在安装前核对整个文件。服务器不支持续传，或只给了链接、MD5，就从文件开头重新下载。这个过程只会重试 ISO 下载，不会重新分盘。整盘镜像的写入路径保持不变。

最终仍失败时，留在同一次救援会话，等进程停止，记录 `Retained` 后的工作目录。只有可确认工具和挂载未变、使用了 apt 临时环境、首次进入安装器前已补齐原文件且另有可信 SHA-256 时，才可以按下文的恢复参数加 `--retry-installer`。脚本会检查临时盘和运行库，加锁后再次确认设备状态。出现旧安装日志但找不到原系统区映射时会停止。不能确认工作区完整或镜像来源时，恢复备份。

**在同一救援会话中继续。** 默认接续适用于已经完成安装、用过 apt 临时工具区、仍然保持两段映射且原进程已退出的 ISO 单盘任务。先比对源文件、根分区和引导配置。确认工作区是本次创建、可以信任后，给 `dd` 增加 `--resume 原工作区路径 --target 原设备 --sha256 原ISO摘要`。临时盘不是默认大小时，还要提供相同的 `--boot-size`。这只会从检查点继续，不会重新分盘或启动安装器。原挂载和锁失效时不要强行接续。只读识别不能确认根分区时，修复会停止。确认后输入 `RESUME`。

**重新启动安装器。** 仅在同一救援会话、原进程已停止、保留的 ISO 校验一致且愿意重新写入系统区域时，在上述恢复参数后加上 `--retry-installer`。普通 `--resume` 只继续检查。重试可以使用 `--memory` 指定另一组可用内存，输入 `RETRY INSTALLER` 和屏幕上的设备信息才会启动。已成功安装的机器不应使用此选项。

临时安装盘的 5G 来自硬盘。`--memory` 取的是内存，供 QEMU 启动内核、展开 initrd 和运行安装器。即使硬盘有余量，安装器也要有足够的内存才能启动。整盘镜像的流式 DD 路径不需要这台临时虚拟机。

如果是安装光盘，`BACKUP VERIFIED` 之后就可能覆盖原盘。`INSPECT` 前确认安装完整，`BOOTED` 前确认系统能脱离安装介质启动。`CLEAR STAGE` 表示清理临时盘，并会在符合条件时归还空间。

</details>

<details>
<summary>运行离线测试</summary>

离线测试只会向测试目录里的普通文件写入数据，不会碰真实磁盘。

```bash
bash -n boot2rescue.sh
shellcheck boot2rescue.sh
python3 -B -m unittest discover -s tests -v
```

</details>

---

## 添加 Alpine 救援启动项（`boot2rescue.sh alpine`）

适用于云厂商没有提供独立救援模式的云服务器：在系统的 GRUB 启动菜单里添加一个 **Alpine Linux Minimal** 入口，开机后选择它即可进入一个临时的 Alpine 系统，用来修复或重装原系统。部分云厂商自带救援模式（如腾讯云），可以直接进入救援系统，无需再添加这个启动项。

```bash
bash boot2rescue.sh alpine
```

![安装过程](assets/img/installShell.webp)

> Debian 12 等高版本系统默认使用快速重启，可能需要执行 `reboot -f` 强制重启，才能进入 GRUB 引导界面。

安装后，可以在开机引导菜单中选择 Alpine：

![grub选择页面](assets/img/grubUI.webp)

---

## 让服务器从数据盘上的 ISO 启动（`boot2cbs.sh`）

适用于想在云服务器上通过 ISO 安装系统的场景：先给服务器额外挂载一块云硬盘，脚本会把 ISO 下载或复制到这块盘的 `isos` 目录，并在 GRUB 里添加 **Boot from ISO** 启动项，开机即可选择从该 ISO 进入安装界面。

操作前提：**提前挂载一块云硬盘**，用于存放 ISO 文件。

```bash
# 下载脚本
wget https://cnb.cool/Mintimate/tool-forge/bootflow/-/git/raw/main/boot2cbs.sh
# 执行脚本（参数为 ISO 的文件路径或下载地址）
bash boot2cbs.sh -i <ISO文件路径/ISO下载地址>
```

![挂载ISO到Grub引导](assets/img/mountISO.webp)

挂载后，可以在开机引导菜单中选择从 ISO 启动：

![grub选择ISO](assets/img/grubUI-ISO.webp)

---

## 许可证

[![GPLv3](gplv3.png)](LICENSE)
