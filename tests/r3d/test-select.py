import subprocess as sp, tempfile
from pathlib import Path as P
real=(P(__file__).resolve().parents[2] / "source/r3d/h2-root-select.sh").read_text()
# Only use temporary files. Substitute all device operations.
shim=r'''
h2_dev=$PWD/dev
h2_root=$PWD/root
h2_sys=$PWD/sys
h2_make_node() { :; }
mount() { echo mount; [ "$CUR" = 2 ] || [ "$FAULT" != mount ]; }
umount() { echo umount; [ "$FAULT" != unmount ]; }
h2-ubi() {
  echo "helper $1 $3"
  case "$1" in
    check) [ "$3" = 2 ] || [ "$FAULT" != blank ];;
    attach)
      CUR=$3
      [ "$CUR" = 2 ] || [ "$FAULT" != attach ] || return 1
      mkdir "$h2_sys/class/ubi/ubi0" || return 1
      echo "$CUR" >"$h2_sys/class/ubi/ubi0/mtd_num"
      if [ "$FAULT" = ro ] && [ "$CUR" = 5 ]; then echo 1; else echo 0; fi > "$h2_sys/class/ubi/ubi0/ro_mode"
      ;;
    block) [ "$CUR" = 2 ] || [ "$FAULT" != block ];;
    unblock) [ "$FAULT" != unblock ];;
    detach)
      [ "$FAULT" != detach ] || return 1
      mv "$h2_sys/class/ubi/ubi0" "$h2_sys/class/ubi/old$CUR"
      ;;
    *) exit 99;;
  esac
}
export INITRAMFS=1
if h2_select_root; then echo "SUCCESS $h2_selected $INITRAMFS.";else echo STOP; fi
'''
def test(fault,expected,manual=False):
 with tempfile.TemporaryDirectory() as d:
  def put(name,value,mode=0o644):
   path=P(d)/name;path.parent.mkdir(parents=True,exist_ok=True)
   path.write_text(str(value)+'\n');path.chmod(mode)
  put("sys/class/misc/ubi_ctrl/dev","10:5")
  for i,lab,off,size in [(2,"ubi",42,24),(5,"h2-internal",96,156)]:
   for k,v in dict(dev="1:1",name=lab,offset=off<<20,size=size<<20,erasesize=131072,writesize=2048,flags="0x400").items():
    put("sys/class/mtd/mtd%d/%s"%(i,k),"999" if ((i==5 and k==fault) or fault=="both" and k=="size") else v)
  for i,lab in enumerate(["rootfs","rootfs_data"]):
   for k,v in dict(name=lab,corrupted=0,upd_marker=0,type="dynamic",usable_eb_size=126976,reserved_ebs=820 if i else 384).items():
    put("sys/class/ubi/ubi0_%s/%s"%(i,k),1 if k==fault and k!="name" else v)
  for a in ["sbin/init","sbin/mount_root","etc/openclash/core/clash_meta","usr/lib/lua/luci/i18n/base.zh-cn.lmo"]:
   if a!=fault:put("root/"+a,"ok",0o755)
  if fault not in ("marker","detach","unblock","unmount"):put("root/etc/h2-internal-root-id","H2-INTERNAL-156-SMP-R1")
  out=sp.run(['/bin/bash','-c',real+'\n'+shim],env={'FAULT':fault,'PATH':'/bin:/usr/bin'},input='2\n' if manual else '\n',capture_output=True,text=True,cwd=d,timeout=5,check=True).stdout
  assert out.rstrip().endswith('SUCCESS mtd%d .'%expected if expected else 'STOP'),(fault,out)
  if not expected and fault in ('detach','unblock','unmount'): assert 'helper attach 2' not in out
  if expected==2 and 'helper attach 5' in out and fault!='attach':assert out.index('helper detach')<out.index('helper attach 2')
  if manual:assert 'checking mtd5' not in out
  if fault in ('blank','offset','size','flags','name','writesize','erasesize'):assert 'helper attach 5' not in out
  print('PASS',fault or 'normal',expected)
test('',5)
test('forced',2,True)
for case in 'name offset size flags erasesize writesize blank attach ro block mount marker etc/openclash/core/clash_meta usr/lib/lua/luci/i18n/base.zh-cn.lmo'.split():test(case,2)
for case in 'both corrupted upd_marker type usable_eb_size reserved_ebs sbin/init sbin/mount_root unmount unblock detach'.split():test(case,0)
