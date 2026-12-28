"""Offline tests. Use ordinary temporary files only. No GRUB, block devices, or VM launches."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / "boot2rescue.sh"
S = SCRIPT.read_text(encoding="utf8")
ISO = S[S.index("set -Eeuo pipefail"):S.rindex('main "$@"')]


class RescueRecovery(unittest.TestCase):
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

    def test_remote_paste(self):
        # Use a fake prompt. No disk probe, download, or trusted links in logs.
        code = r"""
prompt_line(){ case $1 in IMAGE) IMAGE=$sample ;; BOOT_SIZE) BOOT_SIZE=5G ;; *) exit 81 ;; esac; }
sample=$1
setup_options
[[ $IMAGE == "$2" && $KIND == iso && $BOOT_SIZE == 5G ]] || exit 82
"""
        signed='https://example.org/boot.iso?value=a%20b&token=dummyprivate'
        for sample in (signed, ' '+signed, '  '+signed+'  '):
            self.assertNotIn('dummyprivate',self.fake(ISO+code,sample,signed))
        err=self.fake(ISO+code,signed[1:],signed,ok=False)
        self.assertIn('Missing initial h',err)
        self.assertNotIn('dummyprivate',err)
        for bad in ('http://example.org/a.iso','https://example.org/a b.iso',
                    'https://name:pw@example.org/a.iso',' https://example.org/a.iso\t',
                    ' /tmp/demo.iso', '   '):
            self.assertNotIn('dummyprivate',self.fake(ISO+code,bad,signed,ok=False))

    def test_paste_does_not_touch_paths_or_arguments(self):
        code = r"""
prompt_line(){ case $1 in IMAGE) IMAGE=$sample ;; BOOT_SIZE) BOOT_SIZE=5G ;; *) exit 81 ;; esac; }
sample=$1
IMAGE=$2
setup_options
[[ $IMAGE == "$sample" ]] || exit 82
"""
        path='/tmp/test image.iso'
        self.fake(ISO+code,path,'')
        value=' https://example.org/boot.iso'
        self.fake(ISO+code,value,value,ok=False)


    def test_stage_only_retry_never_forges_a_head_or_log(self):
        pre=ISO.split("    local proof=$JOB/log/install.log\n",1)[1].split("    BOX=$JOB/root;",1)[0]
        snippet=ISO+r"""
workspace_guard(){ echo workspace; }
disk_guard(){ echo disk; }
head_guard(){ echo head; }
space(){ echo "space $2"; }
unit(){
    local proof=$JOB/log/install.log
"""+pre+"""    echo "proof=$proof"
}
JOB=$1; RETRY_MEDIA=$2; HEAD_DEV=$3
unit
"""
        with tempfile.TemporaryDirectory() as tmp:
            d=Path(tmp)/"log";d.mkdir()
            self.fake(snippet,tmp,"0","",ok=False)
            self.assertEqual(self.fake(snippet,tmp,"1","").splitlines(),
                             ["disk","workspace","space 67108864","proof="+tmp+"/log/apt.log"])
            for n in ["install.log","test.log"]:
                p=d/n;p.symlink_to(d/"nothing")
                self.fake(snippet,tmp,"1","",ok=False);p.unlink()
                p.touch();self.fake(snippet,tmp,"1","",ok=False);p.unlink()
            self.assertEqual(self.fake(snippet,tmp,"1","head").splitlines(),["head","proof="+tmp+"/log/install.log"])
            self.assertFalse(list(d.iterdir()))
        self.assertIn('for path in "$DATA" "$DATA/source.iso" "$LOG" "$proof"; do',ISO)
        self.assertIn('[[ -f $DATA/source.iso && -f $proof && ! -e $JOB/guest && ! -L $JOB/guest ]]',ISO)

    def test_retained_media_still_checks_identity_before_mapping(self):
        snippet=r"""
check_source(){ echo digest; [[ $VERIFY == pass ]]; }
workspace_guard(){ echo workspace; }
disk_guard(){ echo disk; }
head_guard(){ echo head; }
detach_loop(){ echo detach; }
map_head(){ echo "map $1"; }
guest(){ echo "$1"; }
RESUME=/mnt/bootflow.A0123456; EXPECT=$1; RETRY_MEDIA=$2; HEAD_DEV=$3; VERIFY=$4
retry_media
"""
        self.assertEqual(self.iso(snippet,"hash","1","","pass").splitlines(),["digest","workspace","disk","map install","install"])
        self.assertEqual(self.iso(snippet,"hash","1","head","pass").splitlines(),["digest","head","detach","map install","install"])
        for args in (("hash","0","","pass"),("","1","","pass"),("hash","1","","fail"),("hash","1","head","fail")):
            self.assertNotIn("map install",self.iso(snippet,*args,ok=False))


    def test_resume_target_identity_rechecked_with_lock(self):
        source=ISO.replace('local lock=/run/bootflow-install.lock ','local lock=$private_lock ')
        body=r"""
flock(){ echo LOCK; }
load_workspace(){ echo LOAD; HEAD_DEV=$on_lock; STAGE_UUID=$uuid; }
confirm(){ printf 'CONFIRMED %s\n' "$1"; exit 0; }
private_lock=$1; HEAD_DEV=$2; on_lock=$3; RETRY_MEDIA=$4
STAGE_UUID=stamp; uuid=$5; HEAD=37580963840
resume_install
"""
        with tempfile.NamedTemporaryFile() as lock:
            def run(a,b,retry="1",uid="stamp",ok=False):
                return self.fake(source+body,lock.name,a,b,retry,uid,ok=ok)
            for old,new in (("",""),("/dev/loop7","/dev/loop7")):
                log=run(old,new,ok=True)
                self.assertIn("LOCK\nLOAD\n",log)
                self.assertIn("CONFIRMED RETRY INSTALLER",log)
            for old,new,retry,uuid in (("", "", "0","stamp"),
                                       ("","/dev/loop7","1","stamp"),
                                       ("/dev/loop9","","1","stamp"),
                                       ("/dev/loop9","/dev/loop7","1","stamp"),
                                       ("","","1","other")):
                self.assertNotIn("CONFIRMED",run(old,new,retry,uuid))

    def transfer(self, codes, verified=True, bad=None, ok=True):
        # curl and workspace_guard are test doubles. No requests leave this machine.
        # The fixture uses normal private files, never sparse loopback devices.
        code=r"""
IMAGE='https://example.invalid/demo.iso?sign=DUMMY_PRIVATE'
DATA=$1; EXPECT=$2; series=$3
sleep(){ :; }
workspace_guard(){ echo GUARD; }
stat(){
    # Simulate Linux stat(1) on macOS as well.
    python3 -c 'import os,sys; s=os.stat(sys.argv[2]);print(s.st_size if sys.argv[1]=="%s" else s.st_nlink)' "$2" "$4"
}
curl(){
    local step=0 part=0 target= opt= max=
    if [[ -f $DATA/step ]];then read -r step <"$DATA/step";fi
    echo "$((step+1))" >"$DATA/step"
    while (( $# )); do
        opt=$1;shift
        case $opt in
         -q|--globoff|--location|--fail) ;;
         --max-filesize) max=$1;shift ;;
         --proto|--proto-redir) [[ $1 == =https ]] || return 90; shift ;;
         --speed-time|--speed-limit|--connect-timeout|--write-out) shift ;;
         --output) target=$1; shift ;;
         --continue-at) [[ $1 == - ]] || return 91;part=1;shift ;;
         --) [[ $# == 1 && $1 == "$IMAGE" ]] || return 92;shift ;;
         *) return 93;;
        esac
    done
    [[ $target == "$DATA/source.iso" && $max == 5242880 ]] || return 94
    read -r -a results <<<"$series"
    local result=${results[$step]:-95}
    printf 'STEP %s %s %s\n' "$step" "$result" "$part" >&2
    if (( result==0 && part ));then echo 206;elif (( result==22 ));then echo 403;else echo 200;fi
    if (( result==33 )); then return 33;fi
    if (( part==0 ));then [[ ! -s $target ]] || return 96;fi
    printf '[%s]' "$step" >>"$target"
    return "$result"
}
fetch_installer_iso 5242880
"""
        with tempfile.TemporaryDirectory() as work:
            f=Path(work)/"source.iso"
            other=Path(work)/"other"
            if bad:
                other.write_text("untouched")
                if bad=='slink': f.symlink_to(other)
                if bad=='link':os.link(other,f)
                if bad=='regular':f.write_text("retained")
            out=self.fake(ISO+code,work,"1"*64 if verified else "",codes,ok=ok)
            self.assertNotIn("DUMMY_PRIVATE",out)
            if bad:
                self.assertNotIn('STEP',out)
                self.assertEqual(other.read_text(),"untouched")
                if bad=='regular':self.assertEqual(f.read_text(),"retained")
            return out,f.read_text() if f.exists() else ""

    def test_download_resets_with_complete_digest(self):
        for status in (18,28,52,55,56,92):
            out,data=self.transfer(f"{status} 0")
            self.assertEqual(data,"[0][1]")
            self.assertIn("STEP 1 0 1",out)
        self.assertEqual(self.transfer("56 18 0")[1],"[0][1][2]")
        self.assertEqual(self.transfer("0")[1],"[0]")
        call=ISO[ISO.index("prepare_job() {"):ISO.index("guest() {")]
        self.assertLess(call.index("fetch_installer_iso"),call.index("sha256sum -c -"))
        self.assertLess(call.index("sha256sum -c -"),call.index("check_optical"))

    def test_unauthenticated_ranges_are_not_mixed(self):
        out,data=self.transfer("56 0",verified=False)
        self.assertEqual(data,"[1]")
        self.assertIn("STEP 1 0 0",out)
        out,data=self.transfer("56 33 0")
        self.assertEqual(data,"[2]")
        self.assertIn("STEP 1 33 1",out)
        self.assertIn("STEP 2 0 0",out)

    def test_iso_retries_terminate_and_do_not_bypass_errors(self):
        out,_=self.transfer("56 56 56 0",ok=False)
        self.assertEqual(out.count("STEP "),3)
        for rc in [22,23,33,60,63]:
            out,_=self.transfer(f"{rc} 0",ok=False)
            self.assertEqual(out.count("STEP "),1)
        for kind in ('slink','link','regular'):
            self.transfer("0",bad=kind,ok=False)

    def test_iso_completion_distinguishes_network_from_boot(self):
        # Execute the completion notices only. No tools, devices, or network.
        body=ISO.split('finish_iso() {',1)[1].split('\n}',1)[0]
        tail=body.split('lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINTS "$TARGET"\n',1)[1]
        out=self.iso('say(){ printf "%s\\n" "$1"; }\n'+tail)
        self.assertIn('network interface and IP',out)
        self.assertIn('QEMU',out)
        self.assertNotRegex(out,r'\b(eth0|ens[0-9]+)\b')
        self.assertTrue(out.rstrip().endswith('DONE. Exit rescue mode and boot the real disk.'))
