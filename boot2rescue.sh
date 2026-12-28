#!/bin/bash
# BootFlow rescue entry. Standalone image handling in the provider console.
# BootFlow-Image-API: 2
# SPDX-License-Identifier: GPL-3.0-only

# Author: @Mintimate
# Blog: https://www.mintimate.cn/about
# Reference: https://www.rehiy.com/post/441/

# Accept the original bash -c invocation as well as execution from a reviewed file.
if [[ ${BASH_SOURCE[0]:-$0} != "$0" ]]; then
    printf '%s\n' 'BootFlow must be executed, not sourced.' >&2
    return 2
fi

# echo 标准化
RED='\033[0;31m'    # 红色
GREEN='\033[0;32m'  # 绿色
YELLOW='\033[0;33m' # 黄色
NC='\033[0m'        # 重置颜色

check_system() {
    # 检测架构并设置镜像源
    ARCH=$(uname -m)
    if [ "$ARCH" = "x86_64" ]; then
        echo -e "${GREEN} 当前是 x86_64 架构 ${NC}"
        repo="https://mirrors.tuna.tsinghua.edu.cn/alpine/edge"
        modl="$repo/releases/x86_64/netboot/modloop-virt"
        kernel="vmlinuz-virt"
        initramfs="initramfs-virt"
    elif [ "$ARCH" = "aarch64" ]; then
        echo -e "${GREEN} 当前是 aarch64 架构 ${NC}"
        repo="https://mirrors.tuna.tsinghua.edu.cn/alpine/edge"
        modl="$repo/releases/aarch64/netboot/modloop-virt"
        kernel="vmlinuz-virt"
        initramfs="initramfs-virt"
    else
        echo -e "${RED}不支持的架构: $ARCH ${NC}"
        exit 1
    fi
}

printMintimate() {
    echo -e "${GREEN}
_____________________________________________________________
    _   _
    /  /|     ,                 ,
---/| /-|----------__---_/_---------_--_-----__---_/_-----__-
  / |/  |   /    /   )  /     /    / /  )  /   )  /     /___)
_/__/___|__/____/___/__(_ ___/____/_/__/__(___(__(_ ___(___ _
         Mintimate's Blog:https://www.mintimate.cn
_____________________________________________________________${NC}"
    echo -e "${GREEN}
    快速配置 Linux 服务器救援模式
    适用于 grub 引导启动的系统
    作者：Mintimate

    获取帮助 -> QQ：198330181
    （限：求助前，有给我视频三连的粉丝用户）

    捐赠和赞赏：
    https://www.afdian.com/a/mintimate

    更多教程：
    Mintimate's Blog:
    https://www.mintimate.cn

    Mintimate's Bilibili:
    https://space.bilibili.com/355567627
_____________________________________________________________${NC}"
}

mkdirNetboot() {
  # 创建netboot目录并进入
  echo -e "${GREEN} 正在创建 netboot 目录并进入 ${NC}"
  mkdir -p /netboot && cd /netboot || exit
}

downloadNetBoot() {
  # 下载 netboot 文件
  echo -e "${GREEN} 正在下载 netboot 文件 ${NC}"
  wget -q "$repo/releases/$ARCH/netboot/$kernel" || exit
  wget -q "$repo/releases/$ARCH/netboot/$initramfs" || exit
}

modifyGrub() {
    # 添加GRUB启动项
    echo -e "${GREEN} 正在添加 GRUB 启动项 ${NC}"
    cat >> /etc/grub.d/40_custom <<EOF
menuentry "Alpine Linux Minimal" {
    search --set=root --file /netboot/$kernel
    linux /netboot/$kernel console=tty0 console=ttyS0,115200 ip=dhcp modloop=$modl alpine_repo=$repo/main/
    initrd /netboot/$initramfs
}
EOF

    # 修改默认启动项
    echo -e "${GREEN} 是否修改默认启动项 ${NC}"
    echo -e "${YELLOW} 输入y后回车=>修改；其他键后回车=>不修改 ${NC}"
    echo -e "${YELLOW} 修改后，grub 默认首选启动替换为 Alpine Linux Minimal ${NC}"
    read -r temp
    if [ "$temp" = "y" ]; then
        echo -e "${GREEN} 修改默认启动项 ${NC}"
        sed -i 's/GRUB_DEFAULT=0/GRUB_DEFAULT="Alpine Linux Minimal"/' /etc/default/grub
    else
        echo -e "${GREEN} 不修改默认启动项 ${NC}"
    fi
}

updateGrub() {
    # 更新 GRUB 配置
    echo -e "${GREEN} 更新 GRUB 配置 ${NC}"
    update-grub
}

bootflow_usage() {
    cat <<'USAGE'
BootFlow | boot2rescue.sh
  bash boot2rescue.sh dd               Paste a direct HTTPS image URL
  bash boot2rescue.sh dd LINK          Auto-detect image type
  bash boot2rescue.sh dd LINK 5G       ISO: reserve 5 GiB temporarily; OS gets the rest
  bash boot2rescue.sh alpine           Add the legacy Alpine entry (edits GRUB)

Whole-disk IMG/RAW/QCOW2/DD and single-disk TAR, optionally gzip/xz/bzip2:
  Stream or unpack directly, verify, ask once, then DD and read back.
Installer ISO:
  Reserve the last 5G by default. Install to the remaining bounded area.
  After test boot, remove the temporary volume and grow eligible ext4 roots.
  Language, destination and confirmation are selected in the installer.

  --target DEVICE     Required if multiple disks are present
  --sha256 HEX        Trusted SHA-256 of the original download (recommended)
  --md5 HEX           Optional ISO transfer check when only legacy MD5 is published
  --format raw|qcow2|iso
                      For URLs without a recognizable suffix
  --boot-size 5G      Temporary ISO drive only. M/G/T mean MiB/GiB/TiB
  --workdir DIR       Use a separate volume instead of reserving cloud disk space
  --keep-free         Leave temporary space unallocated after cleanup
  --dry-run           Display the actual device and allocation without writing
  --memory MiB        Guest memory, otherwise automatic
  --cpus N            Guest vCPUs (default one)
  --zram SIZE         Temporary compressed swap, or off
  --tools MODE        auto, native or apt in an isolated live overlay
                      auto can use signed Ubuntu 26.04 QEMU on older Ubuntu BIOS hosts
  --display MODE      gtk or x86 VGA text via curses
  --firmware MODE     auto, bios or uefi (use a separate volume for UEFI)
  --rebuild-initrd N  Optional trusted guest recovery on ext4 partition N
  --resume DIR        Inspect an idle, still-mounted ISO workspace from this boot
  --retry-installer   With --resume only, explicitly restart a failed installer

Run from a separate Linux rescue console. Back up the entire target first.
An unpinned image cannot be authenticated by a self-computed digest.
USAGE
}

# Dispatch before any downloads, disk access or GRUB changes.
if (( $# == 0 )); then
    if [[ -d /run/initramfs/live ]] && mountpoint -q /run/initramfs/live; then
        set -- dd
    else
        set -- alpine
    fi
fi
case $1 in
    --help|-h|help) bootflow_usage; exit 0 ;;
    --version) printf '%s\n' 'BootFlow boot2rescue.sh / Image API 2'; exit 0 ;;
    alpine)
        (( $# == 1 )) || { bootflow_usage >&2; exit 2; }
        if [[ -d /run/initramfs/live ]] && mountpoint -q /run/initramfs/live; then
            printf '%s\n' 'Already in rescue. Use dd.' >&2
            exit 2
        fi
        check_system
        printMintimate
        mkdirNetboot
        downloadNetBoot
        modifyGrub
        updateGrub
        exit $?
        ;;
    dd) shift ;;
    https://*|/*) ;;
    *) bootflow_usage >&2; exit 2 ;;
esac

# Separate entry from the Alpine setup. Never infer a disk from the first row.
set -Eeuo pipefail
export LC_ALL=C PATH=/usr/sbin:/usr/bin:/sbin:/bin
umask 077
readonly MIB=1048576 GIB=1073741824
TARGET='' IMAGE='' EXPECT='' WORK='' RAM='' ZSIZE=auto BOOT_SIZE=''
RESUME='' KIND='' FORMAT='' ISO_FLAGS=0 RAW_SOURCE='' DRY=0 KEEP=0
TOOLS=auto DISPLAY_MODE=gtk FIRMWARE=auto CPUS=1 REBUILD='' TAIL=0
DEVICE='' STAGE_DEV='' HEAD_DEV='' ZDEV='' STAGE_UUID='' RECLAIM='' PART_UUID=''
JOB='' BOX='' LOG='' PHASE='preflight' SCHEME='' FW_CODE='' FW_VARS=''
RETRY_MEDIA=0 MODERN=0 AUTO_APT=0 ISO_MD5='' FS_KIT=''
TOTAL=0 HEAD=0 STAGE=0 OFFSET=0 DIRTY=0 BOOT_OK=0
die() { printf 'BootFlow: %s\n' "$*" >&2; exit 1; }
say() { printf '\n> %s\n' "$*"; }
same() { [[ -n $1 && $1 == "$2" ]] || die "$3，预期 $2，实际 ${1:-空}"; }
require() { local cmd; for cmd; do command -v "$cmd" >/dev/null || die "缺少命令 $cmd"; done; }
ask() {
    local response
    printf 'Type [%s] to continue, anything else to stop.\n> ' "$1" >/dev/tty
    IFS= read -r response </dev/tty || die '未读取到确认。'
    [[ $response == "$1" ]] || die '已取消。'
}
# Accept only positive decimal quantities. Do not evaluate user input as shell arithmetic.
size_bytes() {
    local n unit
    [[ $1 =~ ^([1-9][0-9]{0,6})([MmGgTt])([iI]?[bB])?$ ]] || die "容量格式应为 512M、64G、1T 等，收到 $1"
    n=${BASH_REMATCH[1]}
    case ${BASH_REMATCH[2]} in
        [mM]) unit=$MIB ;;
        [gG]) unit=$GIB ;;
        [tT]) unit=1099511627776 ;;
    esac
    (( n <= 4503599627370496 / unit )) || die '容量超过支持范围。'
    printf '%s\n' "$(( n * unit ))"
}
parse_input() {
    local key seen=' '
    while (( $# )); do
        key=$1; shift
        case $key in
            --help|-h) bootflow_usage; exit 0 ;;
            --dry-run) DRY=1; continue ;;
            --keep-free) KEEP=1; ISO_FLAGS=1; continue ;;
            --retry-installer) RETRY_MEDIA=1; ISO_FLAGS=1; continue ;;
            https://*|/*)
                [[ -z $IMAGE ]] || die 'Image specified twice.'
                IMAGE=$key; continue ;;
            [0-9]*)
                [[ -z $BOOT_SIZE ]] || die 'Temporary size specified twice.'
                size_bytes "$key" >/dev/null; BOOT_SIZE=$key; ISO_FLAGS=1; continue ;;
            --*) ;;
            *) die 'Expected a direct HTTPS URL, a local file, or an installation drive size such as 5G.' ;;
        esac
        [[ $seen != *" $key "* ]] || die "Duplicate option: $key"
        seen+="$key "
        (( $# )) && [[ -n $1 && $1 != --* ]] || die "Missing value for $key"
        case $key in
            --target) TARGET=$1 ;;
            --resume) RESUME=$1; ISO_FLAGS=1 ;;
            --sha256) EXPECT=$1 ;;
            --md5) ISO_MD5=$1; ISO_FLAGS=1 ;;
            --workdir) WORK=$1 ;;
            --format) FORMAT=$1 ;;
            --image) [[ -z $IMAGE ]] || die 'Image specified twice.'; IMAGE=$1 ;;
            --boot-size) [[ -z $BOOT_SIZE ]] || die 'Temporary size specified twice.'; BOOT_SIZE=$1; ISO_FLAGS=1 ;;
            --cpus) CPUS=$1; ISO_FLAGS=1 ;;
            --memory) RAM=$1; ISO_FLAGS=1 ;;
            --firmware) FIRMWARE=$1; ISO_FLAGS=1 ;;
            --tools) TOOLS=$1; ISO_FLAGS=1 ;;
            --display) DISPLAY_MODE=$1; ISO_FLAGS=1 ;;
            --zram) ZSIZE=$1; ISO_FLAGS=1 ;;
            --rebuild-initrd) REBUILD=$1; ISO_FLAGS=1 ;;
            *) die "Unknown option: $key" ;;
        esac
        shift
    done
}

prompt_line() {
    local line
    [[ -t 0 && -t 1 ]] || die 'An interactive console is required.'
    printf '%s > ' "$2" >/dev/tty
    IFS= read -r line </dev/tty || die 'Input cancelled.'
    printf -v "$1" '%s' "$line"
}
setup_options() {
    local interactive=0
    if (( RETRY_MEDIA )); then
        [[ -n $RESUME && -z $REBUILD ]] || die 'Retry requires --resume without automatic repair.'
    fi
    if [[ -n $RESUME ]]; then
        [[ $RESUME =~ ^/mnt/bootflow\.[A-Za-z0-9]{8}$ && $TARGET == /dev/* &&
           -z $WORK && -z $IMAGE && -n $EXPECT && $TOOLS != native && $ZSIZE == auto ]] ||
            die 'Recovery needs a trusted retained workspace, --target and a matching --sha256.'
        TOOLS=apt
        ZSIZE=off
        IMAGE=$RESUME/root/bootflow/source.iso
    fi
    if [[ -z $IMAGE ]]; then
        interactive=1
        if [[ ${TERM-} == linux ]]; then prompt_line IMAGE 'Image URL (HTTPS)'
        else prompt_line IMAGE '粘贴镜像直链（HTTPS）'; fi
        # Trim padding only for pasted HTTPS URLs, never paths or command-line arguments.
        # A few remote consoles can drop the first keystroke. Do not guess an address.
        local pasted
        pasted=${IMAGE#"${IMAGE%%[! ]*}"}
        pasted=${pasted%"${pasted##*[! ]}"}
        case $pasted in
            https://*) IMAGE=$pasted ;;
            ttps://*) die 'Missing initial h in HTTPS. Check VNC paste with a public example before retrying.' ;;
        esac
    fi
    image_kind "$IMAGE"
    [[ -z $TARGET || $TARGET == /dev/* ]] || die 'Select a whole /dev/... device.'
    [[ -z $EXPECT || $EXPECT =~ ^[a-fA-F0-9]{64}$ ]] || die 'Invalid download SHA-256.'
    [[ -z $ISO_MD5 || $ISO_MD5 =~ ^[a-fA-F0-9]{32}$ ]] || die 'Invalid ISO MD5.'
    if [[ -z $EXPECT ]]; then
        say 'No trusted digest supplied. Verify the image source before continuing.'
        if [[ -n $ISO_MD5 ]];then say 'MD5 only checks transfer errors. Prefer --sha256 with an independent digest.';fi
    fi
    [[ -z $WORK || $WORK == /* ]] || die 'Use an absolute scratch path.'
    if [[ $KIND == raw ]]; then return; fi
    if [[ -z $WORK ]]; then
        TAIL=1
        if (( interactive )) && [[ -z $BOOT_SIZE ]]; then
            if [[ ${TERM-} == linux ]]; then prompt_line BOOT_SIZE 'Temporary installer size [5G]'
            else prompt_line BOOT_SIZE '临时安装盘大小，回车默认 5G'; fi
        fi
        BOOT_SIZE=${BOOT_SIZE:-5G}
        size_bytes "$BOOT_SIZE" >/dev/null
    else
        [[ -z $BOOT_SIZE && $KEEP == 0 ]] || die 'Separate scratch storage uses the full target.'
    fi
    case $TOOLS in auto|native|apt) ;; *) die 'Expected auto, native or apt tools.' ;; esac
    case $FIRMWARE in auto|bios|uefi) ;; *) die 'Unknown firmware.' ;; esac
    case $DISPLAY_MODE in gtk|curses) ;; *) die 'Expected gtk or curses.' ;; esac
    if [[ ! $CPUS =~ ^[1-9][0-9]?$ ]] || (( CPUS > 64 )); then die 'vCPUs: 1..64.'; fi
    if [[ -n $RAM ]]; then
        if [[ ! $RAM =~ ^[1-9][0-9]{2,6}$ ]] || (( RAM < 256 )); then die 'Expected RAM in MiB.'; fi
    fi
    if [[ -n $REBUILD ]]; then
        if [[ ! $REBUILD =~ ^[1-9][0-9]?$ ]] || (( REBUILD > 15 )); then die 'Expected ext4 partition number 1..15.'; fi
    fi
    if (( TAIL )) && [[ $FIRMWARE == uefi ]]; then die 'Use --workdir with UEFI/GPT.'; fi
    if [[ $ZSIZE != off && $ZSIZE != auto ]]; then size_bytes "$ZSIZE" >/dev/null; fi
}

layout() {
    if [[ ! $TOTAL =~ ^[1-9][0-9]{0,15}$ ]] || (( TOTAL > 4503599627370496 || TOTAL % 512 )); then
        die 'Invalid or unsupported drive capacity.'
    fi
    if (( TAIL )); then
        STAGE=$(size_bytes "${BOOT_SIZE:-5G}")
        (( TOTAL % MIB == 0 && TOTAL < 2048*GIB && STAGE >= 128*MIB && STAGE + 512*MIB <= TOTAL )) ||
            die 'The installer and OS must fit on the BIOS/MBR disk. Try a different size or --workdir.'
    else
        STAGE=0
    fi
    HEAD=$((TOTAL-STAGE))
    OFFSET=$HEAD
    geometry
}
geometry() {
    (( HEAD > 0 && HEAD % 512 == 0 && OFFSET == HEAD && OFFSET+STAGE == TOTAL &&
       ((TAIL == 1 && STAGE > 0 && STAGE % MIB == 0) || (TAIL == 0 && STAGE == 0)) )) ||
        die 'Invalid device boundaries.'
}
human_size() {
    if (( $1 % GIB == 0 )); then printf '%sG' "$(($1/GIB))"
    elif (( $1 % MIB == 0 )); then printf '%sM' "$(($1/MIB))"
    else printf '%s bytes' "$1"; fi
}
summary() {
    local total head stage
    total=$(human_size "$TOTAL"); head=$(human_size "$HEAD"); stage=$(human_size "$STAGE")
    if (( TAIL )); then
        if [[ ${TERM-} == linux ]]; then
            printf 'Disk: %s (%s) | Temporary installer: %s | OS: %s\n' "$TARGET" "$total" "$stage" "$head"
        else
            printf '目标硬盘  %s  %s\n临时安装盘  %s\n系统可用空间  %s\n' "$TARGET" "$total" "$stage" "$head"
        fi
        if (( KEEP )); then say 'After setup, leave the temporary range unallocated.'
        else say 'After cleanup, extend only a verified last ext4 root. Otherwise leave it free.'; fi
    else
        printf 'Disk: %s (%s) | Installer on independent storage: %s\n' "$TARGET" "$total" "$WORK"
    fi
    printf 'Firmware: %s | Tools: %s | Guest: %s MiB\n' "$FIRMWARE" "$TOOLS" "$RAM"
}
image_kind() {
    local url=$1 suffix fmt=$FORMAT
    if [[ $fmt == qcow2 ]]; then fmt=raw; fi
    [[ $url == /* || $url =~ ^https://[^/?#[:space:]]+[^[:space:]]*$ ]] || die 'Use an absolute file path or a direct HTTPS URL.'
    [[ $url != *[[:cntrl:]]* ]] || die 'Invalid URL or path.'
    if [[ $url == https://* ]]; then
        suffix=${url%%[?#]*}
        [[ ${suffix#https://} == */* && ${suffix#https://} != *@* ]] || die 'Use a direct HTTPS URL without embedded credentials.'
    else
        suffix=$url
    fi
    suffix=$(printf '%s' "$suffix" | tr '[:upper:]' '[:lower:]')
    case $suffix in
        *.iso) KIND=iso ;;
        *.img|*.raw|*.dd|*.qcow2|*.tar|*.tar.gz|*.tar.xz|*.tar.bz2|*.tgz|*.txz|*.tbz2|\
        *.img.gz|*.img.xz|*.img.bz2|*.raw.gz|*.raw.xz|*.raw.bz2|\
        *.dd.gz|*.dd.xz|*.dd.bz2|*.qcow2.gz|*.qcow2.xz|*.qcow2.bz2) KIND=raw ;;
        *.qcow|*.qcow.*|*.vhd*|*.vmdk|*.zip|*.iso.*|*.zst)
            die 'Unsupported container. Supply a raw/qcow2 disk image or a bootable ISO.' ;;
        *) KIND=${fmt:-auto} ;;
    esac
    [[ $KIND == raw || $KIND == iso ]] || die 'Unknown filename. Specify --format raw, --format qcow2, or --format iso.'
    [[ -z $fmt || $fmt == "$KIND" ]] || die 'File extension and --format disagree.'
    if [[ $KIND == raw && $ISO_FLAGS == 1 ]]; then die 'A disk image defines its own size. Omit the size and ISO-only options.'; fi
}
choose_target() {
    [[ -n $TARGET ]] && return 0
    local dev kind ro rm bytes list
    local -a disks=()
    list=$(lsblk -bdnpr -o NAME,TYPE,RO,RM,SIZE) || die 'Cannot list physical disks.'
    while read -r dev kind ro rm bytes; do
        [[ $dev == /dev/* && $kind == disk && $ro == 0 && $rm == 0 && $bytes =~ ^[1-9][0-9]*$ ]] || continue
        case $dev in /dev/nbd*|/dev/loop*|/dev/zram*|/dev/ram*|/dev/dm-*|/dev/md*|/dev/rbd*|/dev/sr*) continue ;; esac
        disks+=("$dev")
    done <<<"$list"
    if (( ${#disks[@]} != 1 )); then
        lsblk -o NAME,TYPE,SIZE,RO,MOUNTPOINTS >&2
        die 'No unique disk. Inspect the list and specify --target /dev/DEVICE.'
    fi
    TARGET=${disks[0]}
    say "Detected one whole disk: $TARGET. Confirm its identity before any write."
}
# Never infer a target from lsblk order, and never treat a partition or loop as an entire host disk.
device_id() { stat -Lc '%t:%T' "$1"; }
quiet_device() {
    local d=$1 mo dev maj path swap tree kind f back owners
    [[ -b $d ]] || die "设备不存在 $d"
    mo=$(lsblk -arnpo MOUNTPOINTS "$d")
    [[ -z ${mo//[[:space:]]/} ]] || die "Mounted disk or partition: $d"
    swap=$(cat /proc/swaps)
    tree=$(lsblk -arnpo NAME "$d")
    [[ -n $tree ]] || die '磁盘树为空。'
    while IFS= read -r dev; do
        [[ -b $dev ]] || die "设备节点变化 $dev"
        kind=$(lsblk -adnro TYPE "$dev")
        if [[ $dev != "$d" && $kind != part ]]; then die "存在映射层 $dev"; fi
        maj=$(lsblk -adnro MAJ:MIN "$dev")
        [[ $maj =~ ^[0-9]+:[0-9]+$ ]] || die "无法核对 $dev 设备号"
        awk -v id="$maj" '$3==id{exit 1}' /proc/self/mountinfo || die "设备有挂载 $dev"
        awk -v path="$dev" '$1==path{exit 1}' <<<"$swap" || die "Swap in use: $dev"
        path=/sys/dev/block/$maj/holders
        owners=$(ls -A "$path")
        [[ -d $path && -z $owners ]] || die "发现设备占用 $dev"
        # A loop backed by a block device may be absent from its holders list.
        for f in /sys/block/loop*/loop/backing_file; do
            [[ -r $f ]] || continue
            back=$(cat "$f")
            [[ $back == "$dev" || ( -b $back && $back -ef $dev ) ]] || continue
            path=${f%/loop/backing_file};path=/dev/${path##*/}
            [[ $dev == "$TARGET" && ( $path == "$STAGE_DEV" || $path == "$HEAD_DEV" ) ]] ||
                die "Busy: another loop is using $dev."
        done
    done <<<"$tree"
}
disk_guard() {
    geometry
    same "$(device_id "$TARGET")" "$DEVICE" '目标设备号'
    same "$(lsblk -adnro TYPE "$TARGET")" disk '只接受整盘'
    same "$(blockdev --getsize64 "$TARGET")" "$TOTAL" '目标字节数'
    same "$(blockdev --getss "$TARGET")" 512 '当前后端要求 512 字节逻辑扇区'
    same "$(blockdev --getro "$TARGET")" 0 '目标只读'
    quiet_device "$TARGET"
}
loop_guard() {
    local node=$1 offset=$2 bytes=$3 path
    [[ $node =~ ^/dev/loop[0-9]+$ ]] || die '映射节点名称异常。'
    path=/sys/block/${node##*/}/loop
    same "$(cat "$path/backing_file")" "$TARGET" '映射后端'
    same "$(cat "$path/offset")" "$offset" '映射偏移'
    same "$(cat "$path/sizelimit")" "$bytes" '映射限长'
    same "$(blockdev --getsize64 "$node")" "$bytes" '映射容量'
    same "$(blockdev --getro "$node")" 0 '映射只读'
}
workspace_guard() {
    if (( TAIL )); then
        loop_guard "$STAGE_DEV" "$OFFSET" "$STAGE"
        same "$(findmnt -n -o SOURCE -M "$JOB")" "$STAGE_DEV" '临时挂载点'
        same "$(blkid -p -s UUID -o value "$STAGE_DEV")" "$STAGE_UUID" '暂存 UUID'
    else
        same "$(stat -Lc '%d' "$JOB")" "$WORK_ID" '工作区文件系统'
    fi
}
space() {
    local available
    available=$(df --output=avail -B1 "$1" | tail -n 1)
    (( available > $2 )) || die "空间不足，$1 可用 $available 字节。"
}
firmware() {
    ARCH=$(uname -m)
    case $ARCH in
        x86_64) MACHINE=pc; QEMU=qemu-system-x86_64; PACKAGE=qemu-system-x86 ;;
        aarch64)
            # virtio-gpu has no VGA text mode for QEMU's curses front end.
            [[ $DISPLAY_MODE == gtk ]] || die 'ARM64 requires a graphical display (--display gtk).'
            MACHINE=virt; QEMU=qemu-system-aarch64; PACKAGE=qemu-system-arm
            ;;
        *) die "不支持的宿主架构 $ARCH" ;;
    esac
    if [[ $FIRMWARE == auto ]]; then
        if [[ -d /sys/firmware/efi || $ARCH == aarch64 ]]; then FIRMWARE=uefi; else FIRMWARE=bios; fi
    fi
    if [[ $FIRMWARE == bios ]]; then
        [[ $ARCH == x86_64 ]] || die 'ARM64 需要 UEFI。'
        return
    fi
    (( TAIL == 0 )) || die 'UEFI 需要独立工作区。'
    if [[ $ARCH == x86_64 ]]; then
        PACKAGE_FW=ovmf
    else
        PACKAGE_FW=qemu-efi-aarch64
    fi
}
select_pflash() {
    local base=$1 suffix
    if [[ $ARCH == aarch64 ]]; then
        FW_CODE=/usr/share/AAVMF/AAVMF_CODE.fd; FW_VARS=/usr/share/AAVMF/AAVMF_VARS.fd
    else
        for suffix in _4M ''; do
            FW_CODE=/usr/share/OVMF/OVMF_CODE$suffix.fd; FW_VARS=/usr/share/OVMF/OVMF_VARS$suffix.fd
            [[ -s $base$FW_CODE && -s $base$FW_VARS ]] && break
        done
    fi
    [[ -s $base$FW_CODE && -s $base$FW_VARS ]] || die '缺少配对的非安全启动 UEFI 固件。'
}
# This check performs no network, module, swap, mount or block writes.
# Selection and platform checks are shared. The raw route has no QEMU,
# graphical-console, memory, bootloader or partition-number dependency.
check_workspace() {
    local fs
    WORK=$(readlink -f -- "$WORK")
    [[ -d $WORK && -w $WORK && $WORK != *','* && $WORK != *$'\n'* ]] || die 'Invalid scratch directory.'
    fs=$(findmnt -n -o FSTYPE -T "$WORK")
    case $fs in ext4|btrfs|xfs|tmpfs|zfs) ;; *) die 'Use an independent Linux volume or RAM filesystem.' ;; esac
    WORK_ID=$(stat -Lc '%d' "$WORK")
}
check_source() {
    if [[ $IMAGE == /* ]]; then
        IMAGE=$(readlink -f -- "$IMAGE")
        [[ -f $IMAGE && -r $IMAGE && -s $IMAGE ]] || die 'Local file missing or empty.'
        if [[ -n $EXPECT ]]; then
            same "$(digest "$IMAGE")" "$(printf '%s' "$EXPECT" | tr A-F a-f)" 'SHA-256'
        fi
    else
        require curl
    fi
}
check_optical() {
    local signature
    signature=$(dd if="$1" bs=1 skip=32769 count=5 status=none)
    [[ $signature == CD001 ]] || die 'Expected an ISO 9660 installer. Do not write an unknown file.'
}
available_ram() { awk '/^MemAvailable:/{print int($2/1024)}' /proc/meminfo; }
available_zram() {
    awk '$1 ~ /^\/dev\/zram[0-9]+$/ {n+=$3-$4} END{print int(n/1024)}' /proc/swaps
}
# A large installer initramfs needs physical memory even if its ISO fits.
# Never add swap to the physical total. With enough zram keep at least
# 256 MiB for rescue; without it use the more conservative 320 MiB floor.
plan_guest_ram() {
    local mem=$1 compressed=$2 free=$3 base larger
    base=$((mem*4/5))
    if (( base+320 > mem ));then base=$((mem-320));fi
    if (( base > 4096 ));then base=4096;fi
    RAM=$((base/64*64))
    if (( mem >= 1536 && mem < 3072 && compressed >= 512 ));then
        larger=$((mem*7/8))
        if (( larger+256 > mem ));then larger=$((mem-256));fi
        larger=$((larger/64*64))
        if (( larger <= free+compressed/2 && larger > RAM ));then RAM=$larger;fi
    fi
}
check_guest_ram() {
    local mem=$1 swap=${2:-0} free
    (( RAM >= 256 )) || die 'Guest RAM too small.'
    if (( RAM+320 <= mem ));then return;fi
    if (( swap == 0 ));then swap=$(available_zram);fi
    free=$(available_ram)
    (( RAM+256 <= mem && swap >= 512 && RAM <= free+swap/2 )) ||
        die 'Insufficient physical RAM and compressed swap for this guest.'
}
preflight() {
    local root_type mem path bytes planned=0
    same "$(uname -s)" Linux 'Linux rescue required'
    (( EUID == 0 )) || die 'Root required.'
    require blockdev lsblk stat awk findmnt sha256sum losetup df dd grep readlink \
        flock udevadm tail mktemp sync ls blkid tr cat
    root_type=$(findmnt -n -o FSTYPE -T /)
    case $root_type in overlay|tmpfs|ramfs|rootfs|squashfs|iso9660|aufs) ;; *) die 'Boot a separate Linux live/rescue system first.' ;; esac
    choose_target
    TARGET=$(readlink -f -- "$TARGET")
    [[ $TARGET =~ ^/dev/[a-zA-Z0-9_.!+-]+$ && -b $TARGET ]] || die 'Invalid disk.'
    case $TARGET in /dev/nbd*|/dev/loop*|/dev/zram*|/dev/ram*|/dev/dm-*|/dev/md*|/dev/rbd*) die 'Virtual or mapped device refused.';; esac
    TOTAL=$(blockdev --getsize64 "$TARGET"); DEVICE=$(device_id "$TARGET")
    layout
    if [[ -n $RESUME ]]; then load_workspace; fi
    disk_guard
    check_source
    if [[ -n $WORK ]]; then check_workspace; fi
    if [[ $KIND == raw ]]; then
        require python3 unlink rmdir
        python3 -I -S -c 'import bz2, gzip, lzma, tarfile, zlib, sys;sys.exit(sys.version_info < (3, 8))' ||
            die 'Python 3.8+ with standard compression modules is required.'
        lsblk -o NAME,SIZE,TYPE,RO,FSTYPE,MOUNTPOINTS "$TARGET"
        printf 'CHECK OK. Whole-disk image -> %s (%s bytes). No partition sizing or QEMU.\n' "$TARGET" "$TOTAL"
        say 'The full image and its geometry are checked by dd before the write prompt.'
        return
    fi
    if [[ -n $ISO_MD5 ]]; then require md5sum;fi
    require mountpoint mount umount cp mkdir rmdir chmod mv
    if (( TAIL )); then require mkfs.ext4; fi
    firmware
    if [[ $TOOLS == auto ]]; then
        if command -v "$QEMU" >/dev/null && command -v qemu-img >/dev/null &&
           { [[ $DISPLAY_MODE != gtk ]] || { command -v xinit >/dev/null && command -v Xorg >/dev/null; }; }; then
            TOOLS=native
        elif [[ -r /etc/debian_version ]] && command -v apt-get >/dev/null; then
            TOOLS=apt
            AUTO_APT=1
        else
            die 'Install compatible QEMU tools in the live environment first.'
        fi
    fi
    if [[ -n $RESUME && -d $DATA/runtime ]]; then MODERN=1;fi
    if (( AUTO_APT )) && ubuntu_runtime_host auto "$ARCH" "$FIRMWARE" "$DISPLAY_MODE" /etc/os-release; then
        say 'Old Ubuntu QEMU packages use a separate signed Ubuntu 26.04 runtime. Use --tools apt for distro packages only.'
    else
        AUTO_APT=0
    fi
    mem=$(awk '/^MemTotal:/{print int($2/1024)}' /proc/meminfo)
    if [[ $ZSIZE == auto ]]; then
        ZSIZE=off
        if (( mem < 3072 && mem >= 1024 )) && command -v zramctl >/dev/null && command -v modprobe >/dev/null &&
           modprobe -n zram >/dev/null 2>&1 && [[ -z $(zramctl --noheadings --output NAME) ]]; then
            ZSIZE=1G
        fi
    fi
    if [[ $ZSIZE != off ]]; then
        require modprobe zramctl mkswap swapon swapoff
        ZBYTES=$(size_bytes "$ZSIZE")
        (( ZBYTES <= mem*MIB )) || die 'zram cannot exceed physical memory.'
        path=$(zramctl --noheadings --output NAME)
        [[ -z $path ]] || die 'zram already in use.'
        planned=$((ZBYTES/MIB-1))
    elif [[ -n $RESUME ]];then
        planned=$(available_zram)
    fi
    if [[ -z $RAM ]];then plan_guest_ram "$mem" "$planned" "$(available_ram)";fi
    check_guest_ram "$mem" "$planned"
    bytes=0
    if [[ $IMAGE == /* ]]; then
        check_optical "$IMAGE"
        bytes=$(stat -Lc '%s' "$IMAGE")
    elif (( ! DRY )); then
        # Optional HEAD only. Some servers omit the size or disallow HEAD.
        bytes=$(curl -q --globoff --proto '=https' --proto-redir '=https' -sSfIL --connect-timeout 10 --max-time 30 -- "$IMAGE" 2>/dev/null |
            awk 'tolower($1)=="content-length:" {gsub(/\r/,"",$2); n=$2} END{print n}' || :)
        [[ $bytes =~ ^[1-9][0-9]{0,15}$ ]] || bytes=0
    fi
    bytes_for_iso=$bytes
    if [[ $TOOLS == apt ]]; then
        require chroot apt-get unlink
        [[ -r /etc/debian_version ]] || die 'Use native tools outside Debian/Ubuntu.'
        if [[ $WORK == *:* ]]; then die 'Overlay paths cannot contain colons.'; fi
        if mountpoint -q /run/rootfsbase && [[ -x /run/rootfsbase/usr/bin/apt-get ]]; then
            LOWER=/run/rootfsbase
        else
            LOWER=/
        fi
    else
        require "$QEMU" qemu-img
        if [[ $DISPLAY_MODE == gtk ]]; then require xinit Xorg; fi
        if [[ $FIRMWARE == uefi ]]; then select_pflash ''; fi
    fi
    if [[ -n $REBUILD ]]; then require chroot e2fsck debugfs; fi
    lsblk -o NAME,SIZE,TYPE,RO,FSTYPE,MOUNTPOINTS "$TARGET"
    summary
    local reserve=$((128*MIB))
    if [[ $TOOLS == apt ]]; then reserve=$((1024*MIB)); fi
    if (( TAIL )); then
        (( STAGE > bytes+reserve )) || die 'Not enough room for media and tools. Increase temporary size.'
    else
        space "$WORK" "$((bytes+reserve))"
    fi
    if [[ $ZSIZE != off ]]; then say "Temporary compressed swap on this rescue host: $ZSIZE"; fi
    say 'Inspect the disk, size and recovery options above. Preflight is read-only.'
}

confirm() {
    local id
    id=$(lsblk -adnro MAJ:MIN "$TARGET")
    say "Target $TARGET ($id). Cancel will not undo previous writes."
    ask "$1 ${TARGET##*/} $id"
}
finish_report() {
    local rc=$?
    if (( rc != 0 )); then
        printf '\nBootFlow stopped at %s.\n' "$PHASE" >&2
        if (( DIRTY )); then
            printf '%s\n' 'Disk may have changed. Do not rerun. Confirm I/O has stopped before restoring.' >&2
        fi
        if [[ -n $JOB || -n $ZDEV ]]; then
            printf 'Retained: work=%s  installer=%s  OS=%s  zram=%s\n' \
                "$JOB" "$STAGE_DEV" "$HEAD_DEV" "$ZDEV" >&2
        fi
    fi
}
# --tools apt installs packages in a copy, never in the OS being replaced.
bind_into() {
    local dir=$1 part
    shift
    for part; do
        [[ -d /$part && ! -L $dir/$part ]] || die "挂载源或目标异常 $part"
        mkdir -p "$dir/$part"
        same "$(readlink -f "$dir/$part")" "$dir/$part" '挂载目录'
        mount --bind "/$part" "$dir/$part"
        mount --make-private "$dir/$part"
        mountpoint -q "$dir/$part"
    done
}
tool() {
    if [[ -n $BOX ]]; then
        chroot "$BOX" env HOME=/root TMPDIR=/tmp "$@"
    else
        TMPDIR="$DATA" "$@"
    fi
}
# Older Ubuntu rescue systems ship a TCG version that can fail while a recent
# guest kernel is running. Keep Xorg on the rescue release. A newer emulator
# and its libraries live together in a disposable directory. Never add a key,
# register a new source on the host, or run foreign maintainer scripts.
ubuntu_runtime_host() {
    [[ $1 == auto && $2 == x86_64 && $3 == bios && $4 == gtk && -r $5 ]] || return 1
    grep -Eq '^ID="?ubuntu"?$' "$5"
}
ubuntu_runtime_for() {
    local major
    ubuntu_runtime_host "$@" || return 1
    major=${6#*:};major=${major%%.*}
    [[ $major =~ ^[0-9]{1,2}$ ]] && (( 10#$major < 8 ))
}
ubuntu_extract() {
    local r=$1
    shift
    local temp opt pool src f url key=/usr/share/keyrings/ubuntu-archive-keyring.gpg
    local -a packages apt_flags
    [[ -s $BOX$key && -d $DATA && ! -e $r && ! -L $r ]] || die 'Ubuntu toolbox is missing its archive keyring.'
    # Keep the host mirror only for a plain, credential-free Ubuntu archive.
    url=https://archive.ubuntu.com/ubuntu
    if [[ -r $BOX/etc/apt/sources.list ]]; then
        src=$(awk '$1=="deb" && $3 ~ /^[a-z]+$/ && $2 ~ /^https?:\/\/[a-zA-Z0-9.-]+\/ubuntu\/?$/ {print $2;exit}' "$BOX/etc/apt/sources.list")
        if [[ -n $src ]]; then url="https://${src#*://}";url=${url%/};fi
    fi
    temp=$(tool mktemp -d /tmp/bfapt.XXXXXXXX)
    [[ $temp =~ ^/tmp/bfapt\.[[:alnum:]]{8}$ ]] || die 'Unexpected package directory.'
    pool=$BOX$temp
    same "$(readlink -f "$pool")" "$pool" 'Temporary package directory'
    mkdir -m 0755 "$pool/lists" "$pool/cache" "$pool/cache/archives"
    chmod 0711 "$pool"
    : >"$pool/empty"
    for opt in resolute resolute-updates resolute-security; do
        printf 'deb [signed-by=%s] %s %s main\n' "$key" "$url" "$opt"
    done >"$pool/ubuntu.list"
    apt_flags=(-o "Dir::Etc::sourcelist=$temp/ubuntu.list" -o Dir::Etc::sourceparts=-
        -o "Dir::State::lists=$temp/lists" -o "Dir::State::status=$temp/empty"
        -o "Dir::Cache=$temp/cache" -o Acquire::Languages=none -o APT::Update::Error-Mode=any
        -o Acquire::AllowInsecureRepositories=false -o APT::Get::AllowUnauthenticated=false)
    say "Preparing isolated Ubuntu 26.04 packages for $1 from $url."
    tool apt-get "${apt_flags[@]}" update >>"$LOG/apt.log" 2>&1
    tool apt-get "${apt_flags[@]}" --download-only --no-install-recommends -y install \
        "$@" >>"$LOG/apt.log" 2>&1
    mkdir "$r"
    packages=("$pool"/cache/archives/*.deb)
    for f in "${packages[@]}"; do
        [[ -f $f && ! -L $f ]] || die 'Missing verified runtime package.'
        case ${f##*/} in libllvm*|mesa-libgallium*) continue ;; esac
        dpkg-deb -x "$f" "$r"
    done
    tool apt-get "${apt_flags[@]}" clean >>"$LOG/apt.log" 2>&1
}
prepare_runtime() {
    local r=$DATA/runtime
    ubuntu_extract "$r" qemu-system-x86 qemu-system-gui seabios libslirp0
    runtime_verify
    mkdir -p "$r/bootflow"
    : >"$r/bootflow/source.iso"
}
runtime_verify() {
    local root=$DATA/runtime
    same "$(readlink -f "$root")" "$root" 'Ubuntu runtime'
    [[ -x $root/usr/bin/qemu-system-x86_64 && -s $root/usr/share/seabios/bios-256k.bin ]] ||
        die 'Cannot use the extracted emulator.'
    chroot "$root" /usr/bin/qemu-system-x86_64 --version
    chroot "$root" /usr/bin/qemu-system-x86_64 -display help | grep -Fx sdl >/dev/null ||
        die 'SDL display support missing.'
}
runtime_mount() {
    local root=$DATA/runtime m
    runtime_verify
    for m in dev proc sys tmp; do
        same "$(readlink -f "$root/$m")" "$root/$m" 'Runtime directory'
        ! mountpoint -q "$root/$m" || die 'Unexpected existing runtime mount.'
        mount --bind "$BOX/$m" "$root/$m"
        mount --make-private "$root/$m"
    done
    if [[ $1 == install ]]; then
        m=$root/bootflow/source.iso
        same "$(readlink -f "$m")" "$m" 'Runtime media path'
        [[ -f $m && ! -s $m ]] || die 'Unexpected runtime media.'
        mount --bind "$DATA/source.iso" "$m"
        mount -o remount,bind,ro "$m"
        [[ $m -ef $DATA/source.iso ]] || die 'Unexpected runtime ISO.'
    fi
}
runtime_unmount() {
    local m root=$DATA/runtime
    if [[ $1 == install ]]; then umount "$root/bootflow/source.iso";fi
    for m in tmp sys proc dev; do umount "$root/$m"; done
}

prepare_tools() {
    local packages=("$PACKAGE" qemu-utils)
    if [[ $TOOLS == apt ]]; then
        BOX=$JOB/root; mkdir "$BOX"

        # Reuse the live filesystem read-only. Only the package delta consumes
        # installer space. This avoids making a multi-gigabyte root copy.
        # The overlay root inherits the upper directory's mode. The outer
        # workspace stays private, while the inner root must allow _apt traversal.
        mkdir -m 0755 "$JOB/upper"
        mkdir -m 0700 "$JOB/overlay-work"
        mount -t overlay overlay -o "lowerdir=$LOWER,upperdir=$JOB/upper,workdir=$JOB/overlay-work" "$BOX"
        same "$(findmnt -n -o FSTYPE -M "$BOX")" overlay 'QEMU toolbox'
        mkdir -p "$BOX/run/lock" "$BOX/var/log/apt" "$BOX/root" "$BOX/tmp" "$BOX/run/udev"
        chmod 1777 "$BOX/tmp"
        if [[ -L $BOX/etc/resolv.conf ]]; then unlink "$BOX/etc/resolv.conf"; fi
        # Keep the dereferenced resolver mode. With umask 077 a new 0600 copy breaks _apt.
        cp -Lp /etc/resolv.conf "$BOX/etc/resolv.conf"
        if grep -q '^_apt:' "$BOX/etc/passwd"; then
            chroot --userspec=_apt "$BOX" test -x /usr/bin/apt-get ||
                die 'Package download account cannot enter the temporary root.'
        fi
        bind_into "$BOX" dev dev/pts dev/shm proc sys run/udev
        [[ ! -L $BOX/usr/sbin/policy-rc.d ]] || die '副本拒绝符号链接。'
        printf '#!/bin/sh\nexit 101\n' >"$BOX/usr/sbin/policy-rc.d"
        chmod 755 "$BOX/usr/sbin/policy-rc.d"
        say "Preparing tools. Follow progress on another console: tail -f $LOG/apt.log"
        tool apt-get -o Acquire::Languages=none -o APT::Update::Error-Mode=any update >"$LOG/apt.log" 2>&1
        if (( AUTO_APT )); then
            local candidate
            candidate=$(tool apt-cache -o Dir::Cache::pkgcache= -o Dir::Cache::srcpkgcache= policy "$PACKAGE" |
                awk '/Candidate:/{print $2}')
            if ubuntu_runtime_for auto "$ARCH" "$FIRMWARE" "$DISPLAY_MODE" "$BOX/etc/os-release" "$candidate"; then
                require dpkg-deb
                MODERN=1
            fi
        fi
        if [[ $DISPLAY_MODE == gtk ]]; then
            if (( MODERN )); then packages=();else packages+=(qemu-system-gui);fi
            packages+=(xserver-xorg-core xserver-xorg-input-libinput \
                xserver-xorg-video-fbdev xinit xauth xfonts-base xterm x11-xserver-utils)
        fi
        if [[ $FIRMWARE == uefi ]]; then packages+=("$PACKAGE_FW"); fi
        tool env DEBIAN_FRONTEND=noninteractive apt-get -o Acquire::Languages=none -y --no-install-recommends \
            install "${packages[@]}" >>"$LOG/apt.log" 2>&1
        tool apt-get clean
        INNER=/bootflow
    else
        INNER=$JOB/bootflow
    fi
    DATA=$BOX$INNER
    mkdir -m 700 "$DATA"
    if (( MODERN )); then
        prepare_runtime
        QEMU_BIN=/usr/bin/qemu-system-x86_64
        return
    fi
    if [[ $FIRMWARE == uefi ]]; then select_pflash "$BOX"; fi
    QEMU_BIN=$(tool sh -c 'command -v "$1"' sh "$QEMU")
    [[ $QEMU_BIN == /* ]] || die '未找到 QEMU 可执行文件。'
}
# Fetch a staged installer, never a raw disk stream. Only combine byte
# ranges when the caller supplied a trusted SHA-256 for the *whole* file.
fetch_installer_iso() {
    local limit=$1 dest=$DATA/source.iso n code size prev status
    local -a transfer=(--output "$dest")
    [[ ! -e $dest && ! -L $dest ]] || die 'Unexpected installer file.'
    for n in 1 2 3; do
        workspace_guard
        if status=$(
            # Old curl versions check only the announced Content-Length.
            # Also bound writes on chunked/partial responses, in this process only.
            set +o posix
            prev=$(ulimit -Sf) || exit 1
            if [[ $prev == unlimited ]] || (( prev > limit / 1024 )); then
                ulimit -Sf "$((limit/1024))" || exit 1
            fi
            # Handle retries here. Some curl builds mask a short read with --retry.
            curl -q --globoff --proto '=https' --proto-redir '=https' --fail --location --write-out '%{http_code}' \
                --connect-timeout 30 --speed-limit 1 --speed-time 120 \
                --max-filesize "$limit" "${transfer[@]}" -- "$IMAGE"
        ); then
            if (( ${#transfer[@]} > 2 )); then
                [[ $status == 206 ]] || die 'Expected a partial HTTPS response.'
            else
                [[ $status == 200 ]] || die 'Expected a full HTTPS response.'
            fi
            [[ -f $dest && ! -L $dest && -s $dest ]] || die 'Empty installer download.'
            return 0
        else
            code=$?
        fi
        (( n < 3 )) || return "$code"
        case $code in
            18|28|52|55|56|92) ;;  # Partial file, timeout or interrupted transfer.
            22) case $status in
                    408|500|502|503|504) ;;
                    416) (( ${#transfer[@]} > 2 )) || return "$code"; code=33 ;;
                    *) return "$code" ;;
                esac ;;
            33) (( ${#transfer[@]} > 2 )) || return "$code" ;;  # Server refused a range.
            *) return "$code" ;;    # e.g. invalid TLS, HTTP error or full disk.
        esac
        workspace_guard
        transfer=(--output "$dest")
        size=0
        if [[ -e $dest || -L $dest ]]; then
            [[ -f $dest && ! -L $dest && -O $dest && $(stat -Lc %h -- "$dest") == 1 ]] ||
                die 'Unsafe installer file after interrupted transfer.'
            size=$(stat -Lc %s -- "$dest")
            (( size < limit )) || return "$code"
        fi
        if [[ -n $EXPECT ]] && (( size > 0 && code != 33 )); then
            transfer+=(--continue-at -)
            say "ISO transfer interrupted. Continuing at byte $size; the full SHA-256 must match."
        else
            if (( size > 0 )); then : >"$dest"; fi
            say 'ISO transfer interrupted. Downloading the ISO again from byte zero.'
        fi
        sleep "$n"
    done
}

prepare_job() {
    PHASE='scratch'
    if [[ $ZSIZE != off ]]; then
        modprobe zram num_devices=1
        ZDEV=$(zramctl --find --size "$ZBYTES")
        [[ $ZDEV =~ ^/dev/zram[0-9]+$ ]] || die 'zram 节点错误。'
        same "$(blockdev --getsize64 "$ZDEV")" "$ZBYTES" 'zram 大小'
        mkswap "$ZDEV" >/dev/null; swapon "$ZDEV"
        # Recheck the actual swap after activation and before any target write.
        check_guest_ram "$(awk '/^MemTotal:/{print int($2/1024)}' /proc/meminfo)"
    fi
    disk_guard
    if (( TAIL )); then
        JOB=$(mktemp -d /mnt/bootflow.XXXXXXXX)
        STAGE_DEV=$(losetup --find --show --offset "$OFFSET" --sizelimit "$STAGE" "$TARGET")
        loop_guard "$STAGE_DEV" "$OFFSET" "$STAGE"
        quiet_device "$STAGE_DEV"; disk_guard
        DIRTY=1
        mkfs.ext4 -q -m 0 -E nodiscard -L BOOTFLOW "$STAGE_DEV"
        STAGE_UUID=$(blkid -p -s UUID -o value "$STAGE_DEV")
        mount -t ext4 "$STAGE_DEV" "$JOB"
        workspace_guard
        chmod 700 "$JOB"
    else
        JOB=$(mktemp -d "$WORK/bootflow.XXXXXXXX")
    fi
    workspace_guard
    LOG=$JOB/log; mkdir "$LOG"
    say "Workspace $JOB. Logs: $LOG"
    PHASE='tools'
    prepare_tools
    PHASE='ISO'
    local limit
    limit=$(df --output=avail -B1 "$JOB" | tail -n 1)
    limit=$((limit-128*MIB))
    (( limit > 0 && bytes_for_iso <= limit )) || die 'Installer volume too small.'
    if [[ $IMAGE == /* ]]; then
        cp -- "$IMAGE" "$DATA/source.iso"
    else
        fetch_installer_iso "$limit"
    fi
    if [[ -n $EXPECT ]]; then
        printf '%s  %s\n' "$EXPECT" "$DATA/source.iso" | sha256sum -c -
    else
        sha256sum "$DATA/source.iso"
    fi
    if [[ -n $ISO_MD5 ]]; then
        printf '%s  %s\n' "$ISO_MD5" "$DATA/source.iso" | md5sum -c -
    fi
    check_optical "$DATA/source.iso"
    workspace_guard

    space "$JOB" "$((64*MIB))"
    df -h "$JOB"
}

# The VM receives only a checked size-limited block device. It never opens the
# parent disk or the installer area as a writable guest drive.
guest() {
    local phase=$1 drive loader g logfile=$LOG/$1.log
    local -a cmd
    local cpu=max
    if [[ $ARCH == x86_64 ]]; then cpu=max,la57=off; fi
    head_guard
    cmd=("$QEMU_BIN" -machine "$MACHINE" -cpu "$cpu" -accel "tcg,tb-size=48" -smp "$CPUS" -m "$RAM" \
         -no-reboot -nic "user,model=virtio-net-pci,restrict=on")
    if [[ $ARCH == aarch64 ]]; then
        cmd+=(-device virtio-gpu-pci -device qemu-xhci -device usb-kbd -device usb-tablet)
    else
        cmd+=(-vga std -device "usb-ehci,id=usb" -device "usb-tablet,bus=usb.0")
    fi
    if [[ $FIRMWARE == uefi ]]; then
        cp "$BOX$FW_VARS" "$DATA/$phase-vars.fd"
        cmd+=(-drive "if=pflash,format=raw,readonly=on,file=$FW_CODE" \
              -drive "if=pflash,format=raw,file=$INNER/$phase-vars.fd")
    fi
    if [[ $phase == install ]]; then
        loader=$INNER/source.iso
        drive="file=$HEAD_DEV,format=raw,if=virtio,cache=none,discard=ignore"
        if [[ $ARCH == aarch64 ]]; then
            cmd+=(-device "virtio-scsi-pci,id=scsi" -drive "id=cd0,media=cdrom,readonly=on,if=none,file=$loader" \
                  -device "scsi-cd,drive=cd0,bootindex=1")
        else
            cmd+=(-boot d -cdrom "$loader")
        fi
    elif [[ $phase == test ]]; then
        drive="file=$HEAD_DEV,format=raw,if=virtio,snapshot=on"
        cmd+=(-boot c)
    else
        die '未知启动阶段。'
    fi
    cmd+=(-drive "$drive")
    if [[ $DISPLAY_MODE == gtk ]]; then
        g=$(tool sh -c 'command -v Xorg')
        [[ $g == /* ]] || die '缺少 Xorg。'
        local backend=gtk status=0
        if (( MODERN )); then
            runtime_mount "$phase"
            cmd=(/usr/sbin/chroot /bootflow/runtime "${cmd[@]}")
            backend=sdl
        fi
        tool xinit "${cmd[@]}" -display "$backend,gl=off" -full-screen -- "$g" :1 "vt$VT" \
            -keeptty -nolisten tcp >"$logfile" 2>&1 || status=$?
        if (( MODERN )); then runtime_unmount "$phase";fi
        (( status == 0 )) || die "X exited with status $status. See $logfile."
    else
        tool "${cmd[@]}" -display curses 2>"$logfile"
    fi
    sync
}


detect_kernel() {
    local root=$1 f version found=''
    for f in "$root"/boot/vmlinuz-*; do
        [[ -s $f && -f $f && ! -L $f ]] || continue
        version=${f##*/vmlinuz-}
        [[ $version =~ ^[0-9][0-9A-Za-z._+-]+$ && -d $root/lib/modules/$version ]] || continue
        [[ -z $found ]] || die '检测到多个内核，停止自动修复。'
        found=$version
    done
    [[ -n $found ]] || die '没有找到能与内核模块匹配的已安装内核。'
    printf '%s\n' "$found"
}
# Never guess a kernel or root partition. If an interrupted installer has not
# created /var/tmp, give only these two initramfs-tools processes a private TMPDIR.
build_initrd() {
    local root=$1 kernel=$2 tmp target
    tmp=$(mktemp -d "$root/.bootflow.XXXXXXXX")
    target="/${tmp##*/}"
    chroot "$root" env TMPDIR="$target" mkinitramfs -o "/boot/initrd.img-$kernel.bootflow-new" "$kernel" >"$LOG/build.log" 2>&1
    chroot "$root" env TMPDIR="$target" lsinitramfs "/boot/initrd.img-$kernel.bootflow-new" >"$LOG/modules.lst"
    rmdir "$tmp"
}
# A live system can mount a newer ext4 volume yet be unable to check or
# grow it. Probe in read-only mode while the installer is still available.
# Keep the selected tools in RAM so removal of the installer is safe.
fs_tool() {
    if [[ -z ${FS_KIT:-} ]]; then "$@";return;fi
    local lib=$FS_KIT/root/usr/lib/x86_64-linux-gnu
    "$lib/ld-linux-x86-64.so.2" --library-path "$lib" "$FS_KIT/root/usr/sbin/$1" "${@:2}"
}
choose_fs_tools() {
    local dev=$1 flags cmd
    [[ -z $FS_KIT ]] && (( MODERN || AUTO_APT )) || return 0
    flags=$(dumpe2fs -h "$dev" 2>/dev/null | awk '/^Filesystem features:/{print}') || flags=unknown
    if [[ $flags != unknown && $flags != *FEATURE_* ]]; then return 0;fi
    ubuntu_runtime_host auto "$ARCH" "$FIRMWARE" "$DISPLAY_MODE" /etc/os-release || return 0
    require dpkg-deb apt-get find
    [[ $(findmnt -nro FSTYPE -T /run) == tmpfs ]] || die 'No separate RAM area for ext4 tools.'
    space /run "$((64*MIB))"
    FS_KIT=$(mktemp -d /run/bootflow-e2.XXXXXXXX)
    ubuntu_extract "$FS_KIT/root" e2fsprogs
    for cmd in debugfs dumpe2fs e2fsck resize2fs;do
        [[ -x $FS_KIT/root/usr/sbin/$cmd ]] || die "Missing ext4 tool $cmd"
    done
    fs_tool e2fsck -V
}
verify_fs_tools() {
    local dev=$1
    fs_tool e2fsck -fn "$dev" || die 'Read-only ext4 check failed. Installer retained. Do not grow.'
    fs_tool resize2fs -P "$dev" >/dev/null || die 'Cannot preflight resize2fs. Installer retained.'
}
release_fs_tools() {
    [[ -n $FS_KIT ]] || return 0
    [[ $FS_KIT =~ ^/run/bootflow-e2\.[A-Za-z0-9]{8}$ && -O $FS_KIT && ! -L $FS_KIT ]] ||
        die 'Invalid filesystem toolbox path.'
    find "$FS_KIT" -xdev -depth -delete
    FS_KIT=''
}
root_uuid() {
    local dev=$1 uuid
    [[ -b $dev && $(blkid -p -s TYPE -o value "$dev") == ext4 ]] || return 1
    uuid=$(blkid -p -s UUID -o value "$dev") || return 1
    [[ $uuid =~ ^[a-fA-F0-9-]{36}$ ]] || return 1
    fs_tool debugfs -R 'cat /etc/fstab' "$dev" 2>/dev/null |
       awk -v id="UUID=$uuid" '$1 !~ /^#/ && $2=="/" {n++; if($1==id && $3=="ext4") ok=1} END{exit !(n==1 && ok)}' ||
       return 1
    printf '%s\n' "$uuid"
}
check_ext4() {
    local status=0
    fs_tool e2fsck -pf "$1" || status=$?
    (( status < 2 )) || die "e2fsck stopped: $status"
    fs_tool e2fsck -fn "$1"
}
repair_initrd() {
    local p=${HEAD_DEV}p$REBUILD root=$JOB/guest kernel uuid cfg old module file setting
    require chroot debugfs tr e2fsck
    head_guard
    [[ -b $p ]] || die 'The selected root partition does not exist.'
    same "$(lsblk -adnro PKNAME "$p")" "${HEAD_DEV##*/}" 'Parent device'
    same "$(blkid -p -s TYPE -o value "$p")" ext4 'Expected ext4 root'
    choose_fs_tools "$p"
    uuid=$(probe_repair_root "$p") || die 'Expected one ext4 root using its UUID in /etc/fstab.'
    say "Guest recovery modifies only the installation on $p. Its tools will run as root."
    ask 'TRUST GUEST'
    head_guard
    check_ext4 "$p"
    same "$(root_uuid "$p")" "$uuid" 'Root identity after journal recovery'
    mkdir "$root"
    mount -t ext4 "$p" "$root"
    same "$(findmnt -n -o SOURCE -M "$root")" "$p" 'Guest mount'
    for file in boot boot/grub etc dev proc sys; do
        same "$(readlink -f "$root/$file")" "$root/$file" '修复路径'
    done
    kernel=$(detect_kernel "$root")
    uuid=$(blkid -p -s UUID -o value "$p")
    [[ $uuid =~ ^[0-9a-fA-F-]{36}$ ]] || die '根分区 UUID 格式错误。'
    cfg=$root/boot/grub/grub.cfg
    old=$root/boot/initrd.img-$kernel
    for file in "$cfg" "$old" "$root/boot/config-$kernel" "$root/etc/fstab"; do
        [[ -s $file && ! -L $file ]] || die "缺少常规文件 $file"
    done
    awk -v id="UUID=$uuid" '$1==id && $2=="/" && $3=="ext4"{ok=1} END{exit !ok}' \
        "$root/etc/fstab" || die 'fstab 未指向指定根分区。'
    awk -v k="/boot/vmlinuz-$kernel" -v id="root=UUID=$uuid" \
        '$1=="linux" && $2==k {for(i=3;i<=NF;i++) if($i==id) ok=1} END{exit !ok}' \
        "$cfg" || die 'GRUB 内核与根 UUID 无法核对。'
    grep -Fq "/boot/initrd.img-$kernel" "$cfg" || die 'GRUB 未引用目标启动镜像。'
    for file in "$old.bootflow-stock" "$old.bootflow-new"; do
        [[ ! -e $file && ! -L $file ]] || die '修复文件已存在。'
    done
    bind_into "$root" dev proc sys
    chroot "$root" grub-script-check /boot/grub/grub.cfg
    build_initrd "$root" "$kernel"
    for module in virtio_pci virtio_blk ext4; do
        setting=$(printf '%s' "$module" | tr '[:lower:]' '[:upper:]')
        if grep -Fqx "CONFIG_$setting=y" "$root/boot/config-$kernel"; then continue; fi
        if [[ $module == ext4 ]] && grep -Fqx 'CONFIG_EXT4_FS=y' "$root/boot/config-$kernel"; then continue; fi
        grep -F "lib/modules/$kernel/" "$LOG/modules.lst" | grep -E "/$module\\.ko(\\.(xz|zst|gz))?$" ||
            die "未找到内建驱动或模块 $module"
    done
    same "$(findmnt -n -o SOURCE -M "$root")" "$p" '启动镜像目标'
    mv "$old" "$old.bootflow-stock"
    mv "$old.bootflow-new" "$old"
    sync
    umount -R "$root"
    fs_tool e2fsck -fn "$p"

    rmdir "$root"
    say 'Rebuilt the selected kernel initrd and verified its storage drivers.'
}
digest() {
    local line
    line=$(sha256sum -- "$1") || return 1
    [[ ${line%% *} =~ ^[a-f0-9]{64}$ ]] || return 1
    printf '%s\n' "${line%% *}"
}
detach_loop() {
    local node=$1
    losetup -d "$node"
    udevadm settle
    [[ ! -e /sys/block/${node##*/}/loop/backing_file ]] || die "映射未释放 $node"
}
# Restrict automatic growth to a primary, final Linux partition which ended
# at the old disk boundary. Refuse extended tables, gaps and mixed layouts.
last_extent() {
    python3 -I -S -c '
import json,sys,re
t=json.load(sys.stdin)["partitiontable"]
parent,limit=sys.argv[1],int(sys.argv[2])//512
def need(v):
    if not v: sys.exit(1)
need(t.get("label")=="dos" and t.get("unit")=="sectors" and t.get("device")==parent)
need(t.get("sectorsize",512)==512)
parts=sorted(t["partitions"],key=lambda d:d["start"])
need(0<len(parts)<=4)
end=0
for p in parts:
    need(int(p["type"],16) not in (5,15,0x85,0xee))
    need(p["start"]>=end and p["start"]>0 and p["size"]>0)
    end=p["start"]+p["size"]
p=parts[-1]
suffix=p["node"][len(parent):]
need(p["node"].startswith(parent) and re.fullmatch(r"p?[1-4]",suffix))
need(0<=limit-end<=2048 and int(p["type"],16)==0x83)
print(p["node"],suffix[-1],p["start"],p["size"])
' "$1" "$2"
}
select_growth() {
    local line part n start length uuid cmd
    RECLAIM=''; PART_UUID=''
    (( TAIL == 1 && KEEP == 0 )) || return 0
    for cmd in sfdisk python3 debugfs e2fsck resize2fs dumpe2fs; do
        command -v "$cmd" >/dev/null || { say "No $cmd. Leave trailing space free.";return 0; }
    done
    line=$(sfdisk --json "$HEAD_DEV" | last_extent "$HEAD_DEV" "$HEAD") || return 0
    read -r part n start length <<<"$line"
    [[ $part == "${HEAD_DEV}p$n" && -b $part ]] || return 0
    [[ $(blkid -p -s TYPE -o value "$part") == ext4 ]] || return 0
    choose_fs_tools "$part"
    uuid=$(root_uuid "$part") || return 0
    same "$(lsblk -adnro PKNAME "$part")" "${HEAD_DEV##*/}" 'Ext4 parent'
    verify_fs_tools "$part"
    RECLAIM=$n; PART_UUID=$uuid; PART_START=$start; PART_SIZE=$length
    say "Verified ext4 root partition $n. Eligible for automatic growth."
}
verify_growth_table() {
    python3 -I -S - "$1" "$2" "$3" "$4" "$5" <<'PY'
import json,sys
a,b,dev,start,length=sys.argv[1:]
def read(f):
    with open(f) as h:return json.load(h)["partitiontable"]
old,new=read(a),read(b)
selected=[p for p in old["partitions"] if p["node"]==dev]
if len(selected)!=1 or selected[0]["start"]!=int(start):sys.exit("Root start changed")
selected[0]["size"]=int(length)
if old!=new:sys.exit("Unexpected partition table change")
PY
}
grow_root() {
    local line p n start length target_length save blocks blocksize mbr
    if [[ -z $RECLAIM ]]; then
        say 'No compatible last ext4 root selected. Trailing space left unallocated.'
        return
    fi
    PHASE=grow
    disk_guard
    save=$(mktemp -d /run/bootflow-table.XXXXXXXX)
    sfdisk --json "$TARGET" >"$save/before.json"
    line=$(last_extent "$TARGET" "$HEAD" <"$save/before.json")
    read -r p n start length <<<"$line"
    [[ $p == "$TARGET$n" || $p == "${TARGET}p$n" ]] || die 'Unexpected partition node.'
    same "$n" "$RECLAIM" 'Partition number'
    same "$start" "$PART_START" 'Partition start'
    same "$length" "$PART_SIZE" 'Partition size'
    same "$(lsblk -adnro PKNAME "$p")" "${TARGET##*/}" 'Physical parent'
    same "$(root_uuid "$p")" "$PART_UUID" 'Root filesystem identity'
    same "$(blockdev --getsize64 "$p")" "$((length*512))" 'Original partition length'
    target_length=$((TOTAL/512-start))
    (( target_length > length && target_length-length >= STAGE/512 )) || die 'No extension available.'
    mbr=$(dd if="$TARGET" bs=446 count=1 status=none | sha256sum)
    sfdisk --dump "$TARGET" >"$save/table.sfdisk"
    say "Saved table: $save. Checking unmounted $p."
    check_ext4 "$p"
    local args=(--wipe never --wipe-partitions never -N "$n" "$TARGET")
    printf 'start=%s, size=%s\n' "$start" "$target_length" | sfdisk --no-act "${args[@]}" >"$save/preview.log"
    disk_guard
    same "$(root_uuid "$p")" "$PART_UUID" 'Root identity before growth'
    printf 'start=%s, size=%s\n' "$start" "$target_length" | sfdisk "${args[@]}" >"$save/update.log"
    sync
    udevadm settle
    disk_guard
    sfdisk --json "$TARGET" >"$save/after.json"
    verify_growth_table "$save/before.json" "$save/after.json" "$p" "$start" "$target_length"
    same "$(dd if="$TARGET" bs=446 count=1 status=none | sha256sum)" "$mbr" 'Boot code'
    same "$(blockdev --getsize64 "$p")" "$((target_length*512))" 'New partition length'
    same "$(root_uuid "$p")" "$PART_UUID" 'Root identity before resize'
    fs_tool resize2fs "$p"
    sync
    fs_tool e2fsck -fn "$p"
    same "$(root_uuid "$p")" "$PART_UUID" 'Root after resize'
    blocks=$(fs_tool dumpe2fs -h "$p" 2>/dev/null | awk '/^Block count:/{print $3}')
    blocksize=$(fs_tool dumpe2fs -h "$p" 2>/dev/null | awk '/^Block size:/{print $3}')
    [[ $blocks =~ ^[1-9][0-9]*$ && $blocksize =~ ^[1-9][0-9]*$ ]] || die 'Invalid ext4 geometry.'
    (( blocks==target_length*512/blocksize )) || die 'Filesystem did not fill its partition.'
    say "GROWN: $p, $(( (target_length-length)*512/MIB )) MiB returned to the OS. Verified ext4."
    if (( (target_length-length)*512 > STAGE )); then
        say "Includes $(( (target_length-length)*512-STAGE )) previously unallocated alignment bytes."
    fi
}
head_guard() {
    disk_guard
    workspace_guard
    loop_guard "$HEAD_DEV" 0 "$HEAD"
    [[ $HEAD_DEV != "$STAGE_DEV" ]] || die 'Overlapping devices.'
    quiet_device "$HEAD_DEV"
}
map_head() {
    local -a extra=()
    if [[ $1 == inspect ]]; then extra+=(--partscan); fi
    workspace_guard
    disk_guard
    HEAD_DEV=$(losetup --find --show "${extra[@]}" --offset 0 --sizelimit "$HEAD" "$TARGET")
    udevadm settle
    head_guard
}
inspect_install() {
    PHASE=inspection
    sync
    head_guard
    blockdev --flushbufs "$HEAD_DEV"
    SCHEME=$(blkid -p -s PTTYPE -o value "$HEAD_DEV")
    case $SCHEME in
        dos) ;;
        gpt) (( ! TAIL )) || die 'GPT requires a full-sized disk. Restore and use --workdir.' ;;
        *) die 'No valid partition table was installed.' ;;
    esac
    detach_loop "$HEAD_DEV"; HEAD_DEV=''
    map_head inspect
    lsblk -o NAME,SIZE,TYPE,FSTYPE "$HEAD_DEV"
    say 'Stop on any unexplained installer error. Continue only after inspecting the installed disk.'
    if [[ -z $REBUILD ]]; then
        local answer=''
        printf 'Type [INSPECT] to test, or [REPAIR N] to rebuild initrd on inspected partition N.\n> ' >/dev/tty
        IFS= read -r answer </dev/tty || die 'No answer.'
        if [[ $answer =~ ^REPAIR[[:space:]]([1-9]|1[0-5])$ ]]; then
            REBUILD=${BASH_REMATCH[1]}
        elif [[ $answer != INSPECT ]]; then
            die 'Cancelled.'
        fi
    else
        ask INSPECT
    fi
    if [[ -n $REBUILD ]]; then
        PHASE=initrd
        repair_initrd
    fi
    PHASE=boot-test
    head_guard
    say 'Testing the installed disk with no optical drive. Writes go to a temporary snapshot.'
    guest test
    head_guard
    ask BOOTED
    BOOT_OK=1
    select_growth
}
finish_iso() {
    local mnt
    (( BOOT_OK == 1 )) || die 'Boot not verified.'
    PHASE=release
    sync
    head_guard
    if (( TAIL ));then
        PHASE=confirmation
        if [[ -n $RECLAIM ]]; then
            say "Clear $(human_size "$STAGE") and grow verified ext4 root partition $RECLAIM."
        else
            say "Clear $(human_size "$STAGE") and leave that space unallocated."
        fi
        confirm 'CLEAR STAGE'
        head_guard
    fi
    detach_loop "$HEAD_DEV"; HEAD_DEV=''
    workspace_guard
    if [[ -n $BOX ]]; then
        for mnt in run/udev sys proc dev/shm dev/pts dev; do umount "$BOX/$mnt"; done
        umount "$BOX"
    fi
    cd /
    sync
    if (( TAIL )); then
        PHASE=cleanup
        workspace_guard
        umount "$JOB"
        disk_guard
        quiet_device "$STAGE_DEV"
        loop_guard "$STAGE_DEV" "$OFFSET" "$STAGE"
        same "$(blkid -p -s UUID -o value "$STAGE_DEV")" "$STAGE_UUID" 'Installer UUID'
        same "$(blkid -p -s LABEL -o value "$STAGE_DEV")" BOOTFLOW 'Installer label'
        dd if=/dev/zero of="$STAGE_DEV" bs=1M count="$((STAGE/MIB))" iflag=fullblock conv=notrunc,fsync status=progress
        sync
        detach_loop "$STAGE_DEV"; STAGE_DEV=''
        rmdir "$JOB"; JOB=''
    else
        say "Private scratch retained in $JOB. Do not share it."
    fi
    PHASE=reread
    disk_guard
    blockdev --rereadpt "$TARGET"
    udevadm settle
    disk_guard
    same "$(blkid -p -s PTTYPE -o value "$TARGET")" "$SCHEME" 'New partition table'
    if (( TAIL )); then grow_root; fi
    release_fs_tools
    if [[ -n $ZDEV ]]; then
        swapoff "$ZDEV"; zramctl --reset "$ZDEV"; ZDEV=''
    fi
    lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINTS "$TARGET"
    say 'First boot: verify the network interface and IP in the server console. They can differ from QEMU.'
    say 'DONE. Exit rescue mode and boot the real disk.'
}
# Bounded-memory raw path. The rescue system has very little RAM. A first pass
# measures the disk and hashes blocks. Only identical blocks can reach dd on
# the second pass. A local file or --workdir avoids a second HTTPS transfer.
raw_source() {
    if [[ $RAW_SOURCE == https://* ]]; then
        local -a progress=(--silent --show-error)
        if [[ ${1:-} == progress ]]; then progress=(); fi
        curl -q --globoff --proto '=https' --proto-redir '=https' --fail --location \
            "${progress[@]}" --connect-timeout 30 --speed-limit 1 --speed-time 120 -- "$RAW_SOURCE"
    else
        cat -- "$RAW_SOURCE"
    fi
}
raw_input() {
    local mode=''
    if [[ $1 == --progress ]]; then mode=progress; shift; fi
    if [[ $RAW_SOURCE == /* && -f $RAW_SOURCE ]]; then
        "$@" <"$RAW_SOURCE"
    else
        raw_source "$mode" | "$@"
    fi
}
raw_filter() {
    # fd 3 carries data, not code. Never extract archive paths or run a guest.
    python3 -I -S - "$1" "$JOB" "$TOTAL" "$EXPECT" 3<&0 <<'PY'
import bz2, gzip, hashlib, io, lzma, os, stat, struct, sys, tarfile, zlib
from pathlib import Path

action, directory, capacity, expected = sys.argv[1:]
work = Path(directory)
limit = int(capacity)
chunk = 4 * 1024 * 1024
writing = action == 'emit'
source_digest = hashlib.sha256()
disk_digest = hashlib.sha256()

def require(test, msg):
    if not test:
        raise ValueError(msg)

class Meter(io.RawIOBase):
    def __init__(self, src):
        self.src = src

    def readable(self):
        return True

    def readinto(self, buf):
        n = self.src.readinto(buf)
        if n:
            source_digest.update(memoryview(buf)[:n])
        return n

class StreamWindow:
    # Bounded lookback window for streamed qcow2 images (e.g. compressed
    # clusters sharing a 512-byte sector). Regular files use os.pread instead.
    def __init__(self, src, fd=None, window=16 * 1024 * 1024):
        self.src = src
        self.fd = fd
        self.window = window
        self.buf = bytearray()
        self.base = 0
        self.eof = False

    def _fill(self, end):
        while self.base + len(self.buf) < end and not self.eof:
            want = min(max(65536, end - (self.base + len(self.buf))), chunk)
            part = self.src.read(want)
            if not part:
                self.eof = True
                break
            self.buf.extend(part)
            if len(self.buf) > self.window + chunk:
                drop = len(self.buf) - self.window
                del self.buf[:drop]
                self.base += drop

    def read_at(self, off, length, allow_short=False):
        if self.fd is not None:
            data = bytearray()
            while len(data) < length:
                part = os.pread(self.fd, length - len(data), off + len(data))
                if not part:
                    break
                data.extend(part)
            require(len(data) == length or (allow_short and len(data) > 0),
                    'Truncated qcow2 cluster')
            return bytes(data)
        require(off >= self.base,
                'Non-sequential qcow2 layout: pass --workdir or a local file')
        self._fill(off + length)
        rel = off - self.base
        avail = max(0, len(self.buf) - rel)
        if avail < length:
            require(allow_short and self.eof and avail > 0, 'Truncated qcow2 stream')
            return bytes(self.buf[rel:rel + avail])
        return bytes(self.buf[rel:rel + length])

    def finish(self):
        while self.src.read(chunk):
            pass

class Qcow2Stream:
    # Standalone read-only qcow2 v2/v3 decoder. Refuses external backing/data
    # files, encryption and unknown incompatible feature bits.
    def __init__(self, src, max_bytes, fd=None):
        self.win = StreamWindow(src, fd=fd)
        hdr = self.win.read_at(0, 512)
        (magic, ver, back_off, back_sz, cbits, vsize, crypt,
         l1_sz, l1_off, _roff, _rcls, snaps, _soff) = struct.unpack('>4sIQIIQIIQQIIQ', hdr[:72])
        require(magic == b'QFI\xfb' and ver in (2, 3), 'Unsupported qcow2 version')
        require(back_off == 0 and back_sz == 0, 'Refusing qcow2 with backing file')
        require(crypt == 0, 'Refusing encrypted qcow2')
        require(9 <= cbits <= 21, 'Invalid qcow2 cluster size')
        require(vsize >= 1024**2 and vsize % 512 == 0, 'Invalid qcow2 disk size')
        require(vsize <= max_bytes, 'Unpacked image exceeds the target')
        incompat = 0
        comp_type = 0
        if ver == 3:
            incompat, _compat, _auto, _rord, hlen = struct.unpack('>QQQII', hdr[72:104])
            require(104 <= hlen <= (1 << cbits) and hlen % 8 == 0, 'Invalid qcow2 header length')
            require((incompat & 0x04) == 0, 'Refusing qcow2 with external data file')
            require((incompat & 0x02) == 0, 'Corrupt qcow2 image')
            require((incompat & ~0x09) == 0, 'Unsupported qcow2 incompatible features')
            if hlen > 104:
                comp_type = hdr[104]
            if (incompat & 0x08) == 0:
                require(comp_type == 0, 'Unexpected qcow2 compression type')
        require(comp_type == 0, 'Unsupported qcow2 compression (only deflate/zlib is supported)')
        self.ver = ver
        self.cbits = cbits
        self.csize = 1 << cbits
        self.vsize = vsize
        self.l2_len = self.csize // 8
        need_clusters = (vsize + self.csize - 1) // self.csize
        need_l1 = (need_clusters + self.l2_len - 1) // self.l2_len
        require(need_l1 <= l1_sz <= 8 * 1024 * 1024, 'Invalid qcow2 L1 table size')
        require(l1_off >= self.csize and l1_off % 512 == 0, 'Invalid qcow2 L1 offset')
        l1_raw = self.win.read_at(l1_off, need_l1 * 8)
        self.l1 = struct.unpack('>%dQ' % need_l1, l1_raw)
        self.x = 62 - (cbits - 8)
        self.coff_mask = (1 << self.x) - 1
        self.csec_mask = (1 << (cbits - 8)) - 1
        self.zeros = b'\x00' * self.csize
        self.l1_idx = 0
        self.l2_idx = 0
        self.l2 = None
        self.emitted = 0
        self.pending = bytearray()

    def _next_cluster(self):
        if self.emitted >= self.vsize:
            return b''
        if self.l2 is None:
            l1_e = self.l1[self.l1_idx]
            require((l1_e & 0x7f000000000001ff) == 0, 'Invalid qcow2 L1 entry')
            l2_off = l1_e & 0x00fffffffffffe00
            if l2_off == 0:
                self.zero_rem = min(self.vsize - self.emitted, self.l2_len * self.csize)
                self.l2 = False
            else:
                require(l2_off >= self.csize and l2_off % self.csize == 0, 'Unaligned qcow2 L2 offset')
                l2_raw = self.win.read_at(l2_off, self.csize)
                self.l2 = struct.unpack('>%dQ' % self.l2_len, l2_raw)
                self.l2_idx = 0
        if self.l2 is False:
            take = min(chunk, self.zero_rem)
            self.zero_rem -= take
            self.emitted += take
            if self.zero_rem == 0:
                self.l2 = None
                self.l1_idx += 1
            return b'\x00' * take
        l2_e = self.l2[self.l2_idx]
        self.l2_idx += 1
        if self.l2_idx >= self.l2_len:
            self.l2 = None
            self.l1_idx += 1
        take = min(self.csize, self.vsize - self.emitted)
        if l2_e & (1 << 62):
            require((l2_e & (1 << 63)) == 0, 'Invalid compressed qcow2 L2 entry')
            coff = l2_e & self.coff_mask
            require(coff >= self.csize, 'Invalid compressed qcow2 cluster offset')
            nb_csec = ((l2_e >> self.x) & self.csec_mask) + 1
            clen = nb_csec * 512 - (coff & 511)
            cdata = self.win.read_at(coff, clen, allow_short=True)
            dec = zlib.decompressobj(-15)
            out = dec.decompress(cdata, self.csize)
            if len(out) < self.csize:
                out += dec.flush(self.csize - len(out))
            require(len(out) == self.csize, 'Decompressed qcow2 cluster size mismatch')
            data = out[:take]
        else:
            require((l2_e & 0x3f000000000001fe) == 0, 'Invalid standard qcow2 L2 entry')
            if self.ver == 2:
                require((l2_e & 1) == 0, 'Unexpected qcow2 v2 zero flag')
            coff = l2_e & 0x00fffffffffffe00
            if (l2_e & 1) or coff == 0:
                data = self.zeros[:take]
            else:
                require(coff >= self.csize and coff % self.csize == 0, 'Unaligned qcow2 cluster offset')
                data = self.win.read_at(coff, take)
        self.emitted += take
        return data

    def read(self, size):
        while len(self.pending) < size and self.emitted < self.vsize:
            part = self._next_cluster()
            if not part:
                break
            self.pending.extend(part)
        if not self.pending and self.emitted >= self.vsize:
            self.win.finish()
            return b''
        out = bytes(self.pending[:size])
        del self.pending[:size]
        if not self.pending and self.emitted >= self.vsize:
            self.win.finish()
        return out

def disk_stream(src, hashes, fd=None):
    if src.peek(4)[:4] == b'QFI\xfb':
        src = Qcow2Stream(src, limit, fd=fd)
    total = 0
    first = None
    while True:
        block = src.read(chunk)
        if not block:
            break
        if first is None:
            first = block[:65536]
            require(first[510:512] == b'\x55\xaa', 'Missing whole-disk boot signature')
            require(first[32769:32774] != b'CD001', 'Use the ISO installer for optical media')
            require(not first.startswith((b'QFI\xfb',b'KDMV',b'vhdxfile',b'conectix')),
                    'Container supplied instead of raw bytes')
        total += len(block)
        require(total <= limit, 'Unpacked image exceeds the target')
        checksum = hashlib.sha256(block).digest()
        if writing:
            require(hashes.read(32) == checksum, 'Image changed: refusing the next block')
            sys.stdout.buffer.write(block)
        else:
            hashes.write(checksum)
        disk_digest.update(block)
    require(total >= 1024**2 and total % 512 == 0, 'Invalid disk length or sector alignment')
    require(not writing or not hashes.read(1), 'Truncated second transfer')
    parts = []
    for i in range(446, 510, 16):
        kind = first[i+4]
        if not kind:
            continue
        start, length = struct.unpack_from('<II', first, i+8)
        require(start and length and start + length <= total//512, 'Partition outside image')
        parts.append(kind)
    require(parts, 'Missing partition table')
    scheme = 'dos'
    if 238 in parts or first[512:520] == b'EFI PART':
        require(parts == [238] and first[512:520] == b'EFI PART', 'Invalid or hybrid GPT')
        require(struct.unpack_from('<Q', first, 544)[0] == total//512-1, 'Bad backup GPT position')
        scheme = 'gpt'
    return total, scheme

def parse():
    require(action in ('probe','emit'), 'Invalid operation')
    seek_fd = 3 if stat.S_ISREG(os.fstat(3).st_mode) else None
    incoming = io.BufferedReader(Meter(os.fdopen(3,'rb',buffering=0)), 128*1024)
    header = incoming.peek(12)[:12]
    stream = incoming
    if header.startswith(b'\x1f\x8b'):
        stream = gzip.GzipFile(fileobj=incoming, mode='rb')
        seek_fd = None
    elif header.startswith(b'\xfd7zXZ\x00'):
        stream = lzma.LZMAFile(incoming)
        seek_fd = None
    elif header.startswith(b'BZh'):
        stream = bz2.BZ2File(incoming)
        seek_fd = None
    payload = stream if stream is incoming else io.BufferedReader(stream, 128*1024)
    with (work/'blocks').open('rb' if writing else 'xb') as hashes:
        if payload.peek(512)[257:262] == b'ustar':
            result = None
            with tarfile.open(fileobj=payload, mode='r|') as archive:
                for member in archive:
                    if member.isdir():
                        continue
                    require(member.isreg() and result is None, 'Need one regular disk in tar')
                    require(0 < member.size <= limit, 'Invalid archive member length')
                    with archive.extractfile(member) as img:
                        buffered = io.BufferedReader(img, 128*1024)
                        result = disk_stream(buffered, hashes)
            require(result is not None,'Empty tar archive')
            while payload.read(chunk):
                pass
        else:
            result = disk_stream(payload, hashes, fd=seek_fd)
    origin = source_digest.hexdigest()
    require(not expected or origin == expected.lower(), 'Download SHA-256 mismatch')
    meta = '%d %s %s %s\n' % (*result, disk_digest.hexdigest(), origin)
    if writing:
        require(meta == (work/'metadata').read_text(), 'Download changed. Stop and restore.')
    else:
        (work/'metadata').write_text(meta)

try:
    parse()
except (ValueError, OSError, EOFError, lzma.LZMAError, tarfile.TarError, zlib.error) as err:
    sys.exit('BootFlow: '+str(err))
PY
}

raw_transfer() {
    raw_input raw_filter emit |
        dd of="$1" bs=4M iflag=fullblock conv=fsync,notrunc status=progress
}
raw_job() {
    local bytes dg srcdg result
    PHASE=inspect
    JOB=$(mktemp -d "${WORK:-/run}/bootflow.XXXXXXXX")
    RAW_SOURCE=$IMAGE
    if [[ -n $WORK && $IMAGE == https://* ]]; then
        say 'Downloading image into the independent workspace...'
        raw_source progress >"$JOB/source"
        RAW_SOURCE=$JOB/source
        say 'Verifying image geometry and checksums (read-only, disk untouched)...'
    elif [[ $IMAGE == https://* ]]; then
        say 'Pass 1/2: downloading and verifying image (read-only, disk untouched)...'
    else
        say 'Verifying image geometry and checksums (read-only, disk untouched)...'
    fi
    raw_input --progress raw_filter probe
    read -r bytes SCHEME dg srcdg <"$JOB/metadata"
    [[ $bytes =~ ^[1-9][0-9]{0,15}$ && $dg =~ ^[0-9a-f]{64}$ && $srcdg =~ ^[0-9a-f]{64}$ ]] ||
        die 'No usable disk metadata.'
    (( bytes <= TOTAL && bytes % 512 == 0 )) || die 'Image length mismatch.'
    printf 'Download SHA-256   %s\nDisk SHA-256       %s\nWrite %s bytes (%s) -> %s (%s bytes)\n' \
        "$srcdg" "$dg" "$bytes" "$SCHEME" "$TARGET" "$TOTAL"
    if [[ $SCHEME == gpt ]] && (( bytes < TOTAL )); then
        require sgdisk
        say 'After readback the backup GPT will move to the actual disk end. Partitions will not grow.'
    fi
    disk_guard
    confirm WRITE
    acquire_lock
    disk_guard
    PHASE=raw-write
    say "Writing verified image to $TARGET..."
    HEAD_DEV=$(losetup --find --show --offset 0 --sizelimit "$bytes" "$TARGET")
    loop_guard "$HEAD_DEV" 0 "$bytes"
    quiet_device "$HEAD_DEV"; disk_guard
    DIRTY=1
    raw_transfer "$HEAD_DEV"
    PHASE=raw-readback
    sync
    loop_guard "$HEAD_DEV" 0 "$bytes"
    quiet_device "$HEAD_DEV"; disk_guard
    blockdev --flushbufs "$HEAD_DEV"
    result=$(digest "$HEAD_DEV")
    same "$result" "$dg" 'Disk readback failed'
    same "$(blkid -p -s PTTYPE -o value "$HEAD_DEV")" "$SCHEME" 'Partition table mismatch'
    printf 'MATCH. Read back all %s bytes: %s\n' "$bytes" "$result"
    detach_loop "$HEAD_DEV"; HEAD_DEV=''
    disk_guard
    if [[ $SCHEME == gpt ]] && (( bytes < TOTAL )); then
        PHASE=relocate-gpt
        sgdisk -e "$TARGET"
        sgdisk -v "$TARGET"
        sync
    fi
    blockdev --rereadpt "$TARGET"
    udevadm settle
    disk_guard
    same "$(blkid -p -s PTTYPE -o value "$TARGET")" "$SCHEME" 'Final partition table'
    lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINTS "$TARGET"
    if [[ $RAW_SOURCE == "$JOB/source" ]]; then unlink "$JOB/source"; fi
    unlink "$JOB/metadata"; unlink "$JOB/blocks"; rmdir "$JOB"; JOB=''
    say 'DONE. Exit rescue and boot manually. Check the guest network and access settings.'
}

# Reattach only to an existing, idle ISO session. Do not reconstruct disk
# geometry from untrusted logs or run guest code as part of discovery.
load_workspace() {
    local file path root_id part
    JOB=$RESUME
    same "$(readlink -f -- "$JOB")" "$JOB" 'Workspace path'
    same "$(stat -c '%u:%a' "$JOB")" 0:700 'Private workspace'
    STAGE_DEV=$(findmnt -n -o SOURCE -M "$JOB")
    loop_guard "$STAGE_DEV" "$OFFSET" "$STAGE"
    same "$(blkid -p -s LABEL -o value "$STAGE_DEV")" BOOTFLOW 'Installer label'
    STAGE_UUID=$(blkid -p -s UUID -o value "$STAGE_DEV")
    HEAD_DEV=''
    for file in /sys/block/loop*/loop/backing_file; do
        [[ -r $file ]] || continue
        path=${file%/backing_file}
        [[ $(cat "$file") == "$TARGET" && $(cat "$path/offset") == 0 ]] || continue
        [[ -z $HEAD_DEV ]] || die 'Ambiguous OS mapping.'
        path=${path%/loop}
        HEAD_DEV=/dev/${path##*/}
    done
    local proof=$JOB/log/install.log
    if [[ -n $HEAD_DEV ]]; then
        head_guard
    else
        (( RETRY_MEDIA )) || die "Missing OS mapping."
        [[ ! -e $proof && ! -L $proof && ! -e $JOB/log/test.log && ! -L $JOB/log/test.log ]] || die "Previous guest log found without OS mapping."
        proof=$JOB/log/apt.log
        disk_guard
        workspace_guard
        space "$JOB" "$((64*MIB))"
    fi
    BOX=$JOB/root; INNER=/bootflow; DATA=$BOX$INNER; LOG=$JOB/log
    same "$(findmnt -n -o FSTYPE -M "$BOX")" overlay 'Retained toolbox'
    [[ $(findmnt -n -o OPTIONS -M "$BOX") == *"upperdir=$JOB/upper,"* ]] ||
        die 'Toolbox no longer matches the retained installer.'
    root_id=$(findmnt -n -o ID -T "$BOX")
    for path in "$DATA" "$DATA/source.iso" "$LOG" "$proof"; do
        same "$(readlink -f -- "$path")" "$path" 'Unsafe workspace link'
        [[ -O $path && ! -L $path ]] || die 'Untrusted retained files.'
    done
    same "$(findmnt -n -o ID -T "$DATA/source.iso")" "$root_id" 'Retained ISO filesystem'
    [[ -f $DATA/source.iso && -f $proof && ! -e $JOB/guest && ! -L $JOB/guest ]] ||
        die 'Missing ISO or incomplete guest cleanup.'
    for part in dev dev/pts dev/shm sys proc run/udev; do
        mountpoint -q "$BOX/$part" && [[ /$part -ef $BOX/$part ]] || die "Missing original bind: $part"
    done
}
resume_install() {
    local lock=/run/bootflow-install.lock old_uuid=$STAGE_UUID old_head=$HEAD_DEV
    [[ -f $lock && -O $lock && ! -L $lock ]] || die 'Original session lock missing.'
    exec 9<"$lock"
    flock -n 9 || die 'Original session still running.'
    PHASE=recovery
    load_workspace
    same "$STAGE_UUID" "$old_uuid" 'Original installer'
    [[ $RETRY_MEDIA == 1 && -z $old_head && -z $HEAD_DEV ]] || same "$HEAD_DEV" "$old_head" 'Original target'
    if (( RETRY_MEDIA )); then
        say "Restart installer from the verified ISO. The $(human_size "$HEAD") OS area may be overwritten."
        confirm 'RETRY INSTALLER'
    else
        printf 'Reuse trusted %s on %s. No formatting or installer rerun.\n' "$JOB" "$TARGET"
        confirm 'RESUME'
    fi
    DIRTY=1
    if [[ -d $DATA/runtime ]]; then
        [[ $ARCH == x86_64 && $FIRMWARE == bios && $DISPLAY_MODE == gtk ]] || die 'Runtime architecture mismatch.'
        runtime_verify
        MODERN=1
        QEMU_BIN=/usr/bin/qemu-system-x86_64
        return
    fi
    QEMU_BIN=$(tool sh -c 'command -v "$1"' sh "$QEMU")
    [[ $QEMU_BIN == /* ]] || die 'Missing QEMU.'
}

# A dirty ext4 journal can prevent debugfs from opening even a readable fstab.
# Check it through a private read-only mount without journal replay. Never let
# a missing or ambiguous UUID select a partition for repair or expansion.
probe_repair_root() {
    local dev=$1 uuid tmp ok=0
    if uuid=$(root_uuid "$dev"); then printf '%s\n' "$uuid";return; fi
    same "$(blkid -p -s TYPE -o value "$dev")" ext4 'Root type'
    uuid=$(blkid -p -s UUID -o value "$dev")
    [[ $uuid =~ ^[0-9a-fA-F-]{36}$ ]] || die 'Invalid UUID.'
    tmp=$(mktemp -d /run/bootflow-probe.XXXXXXXX) || die "No probe mount available."
    mount -t ext4 -o ro,noload,nosuid,nodev,noexec "$dev" "$tmp" || die "Read-only probe failed."
    if [[ $(findmnt -n -o SOURCE -M "$tmp") == "$dev" && -f $tmp/etc/fstab &&
          ! -L $tmp/etc && ! -L $tmp/etc/fstab ]] &&
       awk -v id="UUID=$uuid" '$1 !~ /^#/ && $2=="/"{n++;if($1==id && $3=="ext4") ok=1} END{exit !(n==1 && ok)}' "$tmp/etc/fstab"; then ok=1; fi
    umount "$tmp" || die "Could not detach probe."
    rmdir "$tmp" || die "Cannot clean up probe."
    (( ok == 1 )) || die 'Could not confirm the requested ext4 root.'
    printf '%s\n' "$uuid"
}


retry_media() {
    PHASE=installer
    check_source
    if [[ -n $HEAD_DEV ]]; then
        head_guard
        detach_loop "$HEAD_DEV"; HEAD_DEV=""
    else
        [[ -n $RESUME && $RETRY_MEDIA == 1 && -n $EXPECT ]] || die "Unverified ISO."
        workspace_guard
        disk_guard
    fi
    map_head install
    guest install
}
acquire_lock() {
    local lock=/run/bootflow-install.lock
    ( set -C; : >"$lock" ) || die 'Existing install lock. Check the original session.'
    exec 9<>"$lock"
    flock -n 9 || die 'Another installation is active.'
}
main() {
    parse_input "$@"
    setup_options
    if (( ! DRY )); then
        [[ -t 0 && -t 1 ]] || die 'Use an interactive terminal / 交互式终端。'
        [[ -z ${SSH_CONNECTION-} && -z ${SSH_TTY-} ]] || die 'Use a local terminal or provider VNC.'
    fi
    preflight
    if (( DRY )); then return; fi
    if [[ $KIND == iso && $DISPLAY_MODE == gtk ]]; then
        local console
        console=$(tty)
        [[ $console =~ ^/dev/tty([1-9][0-9]?)$ ]] || die 'GTK needs a Linux virtual console.'
        VT=${BASH_REMATCH[1]}
    fi
    trap finish_report EXIT
    trap 'exit 130' INT TERM HUP
    trap 'printf "Error at line %s during %s\n" "$LINENO" "$PHASE" >&2' ERR
    cd /
    if [[ -n $RESUME ]]; then
        resume_install
        if (( RETRY_MEDIA )); then retry_media;fi
        inspect_install
        finish_iso
        return
    fi
    [[ ! -e /run/bootflow-install.lock && ! -L /run/bootflow-install.lock ]] ||
        die 'Existing install lock. Check progress before continuing.'
    printf 'DANGER! All data on %s may be lost. Verify a restorable backup first.\n' "$TARGET"
    if [[ $KIND == raw ]]; then raw_job; return; fi
    confirm 'BACKUP VERIFIED'
    acquire_lock
    prepare_job
    PHASE=installer
    map_head install
    say "Check the installer sees only the $(human_size "$HEAD") OS disk."
    DIRTY=1
    guest install
    inspect_install
    finish_iso
}
main "$@"
