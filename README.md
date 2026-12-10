# NU-OS Browser v1.1.0

Static HTML launcher for prebuilt KolibriOS (NetSurf Edition) on v86; no OS or emulator compilation.

The version lives in `VERSION`. `scripts/build.sh` injects it into the launcher and manifest and refuses to build unless the title line of this README and the header of `overlay/NUOS/README.TXT` carry the same version. To release: edit `VERSION`, this title and that header together.

## Local build
```sh
sudo apt update
sudo apt install -y curl jq mtools xorriso p7zip-full python3 nodejs file
bash scripts/build.sh
python3 -m http.server 8000 --directory dist
```
Open http://localhost:8000/; the NetSurf CD starts automatically unless Data Saver is active. Build pins the official English KolibriOS image and checks its published SHA-256. v86 uses the upstream rolling release; its resolved revision and resulting hashes are recorded. Archive exact runtime files for reproducible snapshots.

## Files
- VERSION: single source of truth for the release version
- index.html: launcher, controls, SHA-256 and hex inspection, serial console (contains a `__NUOS_VERSION__` placeholder filled in by the build)
- scripts/kolibri.pin: pinned KolibriOS nightly version (+ optional digests). Upstream deletes old nightlies; when the build 404s, update `version` from https://www.kolibrios.org/en/download
- scripts/netsurf.sha256: optional pin for the upstream NetSurf package (see Deploy)
- scripts/build.sh: download, verify, customize and stage
- overlay/NUOS/README.TXT: custom guest documentation
- overlay/NUOS/APPS/: optional reviewed prebuilt native apps and dependencies
- overlay/AUTORUN.DAT: optional reviewed complete replacement
- .github/workflows/deploy.yml: Pages workflow
- dist/runtime/: libv86.js, v86.wasm, seabios.bin, vgabios.bin
- dist/images/: kolibri.iso (NetSurf Live CD), kolibri.img (floppy), manifest.json, netsurf-package.sha256
- dist/SHA256SUMS, dist/SOURCES.txt: published digests and upstream source locations

## Native utilities and configuration
The default image retains its stock utilities. The default overlay adds documentation, not new executable binaries. Obtain matching prebuilt native apps from https://www.kolibrios.org/en/download (Flash/Multi-boot distribution), inspect and extract the archive, and select redistributable files and dependencies. Netcfg, ZeroConf, ping and network status utilities are candidates; verify availability and paths for the exact build. Do not copy Windows or Linux binaries as native KolibriOS apps.

```sh
mkdir -p overlay/NUOS/APPS
# Substitute the actual reviewed executable path:
cp /path/to/native-app overlay/NUOS/APPS/
bash scripts/build.sh
mdir -i dist/images/kolibri.img ::/NUOS/APPS
mdir -i dist/images/kolibri.img ::/CONFIG
mcopy -i dist/images/kolibri.img ::/CONFIG/AUTORUN.DAT ./autorun-original.dat
cp autorun-original.dat overlay/AUTORUN.DAT
```
Edit the replacement preserving existing entries, encoding and line endings. Follow the existing active entry format (A tag and absolute guest path) and confirm /sys/NUOS/APPS/<actual-name> in the guest. Preserve Netcfg/ZeroConf startup entries. Do not auto-start network probes. Rebuild. If FAT free space runs out, remove optional files or use ISO. To copy a configuration manually:
```sh
cp dist/images/kolibri.img custom.img
mcopy -i custom.img ./reviewed.ini ::/NUOS/REVIEWED.INI
mdir -i custom.img ::/NUOS
```
Upload custom.img in the launcher.

## ISO alternative
```sh
v=$(sed -n 's/^version=//p' scripts/kolibri.pin)
curl -fL "https://builds.kolibrios.org/ci/$v/en_US/kolibrios-$v-en_US.iso" -o original.iso
sha256sum original.iso   # compare with iso_sha256 in scripts/kolibri.pin or upstream sha256sums.txt
xorriso -indev original.iso -report_el_torito plain
# Do not replay the hidden original CD boot image; use the verified floppy:
xorriso -indev original.iso -outdev custom.iso -joliet on \
  -map overlay/NUOS /NUOS -map dist/images/kolibri.img /nuosboot.img \
  -boot_image any discard -boot_image any bin_path=/nuosboot.img \
  -boot_image any cat_path=/nuosboot.cat -boot_image any emul_type=diskette
xorriso -indev custom.iso -report_el_torito plain
```
Use a new output filename. ISO files are read-only; if the CD boots an embedded RAM disk, edit the actual embedded image for autorun changes, preserving its boot records. Select CD-ROM and upload custom.iso. The build already bundles this ISO (manifest kind cdrom) and the floppy (manifest floppy_sha256); pick the media type in the launcher and click Boot / replace VM. Boot bundled KolibriOS resets selection to the default CD.

## Deploy
Settings > Pages > Build and deployment > GitHub Actions. Run Build and deploy NU-OS. Pull requests build and verify but never deploy. The target is https://evalrjcom.github.io/nu-os-browser/. Only dist is published.

The NetSurf package is downloaded from a mutable upstream URL. Each build prints its SHA-256 (build log and job summary); commit that digest to `scripts/netsurf.sha256` to make later builds fail if upstream changes the file. Each asset is capped at 192 MiB; the build and the launcher both enforce it. All launcher paths are relative. Before public binary redistribution, satisfy applicable licenses: provide matching complete corresponding source and notices for KolibriOS (GPLv2), added apps and firmware, and preserve v86 notices. Source: https://git.kolibrios.org/KolibriOS/kolibrios and https://github.com/copy/v86 . The build ships dist/SOURCES.txt (upstream source locations and digests) and runtime/LICENSE.v86, but does not yet package complete corresponding source.

## Troubleshooting
- Use HTTP localhost or HTTPS, not file://; Web Crypto requires a secure context.
- Check browser Network tab for missing relative assets and verify WASM Content-Type application/wasm on localhost and Pages.
- Choose correct media type; raw bootable HDD is not a floppy. Boot signatures are heuristics.
- Networking defaults to the public relay wss://relay.widgetry.org/, a third party that can see guest destinations and metadata. Select Offline in the launcher to disable networking, or use your own authorized wss relay that implements v86 networking; the guest needs a supported driver and DHCP. Fetch mode works only for CORS-enabled sites. Host online status does not prove guest connectivity. Pages cannot run a relay.
- Snapshots require same runtime, original image and memory settings. They may contain sensitive RAM contents; use only trusted snapshots. Replacing VM discards session changes; disk persistence is not guaranteed.
- Serial log shows output only if guest writes COM1.
- "Image digest mismatch" after a redeploy: fixed in v1.1.0 by digest-versioned image URLs; on older versions hard-refresh.
- "Emulator not ready after 60 s": a runtime file (seabios.bin, vgabios.bin, v86.wasm) failed to load; check the Network tab.
- CI checks JavaScript and shell syntax, launcher regressions, image assets, local HTTP MIME, and real Chromium initialization and control behavior. A successful smoke test does not establish that the KolibriOS desktop or NetSurf reached a usable state; manually test these and guest DHCP/HTTP/HTTPS.

## Regression tests
```sh
node --test tests/launcher.test.cjs
bash -n scripts/build.sh
# Optional real browser test, after building dist:
npm install --no-save --package-lock=false --ignore-scripts playwright@1.56.1
npx playwright install chromium
node tests/browser-smoke.cjs
```
The browser test selects Offline and saves screenshot evidence under test-results/. It does not depend on the public relay. The release remains v1.1.0 until the review changes pass CI and are merged.
