"""Offline tests. Use ordinary temporary files only. No GRUB, block devices, or VM launches."""
import os, json, copy
import struct, io, tarfile, gzip, lzma, bz2, hashlib
from pathlib import Path
import re
import subprocess
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / "boot2rescue.sh"
S = SCRIPT.read_text(encoding="utf8")
DISPATCH = S[S.index("# Dispatch before"):S.index("# Separate entry")]
ISO = S[S.index("set -Eeuo pipefail"):S.rindex('main "$@"')]
G = 1024 ** 3


# The actual dispatcher with stubs in place of legacy functions.
FRONT = r"""
mountpoint() { return 1; }
check_system() { echo arch; }
printMintimate() { :; }
mkdirNetboot() { echo netboot; }
downloadNetBoot() { echo download; }
modifyGrub() { echo grub; }
updateGrub() { echo updated; }
""" + DISPATCH + '\nprintf "selected: %s\\n" "$*"\n'

class BootFlow(unittest.TestCase):
    def execute(self, argv, ok=True):
        result = subprocess.run(["bash", *argv], input="", env={"PATH": os.defpath},
                                capture_output=True, text=True, timeout=10)
        output = result.stdout + result.stderr
        self.assertEqual(result.returncode == 0, ok, output)
        return output

    def fake(self, program, *args, ok=True):
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / "fixture"
            p.write_text(program, encoding="utf8")
            return self.execute([str(p), *args], ok=ok)

    def iso(self, code, *args, ok=True):
        # Test helpers with no tools on PATH. Any undeclared disk/network call fails.
        return self.fake(ISO + "\nPATH=/nonexistent\n" + code + "\n", *args, ok=ok)

    def test_syntax_and_dispatch(self):
        self.execute(['-n', SCRIPT])
        self.assertIn('Image API 2',self.execute([SCRIPT,'--version']))
        self.assertIn('5G',self.execute([SCRIPT,'--help']))
        self.assertIn('dd',self.execute([SCRIPT,'dd','--help']))
        for wrong in (['check'],['plan'],['iso','run'],['run'],['alpine','more'],['unknown'],['dd','--unknown']):
            self.assertNotIn('grub\n',self.execute([SCRIPT,*wrong],ok=False))
        self.assertEqual(self.fake(FRONT,'dd','5G').strip(),'selected: 5G')
        self.assertEqual(self.fake(FRONT,'https://example.org/raw.img').strip(),'selected: https://example.org/raw.img')
        self.execute(["-c",'source "$1" dd',"bash",str(SCRIPT)],ok=False)

    def test_original_invocation(self):
        expected=['arch','netboot','download','grub','updated']
        self.assertEqual(self.fake(FRONT,'alpine').splitlines(),expected)
        self.assertEqual(self.fake(FRONT).splitlines(),expected)
        self.assertEqual(self.execute(['-c',FRONT]).splitlines(),expected)

    def example(self,*args,ok=True,total=40,reply=''):
        source=ISO+r"""
prompt_line() {
    case $1 in IMAGE) IMAGE=https://example.org/demo.iso ;; BOOT_SIZE) BOOT_SIZE=$reply ;; *) exit 88 ;; esac
}
preflight() {
    if [[ $KIND == iso ]]; then layout; summary;fi
    printf 'RESULT %s %s %s %s %s\n' "$KIND" "$TOTAL" "$HEAD" "$STAGE" "$OFFSET"
}
acquire_lock(){ exit 71; }
prepare_job(){ exit 72; }
raw_job(){ exit 73; }
TOTAL=$1; reply=$2; shift 2
main --dry-run "$@"
"""
        return self.fake(source,str(total*G),reply,*args,ok=ok)

    def test_one_prompt_and_default_5g(self):
        for args in [[],['5G'],['https://example.org/os.iso'],['https://example.org/os.ISO','5G'],['--boot-size','5G']]:
            out=self.example(*args)
            self.assertIn(f'RESULT iso {40*G} {35*G} {5*G} {35*G}',out)
            self.assertIn('35G',out)
            self.assertIn('5G',out)
        self.assertIn(f'{32*G} {8*G} {32*G}',self.example(reply='8G'))
        self.assertIn(f'{75*G} {5*G} {75*G}',self.example('5G',total=80))
        self.assertIn(f'{20*G} {20*G} {20*G}',self.example('20GiB'))
        self.assertIn(f'{39*G} {G} {39*G}',self.example('1024M'))

    def test_invalid_layout_and_arguments(self):
        for args in (['40G'],['41G'],['0G'],['64M'],['512'],['1.5G'],['1+2G'],['5G','5G'],
                     ['--boot-size','0'],['5G','--workdir','/scratch'],['--workdir','tmp'],
                     ['--firmware','uefi'],['--tail'],['--size','5G'],['--rebuild-initrd','0'],
                     ['--memory','2'],['--cpus','65'],['--tools','weird'],['--display','gui'],
                     ['--target','not-a-disk'],['--zram','-1G'],['--sha256','q'*64]):
            with self.subTest(args=args): self.example(*args,ok=False)
        for value in ('','0','2+2','0M','1.5G','5G;command','099G','99999999G'):
            self.iso('size_bytes "$1"',value,ok=False)

    def test_image_kind(self):
        for name in ('abc.tar.xz','x.img.gz','x.raw','abc.dd','x.raw.bz2','x.img','cloud.TGZ'):
            out=self.example('https://example.org/'+name+'?token=q&name=file.iso')
            self.assertIn('RESULT raw',out)
        self.assertIn('RESULT raw',self.example('https://example.org/get','--format','raw'))
        self.assertIn('RESULT iso',self.example('https://example.org/get','--format','iso'))
        self.assertIn('RESULT raw',self.example('/mnt/data/test a.img'))
        self.assertIn('RESULT iso',self.example('https://example.org/install.iso','--workdir','/mnt/other','--firmware','uefi'))
        for args in (['http://example.org/cloud.img'],['https://example.org/a.img','5G'],
                     ['https://example.org/a.raw','--rebuild-initrd','1'],['https://example.org/a.qcow2'],
                     ['https://example.org/a.iso','--format','raw'],['https://example.org/x.zip'],
                     ['https://example.org/x.iso.gz'],['https://example.org/a.raw','--format','iso'],
                     ['https://u:p@example.org/a.iso'],['https://example.org/get'],['/a.iso','/b.img']):
            self.example(*args,ok=False)

    def test_legacy_iso_checksum_is_optional_and_never_a_raw_check(self):
        out=self.example('https://example.org/boot.iso','--md5','b'*32)
        self.assertIn('RESULT iso',out)
        self.example('--md5','xyz',ok=False)
        self.example('https://example.org/boot.img.gz','--md5','f'*32,ok=False)
        self.assertIn('read -rs line',ISO)
        job=ISO.split('prepare_job() {')[1].split('guest() {')[0]
        self.assertLess(job.index('md5sum -c'),job.index('check_optical'))
        self.assertIn('sha256sum',job)

    def test_layout_boundaries(self):
        body='TOTAL=42949672960;BOOT_SIZE=5G;TAIL=1;layout;'
        for change in ('OFFSET=0','HEAD=0','STAGE=1','OFFSET=$((OFFSET-1))','OFFSET=$((OFFSET+1))'):
            self.iso(body+change+';geometry',ok=False)
        self.iso(body+'geometry')
        self.assertIn('--offset "$OFFSET" --sizelimit "$STAGE"',S)
        self.assertIn('--offset 0 --sizelimit "$HEAD"',S)
        self.assertNotIn('of="$TARGET"',S)
        self.assertNotIn('install.raw',S)
        self.assertNotIn('GAP=',S)
        self.assertIsNone(re.search(r'fygo|fnos|/dev/vda|/dev/nbd0|Ubuntu 22\.04|/dev/loop[0-9]',S,re.I))

    def test_refuse_growth_without_verified_boot(self):
        self.iso("BOOT_OK=0;finish_iso",ok=False)
        self.iso('TAIL=1; KEEP=1; select_growth; [[ -z $RECLAIM ]]')
        self.iso('TAIL=0; KEEP=0; select_growth; [[ -z $RECLAIM ]]')

    def test_private_tmp_without_var_tmp(self):
        with tempfile.TemporaryDirectory()as path:
            body=r"""
LOG=$1
chroot() {
    [[ $2 == env && $3 == TMPDIR=/.bootflow.* ]] || return 1
    [[ -d $1${3#TMPDIR=} ]] || return 1
    echo "$4"
}
build_initrd "$1" kernel-test
"""
            self.fake(ISO+body,path)
            self.assertEqual((Path(path)/'build.log').read_text().strip(),'mkinitramfs')
            self.assertEqual((Path(path)/'modules.lst').read_text().strip(),'lsinitramfs')
            self.assertEqual(list(Path(path).glob('.bootflow.*')),[])

    def test_only_last_primary_ext4_candidate(self):
        pt={'partitiontable':dict(device='/dev/disk',label='dos',unit='sectors',sectorsize=512,partitions=[
            dict(node='/dev/disk1',start=2048,size=1024,type='ef'),dict(node='/dev/disk2',start=3072,size=5120,type='83')])}
        def run(data,ok):
            return self.fake(ISO+'\nlast_extent /dev/disk 4194304 <<<"$1"',json.dumps(data),ok=ok)
        self.assertEqual(run(pt,True).splitlines()[0],'/dev/disk2 2 3072 5120')
        for key,value in [('device','/dev/other'),('label','gpt'),('unit','bytes'),('sectorsize',4096)]:
            d=copy.deepcopy(pt);d['partitiontable'][key]=value;run(d,False)
        for key,value in [('type','8e'),('type','fd'),('type','5'),('node','/dev/disk5'),('start',1024),('size',256),('size',8000)]:
            d=copy.deepcopy(pt);d['partitiontable']['partitions'][-1][key]=value;run(d,False)
        with tempfile.TemporaryDirectory()as tmp:
            a=Path(tmp)/'old';b=Path(tmp)/'new'
            a.write_text(json.dumps(pt))
            after=copy.deepcopy(pt)
            after['partitiontable']['partitions'][1]['size']=8192
            b.write_text(json.dumps(after))
            body=ISO+'\nverify_growth_table "$1" "$2" /dev/disk2 3072 8192'
            self.fake(body,str(a),str(b))
            for idx,key,value in [(0,'type','83'),(0,'size',4096),(1,'start',4096),(1,'size',32768)]:
                d=copy.deepcopy(after);d['partitiontable']['partitions'][idx][key]=value
                b.write_text(json.dumps(d));self.fake(body,str(a),str(b),ok=False)


    def test_temporary_root_allows_unprivileged_apt(self):
        # Test the actual mode-creation lines with a temporary outer directory.
        lines=[line.strip() for line in ISO.splitlines() if line.startswith('        mkdir -m 0') and '$JOB/' in line]
        self.assertEqual(len(lines),2)
        with tempfile.TemporaryDirectory() as folder:
            self.fake('set -eu\numask 077\nJOB=$1\n'+'\n'.join(lines),folder)
            for name,mode in [('',0o700),('upper',0o755),('overlay-work',0o700)]:
                self.assertEqual((Path(folder)/name).stat().st_mode & 0o777,mode)
        self.assertIn('chroot --userspec=_apt "$BOX" test -x /usr/bin/apt-get', ISO)

    def test_readable_resolver_with_private_umask(self):
        # Exercise the actual resolver copy in a temporary tree. Keep the
        # source mode and original symlink target even on restrictive hosts.
        copy=ISO.split('if [[ -L $BOX/etc/resolv.conf',1)[1].split("if grep -q '^_apt:'",1)[0]
        snippet=('if [[ -L $BOX/etc/resolv.conf'+copy).replace(' /etc/resolv.conf ', ' "$1/source" ')
        with tempfile.TemporaryDirectory() as tmp:
            host=Path(tmp)/'host'; link=Path(tmp)/'source'
            host.write_text('nameserver 192.0.2.1\n')
            link.symlink_to(host)
            child=Path(tmp)/'copy/etc/resolv.conf'
            child.parent.mkdir(parents=True)
            for perms in (0o644,0o640,0o600):
                host.chmod(perms)
                child.symlink_to(host)
                self.fake('set -eu\numask 077\nBOX=$1/copy\n'+snippet,tmp)
                self.assertEqual(host.stat().st_mode&0o777,perms)
                self.assertFalse(child.is_symlink())
                self.assertEqual(child.stat().st_mode&0o777,perms)
                self.assertEqual(child.read_bytes(),host.read_bytes())
                child.unlink()

    def test_linux_console_displays_disk_boundaries(self):
        msg=self.iso('TERM=linux; TAIL=1; TOTAL=42949672960; BOOT_SIZE=5G; layout; summary')
        self.assertTrue(msg.isascii())
        self.assertIn('Temporary installer: 5G',msg)
        self.assertIn('OS: 35G',msg)

    def test_host_firmware_and_text_console(self):
        stub = r"""
uname() { printf '%s\n' "$machine"; }
machine=$1; DISPLAY_MODE=$2; FIRMWARE=$3; TAIL=$4
firmware
printf '%s %s %s %s\n' "$ARCH" "$MACHINE" "$FIRMWARE" "${PACKAGE_FW-none}"
"""
        for arch, display, fw, tail, expected in (
            ("x86_64", "gtk", "bios", 1, "x86_64 pc bios none"),
            ("x86_64", "curses", "bios", 0, "x86_64 pc bios none"),
            ("x86_64", "gtk", "uefi", 0, "x86_64 pc uefi ovmf"),
            ("x86_64", "gtk", "uefi", 1, None),
            ("aarch64", "gtk", "auto", 0, "aarch64 virt uefi qemu-efi-aarch64"),
            ("aarch64", "curses", "uefi", 0, None),
            ("aarch64", "gtk", "bios", 0, None),
            ("aarch64", "gtk", "auto", 1, None),
            ("riscv64", "gtk", "auto", 0, None),
        ):
            with self.subTest(arch=arch, display=display, fw=fw, tail=tail):
                out=self.iso(stub,arch,display,fw,str(tail),ok=expected is not None)
                if expected:
                    self.assertEqual(out.strip(),expected)

    def test_linux_rescue_lsblk(self):
        # util-linux rejects --list together with --raw. Include empty devices
        # when validating an idle NBD, whose reported size is zero until attached.
        flags = re.findall(r"lsblk -([a-zA-Z]+) ", ISO)
        self.assertTrue(flags)
        for opt in flags:
            self.assertLessEqual(len(set(opt).intersection("lrPT")), 1, opt)
        self.assertIn('lsblk -arnpo NAME "$d"', ISO)
        self.assertIn('lsblk -arnpo MOUNTPOINTS "$d"', ISO)
        self.assertIn('lsblk -adnro MAJ:MIN', ISO)

    def test_qemu_guest_never_receives_host_target(self):
        # Stub QEMU, X and firmware operations. Capture the entire invocation.
        body = r"""
ARCH=$1; PHASE=$2; FIRMWARE=$3; DISPLAY_MODE=$4
MACHINE=pc; if [[ $ARCH == aarch64 ]]; then MACHINE=virt; fi
TARGET=/dev/unrelated-host; INNER=/scratch; DATA=/scratch; BOX=''
VT=3; RAM=1408; CPUS=2; QEMU_BIN=/usr/bin/qemu
FW_CODE=/fw/code; FW_VARS=/fw/vars; LOG=$5
HEAD_DEV=/dev/bounded-probe
head_guard() { :; }
sync() { :; }
cp() { :; }
tool() {
    if [[ $1 == sh ]]; then echo /usr/bin/Xorg
    else printf '%s\n' "$@" >> "$LOG/commands"; fi
}
guest "$PHASE"
"""
        for arch in ("x86_64","aarch64"):
            for fw in (["bios","uefi"] if arch=="x86_64" else ["uefi"]):
                for display in (["gtk","curses"] if arch=="x86_64" else ["gtk"]):
                    for phase in ("install","test"):
                        with self.subTest(case=(arch,fw,display,phase)), tempfile.TemporaryDirectory() as tmp:
                            self.iso(body, arch, phase, fw, display, tmp)
                            cmd=(Path(tmp)/"commands").read_text()
                            self.assertNotIn("/dev/unrelated-host",cmd)
                            self.assertEqual("source.iso" in cmd,phase=="install")
                            self.assertNotIn("install.raw",cmd)
                            self.assertEqual("snapshot=on" in cmd,phase=="test")
                            self.assertIn("/dev/bounded-probe",cmd)
                            self.assertEqual(phase+"-vars.fd" in cmd,fw=="uefi")
                            self.assertEqual("-nolisten\ntcp" in cmd,display=="gtk")
                            self.assertIn("restrict=on",cmd)


    def test_old_filesystem_tools_only_when_flags_unknown(self):
        body=r"""
MODERN=$1; ARCH=x86_64; FIRMWARE=bios; DISPLAY_MODE=gtk; flag=$2
dumpe2fs(){ echo "Filesystem features: ext_attr extent $flag"; }
ubuntu_runtime_host(){ return 0; }
require(){ :; }
findmnt(){ echo tmpfs; }
space(){ [[ $1 == /run ]]; }
mktemp(){ echo "$temp"; }
temp=$3
ubuntu_extract(){
    [[ $1 == "$temp/root" && $2 == e2fsprogs ]]
    mkdir -p "$1/usr/sbin"
    for cmd in debugfs dumpe2fs e2fsck resize2fs;do
        touch "$1/usr/sbin/$cmd";chmod 700 "$1/usr/sbin/$cmd"
    done
    echo recovered
}
fs_tool(){ [[ $1 == e2fsck && $2 == -V ]]; }
choose_fs_tools /fixture
choose_fs_tools /fixture
"""
        for val,name,want in [('1','FEATURE_C12',1),('1','FEATURE_R42',1),('1','orphan_file',0),
                              ('1','has_journal',0),('0','FEATURE_C12',0)]:
            with self.subTest(name=name,val=val),tempfile.TemporaryDirectory() as td:
                self.assertEqual(self.fake(ISO+body,val,name,td).count('recovered'),want)

    def test_growth_refuses_tools_before_cleanup(self):
        body=r"""
fs_tool(){
    echo "$*"
    case $1 in e2fsck) [[ $failure != check ]];;resize2fs) [[ $failure != resize ]];;*) exit 5;;esac
}
failure=$1
verify_fs_tools /fixture
echo approved
"""
        for what in ['check','resize','good']:
            t=self.iso(body,what,ok=what=='good')
            self.assertIn('e2fsck -fn /fixture',t)
            self.assertEqual('approved' in t,what=='good')
        selection=ISO.split('select_growth() {',1)[1].split('verify_growth_table() {',1)[0]
        self.assertLess(selection.index('verify_fs_tools'),selection.index('RECLAIM=$n'))
        self.assertLess(selection.index('root_uuid'),selection.index('verify_fs_tools'))
        self.iso('FS_KIT=/tmp/foreign;release_fs_tools',ok=False)

    def test_new_filesystem_tools_use_their_own_libraries(self):
        with tempfile.TemporaryDirectory() as td:
            p=Path(td)
            lib=p/'root/usr/lib/x86_64-linux-gnu'
            lib.mkdir(parents=True)
            loader=lib/'ld-linux-x86-64.so.2'
            loader.write_text('#!/bin/bash\nprintf "%s\\n" "$@"\n')
            loader.chmod(0o700)
            out=self.iso('FS_KIT=$1;fs_tool e2fsck -fn /fixture',td)
            self.assertEqual(out.splitlines(),['--library-path',str(lib),str(p/'root/usr/sbin/e2fsck'),'-fn','/fixture'])


    def test_ubuntu_runtime_is_conditional(self):
        with tempfile.TemporaryDirectory() as td:
            release=Path(td)/'os-release'
            release.write_text('ID=ubuntu\n')
            for version,expected in [('1:6.2+dfsg-1',True), ('7.2.22',True), ('1:8.2',False),
                                     ('1:10.2.1',False),('(none)',False),('x',False),('',False)]:
                self.fake(ISO+'\nubuntu_runtime_for auto x86_64 bios gtk "$1" "$2"',str(release),version,ok=expected)
            for args in [('apt','x86_64','bios','gtk'), ('auto','aarch64','uefi','gtk'),
                         ('auto','x86_64','bios','curses'), ('auto','x86_64','uefi','gtk')]:
                self.fake(ISO+'\nubuntu_runtime_for "$@" 1:6.2',*args,str(release),ok=False)
            release.write_text('ID=debian\n')
            self.fake(ISO+'\nubuntu_runtime_for auto x86_64 bios gtk "$1" 1:6.2',str(release),ok=False)

    def test_newer_guest_uses_bounded_disk_and_temporary_tools(self):
        body=r"""
ARCH=x86_64; MACHINE=pc; MODERN=1; FIRMWARE=bios; DISPLAY_MODE=gtk
CPUS=1; RAM=1408; TARGET=/fixture; VT=2; HEAD_DEV=/fixture-head
LOG=$1; simulated_status=$3; BOX=/scratch; INNER=/bootflow; DATA=$BOX$INNER
QEMU_BIN=/usr/bin/qemu-system-x86_64
head_guard(){ :; }
sync(){ :; }
runtime_mount(){ echo "on $1" >> "$LOG/mounts"; }
runtime_unmount(){ echo "off $1" >> "$LOG/mounts"; }
tool(){ if [[ $1 == sh ]];then echo /usr/bin/Xorg;else printf '%s\n' "$@" >"$LOG/args";return "$simulated_status";fi; }
guest "$2"
"""
        for phase in ('install','test'):
            for rc in ('0','1'):
                with self.subTest(phase=phase,rc=rc), tempfile.TemporaryDirectory() as td:
                    self.iso(body,td,phase,rc,ok=rc=='0')
                    cmd=(Path(td)/'args').read_text()
                    self.assertIn('xinit\n/usr/sbin/chroot\n/bootflow/runtime\n/usr/bin/qemu-system-x86_64\n',cmd)
                    self.assertIn('sdl,gl=off',cmd)
                    self.assertIn('/fixture-head,format=raw',cmd)
                    self.assertNotIn('/fixture,',cmd)
                    self.assertIn('restrict=on',cmd)
                    self.assertEqual('snapshot=on' in cmd,phase=='test')
                    self.assertEqual('/bootflow/source.iso' in cmd,phase=='install')
                    self.assertEqual((Path(td)/'mounts').read_text().splitlines(),['on '+phase,'off '+phase])

    def test_runtime_mounts_only_install_media_for_installation(self):
        body=r"""
BOX=$1; DATA=$BOX/bootflow
runtime_verify(){ :; }
mountpoint(){ return 1; }
mount(){
    echo "mount $*" >> "$BOX/log"
    if [[ $2 == "$DATA/source.iso" ]];then
        # Ordinary temporary files emulate the identity of a read-only bind mount.
        unlink "$3"
        ln "$2" "$3"
    fi
}
umount(){ echo "umount $*" >>"$BOX/log"; }
runtime_mount "$2"
runtime_unmount "$2"
"""
        for phase in ('install','test','unexpected'):
            with tempfile.TemporaryDirectory() as td:
                root=Path(td).resolve()
                q=root/'bootflow/runtime'
                for folder in ['dev','proc','sys','tmp','bootflow']:
                    (q/folder).mkdir(parents=True)
                (q/'bootflow/source.iso').touch()
                (root/'bootflow/source.iso').write_bytes(b'test media')
                if phase=='unexpected':
                    (q/'dev').rmdir()
                    (q/'dev').symlink_to(q/'proc')
                self.fake(ISO+body,str(root),phase,ok=phase!='unexpected')
                if phase=='unexpected':
                    self.assertFalse((root/'log').exists())
                    continue
                entries=(root/'log').read_text()
                self.assertEqual('remount,bind,ro' in entries,phase=='install')
                self.assertEqual('source.iso' in entries,phase=='install')
                self.assertEqual(entries.count('umount '),5 if phase=='install' else 4)
                self.assertTrue(entries.endswith('umount '+str(q/'dev')+'\n'))


    def test_ubuntu_packages_are_isolated_and_verified(self):
        # Run the actual packaging functions against fake packages and commands.
        body=r"""
BOX=$1; DATA=$1/bootflow; LOG=$1; fixture_error=$2
tool(){
    if [[ $1 == mktemp ]];then mkdir "$BOX/tmp/bfapt.abcdef12";echo /tmp/bfapt.abcdef12; return;fi
    [[ $1 == apt-get ]] || return 55
    printf '%s\n' "$*" >> "$LOG/commands"
    if [[ $* == *" install "* ]]; then
        [[ $fixture_error == good ]] || return 8
        touch "$BOX/tmp/bfapt.abcdef12/cache/archives/qemu.deb"
    fi
}
dpkg-deb(){ [[ $1 == -x && $3 == "$DATA/runtime" ]] && echo unpacked > "$LOG/unpacked"; }
runtime_verify(){ [[ -s $LOG/unpacked ]]; }
prepare_runtime
"""
        for simulated in ('good','bad'):
            with tempfile.TemporaryDirectory() as td:
                root=Path(td)
                for directory in ('usr/share/keyrings','tmp','etc/apt','bootflow'):
                    (root/directory).mkdir(parents=True)
                (root/'usr/share/keyrings/ubuntu-archive-keyring.gpg').write_bytes(b'fixture')
                lists=root/'etc/apt/sources.list'
                lists.write_text('deb http://mirror.example.org/ubuntu/ example main\n')
                self.fake(ISO+body,str(root.resolve()),simulated,ok=simulated=='good')
                self.assertEqual(lists.read_text(),'deb http://mirror.example.org/ubuntu/ example main\n')
                calls=(root/'commands').read_text().splitlines()
                self.assertIn('--download-only',calls[1])
                for line in calls:
                    self.assertIn('Dir::State::status=/tmp/bfapt.abcdef12/empty',line)
                    self.assertIn('AllowUnauthenticated=false',line)
                    self.assertIn('AllowInsecureRepositories=false',line)
                self.assertIn('signed-by=/usr/share/keyrings/ubuntu-archive-keyring.gpg] https://mirror.example.org/ubuntu ',
                              (root/'tmp/bfapt.abcdef12/ubuntu.list').read_text())
                self.assertEqual((root/'unpacked').exists(),simulated=='good')


    def test_kernel_selection(self):
        with tempfile.TemporaryDirectory()as name:
            root=Path(name)
            (root/'boot').mkdir()
            self.iso('detect_kernel "$1"',name,ok=False)
            for index,version in enumerate(("5.15.99-lab","6.12.24-mock")):
                (root/'lib/modules'/version).mkdir(parents=True)
                (root/'boot'/('vmlinuz-'+version)).write_text("fixture")
                output=self.iso('detect_kernel "$1"',name,ok=not index)
                if not index:
                    self.assertEqual(output.strip(),version)

    def test_loop_boundaries(self):
        code=r"""
cat() {
    case $1 in
        */backing_file) echo "$back" ;;
        */offset) echo "$off" ;;
        */sizelimit) echo "$limit" ;;
        *) return 1 ;;
    esac
}
blockdev() {
    case $1 in
        --getsize64) echo "$fake_bytes" ;;
        --getro) echo "$ro" ;;
        *) return 1 ;;
    esac
}
TARGET=/dev/fixture; back=$TARGET; off=0; fake_bytes=1234; limit=1234; ro=0
"""
        for change in (':','back=/dev/other','off=4096','fake_bytes=5','limit=0','ro=1'):
            with self.subTest(change=change):
                self.iso(code+change+'\nloop_guard /dev/loop7 0 1234',ok=change==':')

    def test_target_discovery(self):
        stub=r"""
lsblk(){ printf '%s\n' "$devices"; }
devices=$1
choose_target
echo "device=$TARGET"
"""
        junk='/dev/zram0 disk 0 0 1000\n/dev/sr0 rom 1 0 100\n/dev/loop1 loop 0 0 4096\n/dev/nbd0 disk 0 0 99\n/dev/sdb disk 0 1 10'
        a='/dev/nvme0n1 disk 0 0 42949672960'
        self.assertIn('device=/dev/nvme0n1',self.iso(stub,junk+'\n'+a))
        self.iso(stub,junk,ok=False)
        self.iso(stub,junk+'\n'+a+'\n/dev/sda disk 0 0 42949672960',ok=False)

    @staticmethod
    def disk_image(length=5*1024**2, gpt=False):
        b=bytearray(length)
        b[510:512]=b'\x55\xaa'
        b[450]=238 if gpt else 131
        offset=1 if gpt else 128
        struct.pack_into('<II',b,454,offset,len(b)//512-offset)
        if gpt:
            b[512:520]=b'EFI PART'
            struct.pack_into('<Q',b,544,len(b)//512-1)
        b[-8:]=b'raw file'
        return bytes(b)

    @staticmethod
    def tar_disk(blob,mode='w:xz',extra=False):
        out=io.BytesIO()
        with tarfile.open(fileobj=out,mode=mode) as tf:
            for i in range(1+extra):
                ent=tarfile.TarInfo(name='disk'+str(i)+'.raw')
                ent.size=len(blob)
                tf.addfile(ent,io.BytesIO(blob))
        return out.getvalue()

    def transfer_case(self,src,expected=None,sha=None,capacity=6*1024**2,replacement=None):
        with tempfile.TemporaryDirectory()as td:
            d=Path(td)
            (d/'in').write_bytes(src)
            (d/'out').write_bytes(b'')
            if replacement is not None:
                (d/'second').write_bytes(replacement)
            body=r"""
JOB=$1;TOTAL=$2;EXPECT=$3;RAW_SOURCE=$1/in
raw_source | raw_filter probe
printf 'PROBED\n'
if [[ -e $1/second ]]; then RAW_SOURCE=$1/second; fi
raw_transfer "$1/out"
"""
            result=self.fake(ISO+body,td,str(capacity),sha if sha!=None else hashlib.sha256(src).hexdigest(),ok=expected is not None)
            out=(d/'out').read_bytes()
            if expected is None:
                if replacement is None:
                    self.assertNotIn('PROBED',result)
                    self.assertEqual(out,b'')
                return out
            self.assertIn('PROBED',result)
            self.assertEqual(out,expected)
            size,table,raw_h,src_h=(d/'metadata').read_text().strip().split()
            self.assertEqual(int(size),len(out))
            self.assertEqual(table,'gpt' if out[512:520]==b'EFI PART' else 'dos')
            self.assertEqual(raw_h,hashlib.sha256(out).hexdigest())
            self.assertEqual(src_h,hashlib.sha256(src).hexdigest())
            self.assertEqual(len((d/'blocks').read_bytes()),32*((len(out)+4194303)//4194304))

    def test_real_streams_and_dd_into_regular_file(self):
        disk=self.disk_image()
        for src in (disk,gzip.compress(disk),lzma.compress(disk),bz2.compress(disk),self.tar_disk(disk),self.tar_disk(disk,'w:gz')):
            with self.subTest(download=len(src)):
                self.transfer_case(src,disk)
        self.transfer_case(disk,disk,sha='')
        gpt=self.disk_image(gpt=True)
        self.transfer_case(gpt,gpt)

    def test_bad_stream_stops_before_dd(self):
        disk=self.disk_image()
        self.transfer_case(disk,sha='f'*64)
        self.transfer_case(gzip.compress(disk),capacity=1024**2)
        self.transfer_case(disk[:-12])
        self.transfer_case(self.tar_disk(disk,extra=True))
        self.transfer_case(lzma.compress(disk)[:-20])
        self.transfer_case(gzip.compress(disk)[:-1])
        for marker in (b'<html>not a disk',b'QFI\xfb',b'KDMV',b'vhdxfile'):
            self.transfer_case(marker+bytes(1024**2))
        hybrid=bytearray(disk)
        hybrid[32769:32774]=b'CD001'
        self.transfer_case(bytes(hybrid))

    def test_changed_transfer_blocks(self):
        disk=self.disk_image()
        changed=bytearray(disk)
        changed[-1]^=1
        out=self.transfer_case(disk,replacement=bytes(changed))
        self.assertEqual(out,disk[:4194304])
        changed[512]^=1
        out=self.transfer_case(disk,replacement=bytes(changed))
        self.assertEqual(out,b'')


    def test_protected_last_root_only(self):
        # A valid ext4 superblock alone does not establish that this is a root.
        fragment=ISO[ISO.index('fs_tool() {'):ISO.index('check_ext4() {')]
        fragment=fragment.replace('-b $dev','-f $dev')
        fixture=r"""
blkid() { if [[ $3 == TYPE ]];then echo "$typ";else echo 12345678-1111-2222-3333-0123456789ab;fi; }
debugfs(){ printf '%s\n' "$fstab"; }
fstab=$2;typ=$3
root_uuid "$1"
"""
        ok='UUID=12345678-1111-2222-3333-0123456789ab / ext4 defaults 0 1'
        with tempfile.TemporaryDirectory()as td:
            f=Path(td)/'mock'
            f.write_bytes(b'example')
            for fs,line,accept in [
                ('ext4',ok,True),('ext4',ok+'\n'+ok,False),('ext4',ok.replace(' / ',' /media/data '),False),
                ('ext4','# '+ok,False),('ext4',ok.replace('12345678','87654321'),False),
                ('crypto_LUKS',ok,False),('LVM2_member',ok,False),('xfs',ok,False),('btrfs',ok,False)]:
                with self.subTest(fs=fs,line=line):
                    self.fake('set -euo pipefail\n'+fragment+fixture,str(f),line,fs,ok=accept)

    def test_setup_is_automatic_and_dry_run_does_not_write(self):
        before=ISO[ISO.index('preflight() {'):ISO.index('confirm() {')]
        for forbidden in ['mkfs.ext4 ', ' dd ', ' mount ', 'losetup --find','apt-get update','resize2fs ']:
            self.assertIsNone(re.search(r'(?m)^\s*'+re.escape(forbidden.strip())+r'\s+(?!-n )',before))
        for entry,expected in [("bf.iso", "iso"), ("bf.img.gz","raw")]:
            result=self.example('https://example.invalid/'+entry)
            self.assertIn('RESULT '+expected,result)

    def test_reclaim_five_gib_uses_new_partition_size(self):
        # Reproduce the 40 GiB BIOS layout. No device utilities or raw disks.
        table = dict(label='dos', id='0x00011122', device='/fixture',
                     unit='sectors', sectorsize=512, partitions=[
                         dict(node='/fixture1', start=2048, size=192512, type='83', bootable=True),
                         dict(node='/fixture2', start=194560, size=73205760, type='83')])
        image = lambda t: json.dumps(dict(partitiontable=t))
        after = copy.deepcopy(table)
        after['partitions'][1]['size'] = 83691520
        body = r"""
py=$(type -P python3); awkbin=$(type -P awk); PATH=/nonexistent
python3(){ "$py" "$@"; }
awk(){ "$awkbin" "$@"; }
fixture=$1; before=$2; after=$3; fault=$4
TARGET=/fixture; TOTAL=$((40*GIB)); TAIL=1; layout
RECLAIM=2; PART_UUID=checked; PART_START=194560; PART_SIZE=73205760
disk_guard(){ geometry; }
mktemp(){ printf '%s\n' "$fixture"; }
lsblk(){ [[ $2 == PKNAME && $3 == /fixture2 ]] && echo fixture; }
root_uuid(){ if [[ -e $fixture/written ]] && [[ $fault == uuid ]]; then echo changed; else echo checked;fi; }
blockdev(){
    [[ $1 == --getsize64 && $2 == /fixture2 ]] || return 10
    if [[ -e $fixture/written ]];then echo $((83691520*512));else echo $((73205760*512));fi
}
dd(){ [[ $* == "if=/fixture bs=446 count=1 status=none" ]] || return 11
      if [[ -e $fixture/written ]] && [[ $fault == mbr ]];then echo mismatch;else echo stable;fi; }
sha256sum(){ local val;read -r val;echo "$val"; }
check_ext4(){ [[ $1 == /fixture2 && $fault != dirty ]]; }
sfdisk(){
    case $1 in
        --json) if [[ -e $fixture/written ]];then echo "$after";else echo "$before";fi ;;
        --dump) echo table ;;
        *) local line flag=no
           if [[ $1 == --no-act ]];then flag=yes;shift;fi
           [[ $* == "--wipe never --wipe-partitions never -N 2 /fixture" ]] || return 12
           read -r line
           [[ $line == "start=194560, size=83691520" ]] || return 13
           if [[ $flag == yes ]];then echo preview >"$fixture/previewed";else
             [[ -e $fixture/previewed ]] || return 14
             echo update >"$fixture/written"
           fi ;;
    esac
}
sync(){ :; };udevadm(){ [[ $1 == settle ]]; }
resize2fs(){ [[ $1 == /fixture2 && -e $fixture/written ]] && echo resize >"$fixture/resized"; }
e2fsck(){ [[ $* == "-fn /fixture2" && -f $fixture/resized ]]; }
dumpe2fs(){
    [[ $* == "-h /fixture2" ]] || return 15
    if [[ $fault == noresize ]];then echo 'Block count: 9150720';else echo 'Block count: 10461440';fi
    echo 'Block size: 4096'
}
grow_root
"""
        for mode in ('ok', 'dirty', 'wrong-start', 'first-partition', 'uuid', 'mbr', 'noresize'):
            with self.subTest(mode=mode), tempfile.TemporaryDirectory() as name:
                directory = Path(name)
                t = copy.deepcopy(after)
                if mode == 'wrong-start':
                    t['partitions'][1]['start'] += 1
                if mode == 'first-partition':
                    t['partitions'][0]['size'] += 1
                out = self.fake(ISO+body, name, image(table), image(t), mode, ok=mode == 'ok')
                self.assertEqual('5120 MiB returned' in out, mode == 'ok')
                self.assertEqual((directory / 'written').exists(), mode != 'dirty')
                self.assertEqual((directory / 'resized').exists(), mode in ('ok', 'noresize'))


    def test_growth_boundaries_and_opt_out(self):
        for count in (6,8,35,40,64,96,255,300,750,1024):
            result=self.example('5G',total=count)
            self.assertIn(f'RESULT iso {count*G} {(count-5)*G} {5*G} {(count-5)*G}',result)
        self.assertIn('leave',self.example('5G','--keep-free').lower())
        self.assertIn(f'{8*G} {8*G} {8*G}',self.example('https://example.org/app.iso','8G',total=16))
        self.example('5G',total=5,ok=False)
        self.example('--boot-size','5G','--workdir','/tmp',ok=False)

    def test_last_partition_must_be_primary(self):
        tbl=dict(device='/dev/loop6',unit='sectors',label='dos',sectorsize=512,partitions=[
             dict(node='/dev/loop6p1',start=2048,size=194560,type='ef'),
             dict(node='/dev/loop6p2',start=196608,size=73203712,type='83')])
        body=ISO+'\nlast_extent /dev/loop6 37580963840 <<<"$1"'
        self.assertIn('/dev/loop6p2 2 196608 73203712',self.fake(body,json.dumps({'partitiontable':tbl})))
        for kind in ['5','f','85','ee']:
            t=copy.deepcopy(tbl);t['partitions'][0]['type']=kind
            self.fake(body,json.dumps({'partitiontable':t}),ok=False)


    def test_shared_overlay_mount_identity(self):
        # OverlayFS file st_dev may belong to a layer rather than its mount.
        body=ISO.split("load_workspace() {",1)[1].split("resume_install() {",1)[0]
        self.assertIn('findmnt -n -o ID -T "$BOX"',body)
        self.assertIn('findmnt -n -o ID -T "$DATA/source.iso"',body)
        self.assertIn('same "$(findmnt',body)
        self.assertNotIn("stat -c %d",body)

    def test_resume_is_separate_from_fresh_install(self):
        example=['--resume','/mnt/bootflow.Aa012345','--target','/dev/example','--sha256','b'*64]
        self.assertIn('RESULT iso',self.example(*example))
        for flags in [example[:2],example[:4],example+['--workdir','/x'],example+['--tools','native'],
                      example+['https://example.org/other.iso'],example+['--zram','1G'],
                      example+['--format','raw'],['--resume','/mnt/bootflow.../usr']+example[2:]]:
            self.example(*flags,ok=False)
        core=ISO.split('if [[ -n $RESUME ]]; then\n        resume_install',1)[1].split('return',1)[0]
        self.assertIn('inspect_install',core)
        self.assertIn('finish_iso',core)
        self.assertNotIn('prepare_job',core)
        self.assertNotIn('guest install',core)
        self.assertNotIn('mkfs',core)

    def test_cancelling_cleanup_preserves_the_recovery_mappings(self):
        body = r"""
BOOT_OK=1; TAIL=1; STAGE=5368709120;RECLAIM=1
sync(){ :; }
head_guard(){ echo guarded; }
confirm(){ echo "review $1";die 'cancelled'; }
detach_loop(){ echo detached;exit 47; }
umount(){ echo unmounted;exit 48; }
finish_iso
"""
        out=self.iso(body,ok=False)
        self.assertIn("review CLEAR STAGE",out)
        self.assertNotIn("detached",out)
        self.assertNotIn("unmounted",out)

    def test_installer_budget_is_adaptive_without_fixed_iso_names(self):
        for total,compressed,available,expected in [
            (1936,0,1641,1536), (1936,1023,1641,1664),
            (1936,977,1641,1664), (1936,977,830,1536),
            (1024,0,760,704), (8192,0,7640,4096), (1536,0,1312,1216)]:
            with self.subTest(memory=total,compressed=compressed):
                out=self.iso('plan_guest_ram "$@";echo "$RAM"',str(total),str(compressed),str(available))
                self.assertEqual(int(out),expected)
        self.iso('RAM=1664;available_ram(){ echo 1641; };check_guest_ram 1936 1023')
        self.iso('RAM=1664;available_ram(){ echo 1641; };available_zram(){ echo 0; };check_guest_ram 1936',ok=False)
        job=ISO.split('prepare_job() {',1)[1].split('guest() {',1)[0]
        self.assertLess(job.index('swapon '),job.index('check_guest_ram'))
        self.assertLess(job.index('check_guest_ram'),job.index('mkfs.ext4'))

    def test_guest_never_borrows_an_entire_rescue_machine(self):
        self.iso(r"""
for m in 768 1024 1536 1920 1936 2048 2688 3072 4096 8192;do
    for z in 0 128 511 512 960 1023;do
        plan_guest_ram "$m" "$z" "$m"
        (( RAM <= 4096 && RAM % 64 == 0 && RAM+256 <= m ))
        if (( z < 512 ));then (( RAM+320 <= m ));fi
    done
done
""")

    def test_optical_retry_requires_verified_retained_session(self):
        base=['--resume','/mnt/bootflow.Aa012345','--target','/dev/example','--sha256','a'*64]
        self.example('--retry-installer',ok=False)
        self.example(*base[:-2],'--retry-installer',ok=False)
        self.example(*base,'--retry-installer','--rebuild-initrd','2',ok=False)
        self.assertIn('RESULT iso',self.example(*base,'--retry-installer','--memory','1664'))
        self.iso('RAM=1664;awk(){ if [[ $2 == /proc/swaps ]];then echo 900;else echo 1680;fi;};check_guest_ram 1936')
        self.iso('RAM=1664;awk(){ echo 128; };check_guest_ram 1936',ok=False)
        self.iso('RAM=3200;awk(){ echo 1000; };check_guest_ram 2048',ok=False)
        self.iso('RAM=1536;check_guest_ram 1936')
        self.assertIn("confirm 'RETRY INSTALLER'",ISO)
        body=ISO.split('retry_media() {')[1].split('\n}',1)[0]
        self.assertLess(body.index('head_guard'),body.index('detach_loop'))
        self.assertLess(body.index('map_head install'),body.index('guest install'))

    def test_root_probe_authenticates_before_replaying_journal(self):
        src=ISO[ISO.index('probe_repair_root() {'):ISO.index('acquire_lock() {')]
        with tempfile.TemporaryDirectory() as tmp:
            fixture=Path(tmp)
            conf=fixture/'etc/fstab'
            conf.parent.mkdir()
            fstab='UUID=12345678-1234-1234-1234-1234567890ab / ext4 defaults 0 1\n'
            helpers=r"""
set -eu
die(){ echo "$1" >&2;exit 1; }
same(){ [[ $1 == "$2" ]] || die mismatch; }
root_uuid(){ return 1; }
blkid(){ if [[ $3 == TYPE ]];then echo ext4;else echo 12345678-1234-1234-1234-1234567890ab;fi; }
mktemp(){ echo "$fixture"; }
mount(){ [[ $4 == ro,noload,nosuid,nodev,noexec && $5 == /dev/probe ]] && [[ $result != busy ]]; }
findmnt(){ echo /dev/probe; }
umount(){ [[ $result != held ]]; }
rmdir(){ :; }
fixture=$1;result=$2
"""
            for what,accept in [('ok',True),('wrong',False),('dup',False),('busy',False),('held',False),('link',False)]:
                if conf.exists()or conf.is_symlink():conf.unlink()
                if what=='link':
                    (fixture/'outside').write_text(fstab);conf.symlink_to(fixture/'outside')
                elif what=='wrong':conf.write_text(fstab.replace(' / ',' /data '))
                else:conf.write_text(fstab*2 if what=='dup' else fstab)
                self.fake(helpers+src+'\nprobe_repair_root /dev/probe',tmp,what,ok=accept)
        repair=ISO.split('repair_initrd() {')[1].split('\n}',1)[0]
        self.assertLess(repair.index('probe_repair_root'),repair.index('check_ext4'))
        self.assertLess(repair.index('check_ext4'),repair.index('same "$(root_uuid'))
        self.assertLess(repair.index('same "$(root_uuid'),repair.index('build_initrd'))



if __name__ == "__main__":
    unittest.main(verbosity=2)
