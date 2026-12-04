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
# Extract safely, retaining the package's full directory tree.
rm -rf .cache/netsurf-extracted .cache/netsurf-cd
python3 - <<'PY'
from pathlib import Path, PurePosixPath
import zipfile, stat, shutil
root=Path('.cache/netsurf-extracted')
root.mkdir()
with zipfile.ZipFile('.cache/netsurf.zip') as z:
    assert sum(i.file_size for i in z.infolist()) < 80*1024*1024, 'Package too large'
    for i in z.infolist():
        p=PurePosixPath(i.filename.replace(chr(92), '/'))
        assert not p.is_absolute() and '..' not in p.parts and not any(':' in s for s in p.parts), 'Unsafe ZIP path'
        assert not stat.S_ISLNK(i.external_attr >> 16), 'Unexpected symlink'
        dest=root.joinpath(*p.parts)
        if i.is_dir(): dest.mkdir(parents=True, exist_ok=True)
        else:
            dest.parent.mkdir(parents=True, exist_ok=True)
            with z.open(i) as src, dest.open('wb') as out: shutil.copyfileobj(src,out)
candidates=[p for p in root.rglob('*') if p.is_file() and p.name.lower()=='netsurf']
assert len(candidates)==1, 'Expected exactly one native NetSurf executable'
exe=candidates[0]
with exe.open('rb') as f: magic=f.read(8)
assert magic in (b'MENUET01', b'MENUET00', b'KPCK'+magic[4:]), 'Unexpected native executable header'
assert exe.stat().st_size > 32768, 'NetSurf appears to be only a launcher stub'
shutil.copytree(exe.parent,'.cache/netsurf-cd')
target=Path('.cache/netsurf-cd')/exe.name
if target.name!='netsurf': target.rename(target.with_name('netsurf'))
PY
iso=dist/images/kolibri.iso
rm -f "$iso"
xorriso -indev .cache/original.iso -report_el_torito plain
xorriso -indev .cache/original.iso -outdev "$iso" -map .cache/netsurf-cd /netsurf -map overlay/NUOS /NUOS -boot_image any replay
xorriso -indev "$iso" -report_el_torito plain
# Re-extract executable and compare bytes: never publish a stub as NetSurf.
rm -f .cache/verify-netsurf
xorriso -osirrox on -indev "$iso" -extract /netsurf/netsurf .cache/verify-netsurf
cmp .cache/netsurf-cd/netsurf .cache/verify-netsurf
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
jq -n --arg sha "$(sha256sum "$iso" | cut -d' ' -f1)" --arg v "$version" --arg r "$commit" '{kind:"cdrom",sha256:$sha,kolibri:$v,v86:$r,edition:"NetSurf",netsurf_path:"/cd0/1/netsurf/netsurf"}' > dist/images/manifest.json
(cd dist && sha256sum runtime/* images/kolibri.img images/kolibri.iso > SHA256SUMS)
test -z "$(find dist -type f -size +80M -print)"
python3 - <<'PY'
from pathlib import Path
assert Path('dist/runtime/v86.wasm').read_bytes()[:4] == b'\x00asm'
assert Path('dist/images/kolibri.img').stat().st_size > 512
assert Path('dist/runtime/seabios.bin').stat().st_size > 0
assert Path('dist/runtime/vgabios.bin').stat().st_size > 0
PY
