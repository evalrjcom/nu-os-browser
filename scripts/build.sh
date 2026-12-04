#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .cache dist/runtime dist/images
version=0.7.7.0-9262-g11397828
base="https://builds.kolibrios.org/ci/$version/en_US/kolibrios-$version-en_US"
fetch(){ curl --fail --location --retry 3 --proto '=https' --output "$2" "$1"; }
fetch "$base.img" .cache/original.img
echo 'bb2f22cdc0eb707227769ecbbd6157d68ef2602810559e887a171e02df6eeba6  .cache/original.img' | sha256sum -c -
cp .cache/original.img dist/images/kolibri.img
img=dist/images/kolibri.img
mdir -i "$img" ::
mmd -i "$img" ::/NUOS
mcopy -i "$img" overlay/NUOS/README.TXT ::/NUOS/README.TXT
if [[ -d overlay/NUOS/APPS ]]; then
  mcopy -s -i "$img" overlay/NUOS/APPS ::/NUOS/
fi
if [[ -f overlay/AUTORUN.DAT ]]; then
  mdir -i "$img" ::/CONFIG/AUTORUN.DAT
  mcopy -o -i "$img" overlay/AUTORUN.DAT ::/CONFIG/AUTORUN.DAT
fi
mdir -i "$img" ::/NUOS
# NetSurf Edition: preserve the upstream CD boot configuration and bundle the
# actual native package, not the small online installer.
fetch "$base.iso" .cache/original.iso
echo 'aa3a8ac25956eac90be90cf27084f80e16c03f133929f3ddbb1678c2022cadbf  .cache/original.iso' | sha256sum -c -
fetch https://ftp.kolibrios.org/users/Leency/netsurf/netsurf.zip .cache/netsurf.zip
sha256sum .cache/netsurf.zip > dist/images/netsurf-package.sha256
# The upstream .zip filename may contain a different archive format.
file .cache/netsurf.zip
rm -rf .cache/netsurf-extracted .cache/netsurf-cd
mkdir .cache/netsurf-extracted
# 7z detects the actual format. Validate listing before extraction.
7z l -t7z -slt .cache/netsurf.zip > .cache/netsurf-list.txt
python3 - <<'PY'
from pathlib import PurePosixPath, Path
listing=Path('.cache/netsurf-list.txt').read_text(errors='replace').split('----------',1)[1]
total=0
for line in listing.splitlines():
    if line.startswith('Path = '):
        p=PurePosixPath(line[7:].replace(chr(92),'/'))
        assert not p.is_absolute() and '..' not in p.parts and not any(':' in x for x in p.parts), 'Unsafe path'
    if line.startswith('Size = '): total+=int(line[7:] or 0)
    if line.startswith(('Symbolic Link = ','Hard Link = ')): raise ValueError('Links not supported')
assert total < 80*1024*1024, 'Package exceeds extraction limit'
PY
7z x -t7z -y -o.cache/netsurf-extracted .cache/netsurf.zip
python3 - <<'PY'
from pathlib import Path
import shutil
root=Path('.cache/netsurf-extracted')
assert not any(p.is_symlink() for p in root.rglob('*')), 'Unexpected link'
candidates=[p for p in root.rglob('*') if p.is_file() and p.name.lower() in ('netsurf','netsurf.kex','netsurf.exe')]
assert len(candidates)==1, 'Expected exactly one native NetSurf executable'
exe=candidates[0]
with exe.open('rb') as f: magic=f.read(64)
print('NetSurf candidate:', exe, 'size:', exe.stat().st_size, 'header:', magic.hex(), flush=True)
# Preserve the upstream executable exactly, including alternative native packers.
# The upstream archive is the same package used by the official KolibriOS launcher.
# Runtime compatibility must be established by a guest launch test, not a magic heuristic.
assert magic[:8] in (b'MENUET00',b'MENUET01',b'MENUET02') or magic[:4]==b'KPCK', 'Unexpected native executable header'
assert exe.stat().st_size > 32768, 'NetSurf appears to be only a launcher stub'
shutil.copytree(exe.parent,'.cache/netsurf-cd')
target=Path('.cache/netsurf-cd')/exe.name
if target.name!='netsurf': target.rename(target.with_name('netsurf'))
PY
iso=dist/images/kolibri.iso
rm -f "$iso"
xorriso -indev .cache/original.iso -report_el_torito plain
# Use a visible boot image instead of attempting to replay the hidden loader.
# -joliet on: xorriso omits Joliet by default, leaving only upper-cased/mangled
# ISO 9660 names for guests that do not read Rock Ridge.
xorriso -indev .cache/original.iso -outdev "$iso" \
  -joliet on \
  -map .cache/netsurf-cd /netsurf -map overlay/NUOS /NUOS \
  -map "$img" /nuosboot.img \
  -boot_image any discard \
  -boot_image any bin_path=/nuosboot.img \
  -boot_image any cat_path=/nuosboot.cat \
  -boot_image any emul_type=diskette
xorriso -indev "$iso" -report_el_torito plain > .cache/boot-report.txt
cat .cache/boot-report.txt
grep -E 'El Torito boot img.*BIOS.*y' .cache/boot-report.txt
# Re-extract executable and compare bytes: never publish a stub as NetSurf.
rm -f .cache/verify-netsurf
xorriso -osirrox on -indev "$iso" -extract /netsurf/netsurf .cache/verify-netsurf
cmp .cache/netsurf-cd/netsurf .cache/verify-netsurf
# Fail the build if the Joliet descriptor (type 2 + CD001) is missing.
python3 - <<'PY'
with open('dist/images/kolibri.iso','rb') as f:
    f.seek(16*2048)
    for _ in range(16):
        d=f.read(2048)
        assert d[1:6]==b'CD001' and d[0]!=255, 'ISO has no Joliet descriptor'
        if d[0]==2 and d[88:91] in (b'%/@',b'%/C',b'%/E'): break
    else: raise SystemExit('ISO has no Joliet descriptor')
PY
fetch https://api.github.com/repos/copy/v86/releases/tags/latest .cache/v86-release.json
for f in libv86.js v86.wasm; do
  url=$(jq -er --arg f "$f" '.assets[] | select(.name==$f) | .browser_download_url' .cache/v86-release.json)
  fetch "$url" "dist/runtime/$f"
  digest=$(jq -r --arg f "$f" '.assets[] | select(.name==$f) | .digest // empty' .cache/v86-release.json)
  if [[ "$digest" == sha256:* ]]; then echo "${digest#sha256:}  dist/runtime/$f" | sha256sum -c -; fi
done
fetch https://api.github.com/repos/copy/v86/commits/latest .cache/v86-commit.json
commit=$(jq -er '.sha' .cache/v86-commit.json)
for f in seabios.bin vgabios.bin; do
  fetch "https://raw.githubusercontent.com/copy/v86/$commit/bios/$f" "dist/runtime/$f"
done
cp index.html dist/
touch dist/.nojekyll
jq -n --arg sha "$(sha256sum "$iso" | cut -d' ' -f1)" --arg v "$version" --arg r "$commit" --arg floppy_sha "$(sha256sum "$img" | cut -d' ' -f1)" '{kind:"cdrom",sha256:$sha,floppy_sha256:$floppy_sha,kolibri:$v,v86:$r,edition:"NetSurf",netsurf_path:"/cd0/1/netsurf/netsurf"}' > dist/images/manifest.json
(cd dist && sha256sum runtime/* images/kolibri.img images/kolibri.iso > SHA256SUMS)
test -z "$(find dist -type f -size +192M -print)"
python3 - <<'PY'
from pathlib import Path
assert Path('dist/runtime/v86.wasm').read_bytes()[:4] == b'\x00asm'
assert Path('dist/images/kolibri.img').stat().st_size > 512
assert Path('dist/runtime/seabios.bin').stat().st_size > 0
assert Path('dist/runtime/vgabios.bin').stat().st_size > 0
PY
