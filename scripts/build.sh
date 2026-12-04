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
jq -n --arg sha "$(sha256sum "$img" | cut -d' ' -f1)" --arg v "$version" --arg r "$commit" '{kind:"fda",sha256:$sha,kolibri:$v,v86:$r}' > dist/images/manifest.json
(cd dist && sha256sum runtime/* images/kolibri.img > SHA256SUMS)
test -z "$(find dist -type f -size +80M -print)"
python3 - <<'PY'
from pathlib import Path
assert Path('dist/runtime/v86.wasm').read_bytes()[:4] == b'\x00asm'
assert Path('dist/images/kolibri.img').stat().st_size > 512
assert Path('dist/runtime/seabios.bin').stat().st_size > 0
assert Path('dist/runtime/vgabios.bin').stat().st_size > 0
PY
