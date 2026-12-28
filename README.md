# BootFlow 🚀

给云服务器「装系统、进救援、从 ISO 启动」的引导工具集 | "From BIOS to System, Simply Boot."

[English](README.en.md) · [CNB](https://cnb.cool/Mintimate/tool-forge/bootflow) · [GitHub](https://github.com/Mintimate/bootflow)

## 我该用哪个脚本？

| 你想做的事 | 命令 | 适用场景 |
| --- | --- | --- |
| 在救援模式里用镜像直链重装系统盘 | `bash boot2rescue.sh dd` | 云厂商自带救援模式（如腾讯云），或已进入 Live Linux |
| 给没有救援模式的服务器加个救援入口 | `bash boot2rescue.sh alpine` | 云厂商没提供救援模式，借 GRUB 启动临时 Alpine |
| 把 ISO 放到数据盘，开机从 GRUB 启动安装 | `bash boot2cbs.sh -i <ISO>` | 服务器额外挂了一块云硬盘，用来放 ISO 启动盘 |

> 腾讯云等厂商已自带独立救援模式时，直接进救援模式用第一个命令即可，不需要先跑 `alpine`。

---

## 用镜像直链重装系统（`boot2rescue.sh dd`）

### 一眼分清：什么时候直接 DD？什么时候走 QEMU？

同样执行 `bash boot2rescue.sh dd`，脚本会自动根据镜像类型走两条完全不同的路线：

| 镜像类型 | 支持格式 / 常见例子 | 底层怎么装 | 要划 5G 临时盘或点图形界面吗？ |
| --- | --- | --- | --- |
| **整盘 / 云优化镜像**<br/>（自带分区表与引导） | `.raw`、`.img`、`.qcow2`、`.dd`<br/>支持 `.gz` / `.xz` / `.bz2` 或单盘 `.tar.*`<br/>（含 Ubuntu `.img` 实为 `qcow2` 的云镜像、Kali/Debian `genericcloud.tar.xz`） | **直接 DD 写盘**<br/>边流式解压/解包边校验，直写硬盘并回读核对，**不启动 QEMU** | **不需要**<br/>全程命令行，确认一次 `WRITE` 自动写完 |
| **ISO 安装光盘**<br/>（内含系统安装器） | `*.iso`<br/>（如标准发行版安装盘、飞牛 fnOS / FygoOS ISO） | **QEMU 虚拟机安装**<br/>默认从盘尾借 `5G` 放 ISO 和工具，拉起 QEMU 跑安装向导，装完再收回 `5G` | **需要**<br/>需在云控制台 VNC 里操作安装界面 |

> **选型建议**：在云服务器上装 Debian、Ubuntu、Kali、Rocky、Fedora 等常规 Linux，**优先选官方 Cloud Image（云优化镜像）走直接 DD**，体积只有两三百兆，首启由 `cloud-init` 自动配网和扩容；只有目标系统不提供云镜像、只发 ISO（如部分 NAS 系统）时，再走 ISO + QEMU 路线。

```mermaid
flowchart TB
    A("救援模式 VNC 终端执行<br/>bash boot2rescue.sh dd") --> B{"脚本自动识别镜像"}
    B -->|".img / .raw / .qcow2 / .tar.xz"| C["直接 DD 路线（无 QEMU）<br/>校验镜像 → 写入云盘 → 回读比对"]
    B -->|"*.iso 安装光盘"| D["QEMU 安装路线<br/>盘尾借 5G → 跑图形/文本安装器 → 试启动 → 收回 5G"]
    C --> E("退出救援模式，从云盘正常开机")
    D --> E
    classDef common fill:#EAF0F6,stroke:#627C93,color:#19344A
    classDef raw fill:#E3F6F1,stroke:#328477,color:#114D42
    classDef iso fill:#E8F0FF,stroke:#507BC5,color:#1F447E
    class A,B,E common
    class C raw
    class D iso
```

### 动手前必读

1. **先备份再操作**：写盘会直接覆盖目标硬盘，操作前务必先创建云盘快照或自定义镜像，并确认能正常回滚。
2. **在独立救援系统的 VNC 中执行**：必须先进入云厂商救援模式（或 Live Linux）腾出原系统盘，用 `root` 在**控制台 VNC** 操作（不支持通过 SSH 运行）。

### 快速开始

先在救援终端下载并校验新版脚本：

```bash
work=$(mktemp -d) && cd "$work" &&
curl -fL --proto '=https' --proto-redir '=https' -o bootflow.download \
  https://cnb.cool/Mintimate/tool-forge/bootflow/-/git/raw/main/boot2rescue.sh &&
grep -Fxq '# BootFlow-Image-API: 2' bootflow.download &&
mv bootflow.download boot2rescue.sh &&
sha256sum boot2rescue.sh
```

然后启动（手上有官方镜像 SHA-256 的话，推荐加上 `--sha256 <校验值>`）：

```bash
bash boot2rescue.sh dd
```

粘贴镜像的 **HTTPS 直链**（或本地绝对路径）回车即可。为防临时签名泄露，粘贴时默认不回显；若部分云平台 VNC「粘贴命令」会吞掉首字母 `h`，可在粘贴内容前垫一个空格。

---

### 路线一：直接 DD（云优化镜像 / 整盘镜像）

粘贴 `.img`、`.raw`、`.qcow2` 或 `.tar.xz` 直链后，脚本**不会**询问临时盘大小，也不会启动 QEMU：

1. **预检（只读）**：第一遍流式读取并解包（即使是后缀为 `.img` 的 `qcow2` 也会按文件头自动识别），核对虚拟盘大小、引导签名（`0x55aa`）、MBR/GPT 分区表和下载摘要，此时硬盘未发生任何写入。
2. **确认写盘**：核对屏幕打印的目标盘和容量，按提示输入 `WRITE <设备名> <设备号>`。
3. **写入与回读**：第二遍只把分块摘要完全一致的数据写入目标盘，写完自动回读整盘范围校验 SHA-256；若写入的是小于云盘容量的 GPT 镜像，还会调用 `sgdisk -e` 自动把 GPT 备份表移到硬盘末尾。看到 `DONE` 即可退出救援模式开机。

> **小贴士**：
> - 未加 `--workdir` 时，HTTPS 直链会流式读取两遍（省内存、不占盘，但直链需允许重复下载）；一次性签名链接可挂载独立卷并加 `--workdir /mnt/data` 缓存。
> - 官方 `genericcloud` / `cloudimg` 镜像通常依赖云平台的 `cloud-init` 自动扩容并注入登录密钥；若所在平台不支持 `cloud-init`，退出救援前请先挂载新系统根分区设好密码或 SSH 公钥。
> - `qcow2` 仅支持独立、未加密、默认 `zlib/deflate` 压缩的 v2/v3 整盘镜像（自动拒绝带外部 `backing_file` 或 `data_file` 的镜像）。

---

### 路线二：QEMU 安装器（ISO 安装光盘）

以 **40G 单块云盘**为例，默认从盘尾借 `5G` 存放 ISO 和 QEMU 工具，把前 **35G** 映射给虚拟机安装系统；试启动通过后清理这 `5G` 并自动扩回根分区：

```mermaid
flowchart TB
    subgraph RES["① 救援模式内运行 QEMU"]
        V["QEMU 安装器"] -->|"写入新系统"| H["云盘前 35G（系统区）"]
        V -.->|"读取光盘"| T["云盘后 5G（临时安装盘）"]
    end
    H --> R["② 脱离光盘试启动（INSPECT → BOOTED）"]
    T --> R
    R -->|"末尾是普通 ext4 根分区"| O["清理临时盘并自动扩满 40G"]
    R -->|"LVM / 加密 / 其他布局"| F["清理临时盘，留出未分配空间"]
    O --> X("③ 退出救援模式，正常开机")
    F --> X
    style RES fill:#f7fafc,stroke:#9eb2c2,color:#21344b
    classDef drive fill:#EEF2F6,stroke:#657C8F,color:#19344A
    classDef sys fill:#E3F6F1,stroke:#328477,color:#114D42
    classDef scratch fill:#E8F0FF,stroke:#507BC5,color:#1F447E
    class V,R,F drive
    class H,O,X sys
    class T scratch
```

按屏幕提示依次输入以下确认词即可走完全程：

| 阶段 | 你需要输入 | 作用 |
| --- | --- | --- |
| 1. 开始写盘前 | `BACKUP VERIFIED <设备名> <设备号>` | 确认已做好备份，开始在盘尾创建临时安装盘并拉起安装器 |
| 2. 安装器重启后 | `INSPECT`（或 `REPAIR N`） | 不挂光盘试启动一次新系统（改动仅落在临时快照）；若需重建第 N 分区 `initrd` 可输 `REPAIR N` |
| 3. 试启动关机后 | `BOOTED` | 在试启动的系统里正常关机切回终端后，确认新系统已能独立启动 |
| 4. 回收临时空间 | `CLEAR STAGE <设备名> <设备号>` | 擦除盘尾 5G 临时盘；若末尾是紧邻的普通 `ext4` 根分区则自动无损扩容 |

**使用注意：**
- **单盘模式限制**：盘尾借空间仅适用于 **传统 BIOS + 新系统使用 MBR 分区表 + 磁盘小于 2 TiB**。如果是 UEFI 启动、ARM64，或安装器必须写 GPT 分区表，请挂载另一块盘或内存盘指定 `--workdir /mnt/data`（此时整块目标盘完整交给安装器，无需借 5G）。
- **切勿在云控制台重启**：安装器提示重启时在安装界面内点确认即可，QEMU 会自动退出回到救援终端继续后续步骤。
- **首启检查网卡名**：正式开机后若连不上网，打开 VNC 用 `ip -br link` 查看真实网卡名（如 `eth0`），部分用 `ifupdown` 的系统会把 DHCP 写死在安装阶段的虚拟网卡（如 `ens3`）上，改掉 `/etc/network/interfaces` 重启即可。

---

### 进阶参数与故障恢复

<details>
<summary>常用可选参数</summary>

可直接在命令行传参，例如：`bash boot2rescue.sh dd "https://example.org/os.iso" 6G --sha256 <HEX>`

| 参数 | 适用路线 | 说明 |
| --- | --- | --- |
| `--target /dev/vda` | 通用 | 机器存在多块硬盘时，显式指定目标整盘 |
| `--sha256 <HEX>` | 通用 | 校验原始下载文件的 SHA-256（强烈推荐） |
| `--workdir <DIR>` | 通用 | 使用独立挂载卷存放临时文件：DD 路线只下载一遍；ISO 路线支持 UEFI/GPT 整盘安装 |
| `--format raw\|qcow2\|iso` | 通用 | 下载链接没有常规文件后缀时手动指定类型 |
| `--dry-run` | 通用 | 只读检查目标盘与空间分配，不执行任何写入 |
| `--boot-size 6G` | 仅 ISO | 自定义盘尾临时安装盘大小（默认 `5G`，镜像较大时调大） |
| `--keep-free` | 仅 ISO | 清理临时安装盘后保留未分配空间，不自动扩容根分区 |
| `--memory <MiB>` / `--cpus <N>` | 仅 ISO | 手动指定 QEMU 虚拟机内存（默认按救援机可用内存与 `1G` 临时 zram 自动计算）与核数 |
| `--display gtk\|curses` | 仅 ISO | 默认 `gtk` 图形界面；纯 VGA 文本安装器可选 `curses` |
| `--tools auto\|native\|apt` | 仅 ISO | 默认优先用现成 QEMU，缺失时在 OverlayFS 临时环境按需拉取（不污染宿主源） |
| `--md5 <HEX>` | 仅 ISO | 官网只公布旧式 MD5 时用于核对传输完整性 |

</details>

<details>
<summary>ISO 安装中途断线或报错怎么恢复？</summary>

遇到未知报错先停下，不要强删 `/run/bootflow-install.lock` 重头再跑。先看屏幕保留的 `Retained: work=...` 路径及其中 `log/` 目录下的日志：

1. **ISO 下载中途断线（安装器尚未启动）**：脚本会自动重试最多 2 次（带 `--sha256` 时支持断点续传并校验完整文件，不会重新分盘）。
2. **安装已完成，但试启动前中断或需修引导**：保持在**同一次救援会话**且原进程已退出，执行：
   ```bash
   bash boot2rescue.sh dd --resume /mnt/bootflow.XXXXXXXX --target /dev/vda --sha256 <原ISO的SHA256>
   ```
   （若临时盘改过大小需补上相同的 `--boot-size`）。确认 `RESUME` 后可直接回到 `INSPECT` / `REPAIR N` 检查点，不会重新分盘或重跑安装器。
3. **保留原临时盘，重新启动安装器**：在同一次救援会话中，于上述 `--resume` 命令后追加 `--retry-installer`（可配合 `--memory` 调整内存），确认 `RETRY INSTALLER` 后只重跑安装器覆盖系统区。
4. **不确定文件是否完整**：等磁盘读写彻底停下后退出救援模式，直接用此前的快照或自定义镜像回滚最稳妥。

</details>

<details>
<summary>运行本地离线测试</summary>

离线测试只在临时目录的普通文件上模拟，不会触碰任何真实块设备：

```bash
bash -n boot2rescue.sh
shellcheck boot2rescue.sh
python3 -B -m unittest discover -s tests -v
```

</details>

---

## 添加 Alpine 救援启动项（`boot2rescue.sh alpine`）

适用于云厂商**没有提供独立救援模式**的服务器：在原系统 GRUB 菜单里添加一个 **Alpine Linux Minimal** 内存系统启动项，重启选它即可把系统盘腾出来维护或重装。

```bash
bash boot2rescue.sh alpine
```

![安装过程](assets/img/installShell.webp)

> Debian 12 等系统重启较快，可能需要 `reboot -f` 强制重启才来得及在 VNC 里看到 GRUB 菜单。

![grub选择页面](assets/img/grubUI.webp)

---

## 从数据盘上的 ISO 启动（`boot2cbs.sh`）

如果服务器已经额外挂载了一块数据盘，也可以直接把 ISO 放到数据盘并写入 GRUB 启动项，开机选择 **Boot from ISO** 进入安装界面：

```bash
wget https://cnb.cool/Mintimate/tool-forge/bootflow/-/git/raw/main/boot2cbs.sh
bash boot2cbs.sh -i <ISO文件路径或直链>
```

![挂载ISO到Grub引导](assets/img/mountISO.webp)

![grub选择ISO](assets/img/grubUI-ISO.webp)

---

## 许可证

[![GPLv3](gplv3.png)](LICENSE)
