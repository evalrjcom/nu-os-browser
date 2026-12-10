#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
die(){ echo "ERROR: $*" >&2; exit 1; }
# CHANGED v1.1.0: VERSION is the single source of truth. This script injects it into
# index.html and manifest.json and REFUSES to build if README.md or the guest README still
# carry another version, so docs can never go stale silently.
nuos_ver=$(tr -d '[:space:]' < VERSION)
[[ $nuos_ver =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "VERSION must look like 1.2.3 (got '$nuos_ver')"
grep -qF "NU-OS Browser v$nuos_ver" README.md || die "README.md title is not 'NU-OS Browser v$nuos_ver'"
grep -qF "NU-OS BROWSER v$nuos_ver" overlay/NUOS/README.TXT || die "overlay/NUOS/README.TXT header is not 'NU-OS BROWSER v$nuos_ver'"
echo "NU-OS Browser build v$nuos_ver"
# CHANGED v1.1.0: fail early with a clear message instead of a mid-build 'command not found'
for t in curl jq sha256sum mdir mcopy mmd xorriso 7z python3 cmp; do command -v "$t" >/dev/null || die "missing tool: $t"; done
# CHANGED v1.1.0: start from a clean dist/ so a local rebuild can never publish stale files
rm -rf dist
mkdir -p .cache dist/runtime dist/images
# CHANGED v1.1.0: the pin moved to scripts/kolibri.pin (version + optional hashes) because upstream
# rotates nightlies away; a hard-coded dead URL broke CI with a bare "curl 404"
pin(){ awk -F= -v k="$1" '$1==k {print $2; exit}' scripts/kolibri.pin; }
version=$(pin version); [[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+-[0-9]+-g[0-9a-f]+$ ]] || die "invalid KolibriOS version pin"
dir="https://builds.kolibrios.org/ci/$version/en_US"
base="$dir/kolibrios-$version-en_US"
# CHANGED v1.1.0: connect/total timeouts (a hung server used to stall the job until the runner
# limit), https-only redirects, and the GitHub token (when provided) only ever sent to api.github.com
fetch(){
  local args=(--fail --location --silent --show-error --retry 3 --retry-connrefused --connect-timeout 20 --max-time 900 --proto '=https' --proto-redir '=https')
  if [[ "$1" == https://api.github.com/* && -n "${GITHUB_TOKEN:-}" ]]; then args+=(-H "Authorization: Bearer $GITHUB_TOKEN"); fi
  curl "${args[@]}" --output "$2" "$1" || die "download failed: $1 (if this is a KolibriOS nightly, upstream may have rotated it: update scripts/kolibri.pin)"
}
# CHANGED v1.1.0: reuse a cached download only when its digest already matches; otherwise
# download and verify. Lets CI cache the ~100 MB upstream files safely.
fetch_verified(){
  if [[ -f "$2" ]] && echo "$3  $2" | sha256sum -c --status - 2>/dev/null; then echo "cached: $2"; return; fi
  # AUDIT: validate a temporary file before replacing any verified cache.
  local tmp="$2.part"
  fetch "$1" "$tmp"
  echo "$3  $tmp" | sha256sum -c - || { rm -f "$tmp"; die "checksum mismatch: $1"; }
  mv -f "$tmp" "$2"
}
# Expected digests: pinned in scripts/kolibri.pin, else (trust-on-first-use) upstream sha256sums.txt.
img_sha=$(pin img_sha256); iso_sha=$(pin iso_sha256)
if [[ -z $img_sha || -z $iso_sha ]]; then
  fetch "$dir/sha256sums.txt" .cache/kolibri-sums.txt
  sum_for(){ awk -v f="$1" '{n=$2; sub(/^\*/,"",n); if (n==f) {print $1; exit}}' .cache/kolibri-sums.txt; }
  [[ -n $img_sha ]] || img_sha=$(sum_for "kolibrios-$version-en_US.img")
  [[ -n $iso_sha ]] || iso_sha=$(sum_for "kolibrios-$version-en_US.iso")
  [[ $img_sha =~ ^[0-9a-f]{64}$ && $iso_sha =~ ^[0-9a-f]{64}$ ]] || die "could not determine KolibriOS digests; pin them in scripts/kolibri.pin"
  msg="KolibriOS digests taken from upstream sha256sums.txt, not pinned. Add to scripts/kolibri.pin: img_sha256=$img_sha iso_sha256=$iso_sha"
  echo "::warning title=KolibriOS unpinned::$msg"; echo "WARNING: $msg"
  [[ -n "${GITHUB_STEP_SUMMARY:-}" ]] && echo "**$msg**" >> "$GITHUB_STEP_SUMMARY" || true
fi
[[ $img_sha =~ ^[0-9a-f]{64}$ && $iso_sha =~ ^[0-9a-f]{64}$ ]] || die "invalid KolibriOS digest pin"
fetch_verified "$base.img" .cache/original.img "$img_sha"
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
fetch_verified "$base.iso" .cache/original.iso "$iso_sha"
netsurf_url=https://ftp.kolibrios.org/users/Leency/netsurf/netsurf.zip
# AUDIT: reuse only a digest-verified NetSurf archive.
ns_pin=$(awk 'NF && $1 !~ /^#/ {print $1; exit}' scripts/netsurf.sha256 2>/dev/null || true)
if [[ -n $ns_pin ]]; then
  [[ $ns_pin =~ ^[0-9a-f]{64}$ ]] || die "invalid NetSurf digest pin"
  fetch_verified "$netsurf_url" .cache/netsurf.zip "$ns_pin"
else
  fetch "$netsurf_url" .cache/netsurf.zip
fi
printf '%s  netsurf.zip\n' "$(sha256sum .cache/netsurf.zip | cut -d' ' -f1)" > dist/images/netsurf-package.sha256
ns_sha=$(cut -d' ' -f1 dist/images/netsurf-package.sha256)
# CHANGED v1.1.0: this URL is a mutable upstream file and was previously only RECORDED, never
# checked, so the shipped executable could change silently between builds. Commit its digest to
# scripts/netsurf.sha256 to enforce a pin; until then every build prints the digest to pin.
if [[ -n $ns_pin ]]; then
  [[ $ns_sha == "$ns_pin" ]] || die "netsurf.zip sha256 $ns_sha does not match scripts/netsurf.sha256 ($ns_pin); review the upstream change, then update the pin"
  echo "netsurf.zip matches pinned digest"
else
  msg="netsurf.zip is NOT pinned. Observed sha256=$ns_sha. Commit it to scripts/netsurf.sha256 to enforce."
  echo "::warning title=NetSurf package unpinned::$msg"; echo "WARNING: $msg"
  [[ -n "${GITHUB_STEP_SUMMARY:-}" ]] && echo "**$msg**" >> "$GITHUB_STEP_SUMMARY" || true
fi
# The upstream .zip filename may contain a different archive format (informational only).
if command -v file >/dev/null; then file .cache/netsurf.zip; fi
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
# CHANGED v1.1.0: El Torito floppy emulation requires an exact standard floppy size; fail here
# with a clear message instead of an opaque xorriso error (or a CD that silently will not boot).
[[ $(wc -c < "$img") -eq 1474560 ]] || die "$img is not 1,474,560 bytes (1.44 MB floppy)"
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
# CHANGED v1.1.0: the old pattern 'BIOS.*y' matched any boot entry; require a BIOS-bootable fd1.4 entry
grep -E 'El Torito boot img +:.*BIOS +y +fd1\.4' .cache/boot-report.txt
# Re-extract executable and compare bytes: never publish a stub as NetSurf.
rm -f .cache/verify-netsurf
xorriso -osirrox on -indev "$iso" -extract /netsurf/netsurf .cache/verify-netsurf
cmp .cache/netsurf-cd/netsurf .cache/verify-netsurf
# AUDIT: verify all browser resources, not just the executable.
rm -rf .cache/verify-netsurf-tree
xorriso -osirrox on -indev "$iso" -extract /netsurf .cache/verify-netsurf-tree
diff -qr .cache/netsurf-cd .cache/verify-netsurf-tree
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
# AUDIT: resolve moving release tag before and after download; reject a mid-build rotation.
fetch https://api.github.com/repos/copy/v86/commits/latest .cache/v86-before.json
fetch https://api.github.com/repos/copy/v86/releases/tags/latest .cache/v86-release.json
for f in libv86.js v86.wasm; do
  url=$(jq -er --arg f "$f" '.assets[] | select(.name==$f) | .browser_download_url' .cache/v86-release.json)
  fetch "$url" "dist/runtime/$f"
  digest=$(jq -r --arg f "$f" '.assets[] | select(.name==$f) | .digest // empty' .cache/v86-release.json)
  if [[ "$digest" == sha256:* ]]; then echo "${digest#sha256:}  dist/runtime/$f" | sha256sum -c -; fi
done
fetch https://api.github.com/repos/copy/v86/commits/latest .cache/v86-commit.json
commit=$(jq -er '.sha' .cache/v86-commit.json)
[[ $commit == "$(jq -er '.sha' .cache/v86-before.json)" ]] || die "v86 latest tag changed during download; retry build"
[[ $commit =~ ^[0-9a-f]{40}$ ]] || die "unexpected v86 commit id: $commit"
for f in seabios.bin vgabios.bin; do
  fetch "https://raw.githubusercontent.com/copy/v86/$commit/bios/$f" "dist/runtime/$f"
done
# CHANGED v1.1.0: v86 is BSD-2-Clause; the licence text must accompany redistributed copies
fetch "https://raw.githubusercontent.com/copy/v86/$commit/LICENSE" dist/runtime/LICENSE.v86
# CHANGED v1.1.0: inject VERSION (index.html carries a __NUOS_VERSION__ placeholder) and make sure
# none is left behind
sed "s/__NUOS_VERSION__/$nuos_ver/g" index.html > dist/index.html
! grep -q '__NUOS_VERSION__' dist/index.html || die "unreplaced version placeholder in dist/index.html"
grep -qF "v$nuos_ver" dist/index.html || die "version not injected into dist/index.html"
touch dist/.nojekyll
# CHANGED v1.1.0: manifest also records the launcher version and the NetSurf package digest
jq -n --arg sha "$(sha256sum "$iso" | cut -d' ' -f1)" --arg v "$version" --arg r "$commit" --arg floppy_sha "$(sha256sum "$img" | cut -d' ' -f1)" --arg nv "$nuos_ver" --arg ns "$ns_sha" '{kind:"cdrom",sha256:$sha,floppy_sha256:$floppy_sha,kolibri:$v,v86:$r,edition:"NetSurf",netsurf_path:"/cd0/1/netsurf/netsurf",nuos:$nv,netsurf_package_sha256:$ns}' > dist/images/manifest.json
# CHANGED v1.1.0: pointers to upstream sources/licences (a step toward GPL source availability;
# it is NOT a substitute for shipping the complete corresponding source, see README)
cat > dist/SOURCES.txt <<SRC
NU-OS Browser v$nuos_ver - upstream components
KolibriOS $version (GPLv2): https://git.kolibrios.org/KolibriOS/kolibrios  build: $base.iso
NetSurf package (see NetSurf/KolibriOS licences): $netsurf_url  sha256: $ns_sha
v86 $commit (BSD-2-Clause, see runtime/LICENSE.v86): https://github.com/copy/v86
SRC
(cd dist && sha256sum index.html SOURCES.txt images/manifest.json images/netsurf-package.sha256 runtime/* images/kolibri.img images/kolibri.iso > SHA256SUMS)
test -z "$(find dist -type f -size +201326592c -print)" || die "published asset exceeds 192 MiB"
python3 - <<'PY'
from pathlib import Path
assert Path('dist/runtime/v86.wasm').read_bytes()[:4] == b'\x00asm'
assert Path('dist/images/kolibri.img').stat().st_size > 512
# CHANGED v1.1.0: "> 0" accepted a truncated or error-page download; require plausible sizes
assert Path('dist/runtime/seabios.bin').stat().st_size >= 65536, 'seabios.bin too small'
assert Path('dist/runtime/vgabios.bin').stat().st_size >= 16384, 'vgabios.bin too small'
assert Path('dist/runtime/libv86.js').stat().st_size > 100000, 'libv86.js too small'
assert Path('dist/images/kolibri.iso').stat().st_size > 1048576, 'kolibri.iso too small'
PY
