# NU-OS Browser

Static HTML launcher for prebuilt KolibriOS on v86; no OS or emulator compilation.

## Local build
```sh
sudo apt update
sudo apt install -y curl jq mtools xorriso p7zip-full python3 nodejs
bash scripts/build.sh
python3 -m http.server 8000 --directory dist
```
Open http://localhost:8000/ and click Boot. Build pins the official English KolibriOS image and checks its published SHA-256. v86 uses the upstream rolling release; its resolved revision and resulting hashes are recorded. Archive exact runtime files for reproducible snapshots.

## Files
- index.html: launcher, controls, SHA-256 and hex inspection, serial console
- scripts/build.sh: download, verify, customize and stage
- overlay/NUOS/README.TXT: custom guest documentation
- overlay/NUOS/APPS/: optional reviewed prebuilt native apps and dependencies
- overlay/AUTORUN.DAT: optional reviewed complete replacement
- .github/workflows/deploy.yml: Pages workflow
- dist/runtime/: libv86.js, v86.wasm, seabios.bin, vgabios.bin
- dist/images/: kolibri.img and manifest.json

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
curl -fL https://builds.kolibrios.org/ci/0.7.7.0-9262-g11397828/en_US/kolibrios-0.7.7.0-9262-g11397828-en_US.iso -o original.iso
echo 'aa3a8ac25956eac90be90cf27084f80e16c03f133929f3ddbb1678c2022cadbf  original.iso' | sha256sum -c -
xorriso -indev original.iso -report_el_torito plain
xorriso -indev original.iso -outdev custom.iso -joliet on -map overlay/NUOS /NUOS -boot_image any replay
xorriso -indev custom.iso -report_el_torito plain
```
Use a new output filename. ISO files are read-only; if the CD boots an embedded RAM disk, edit the actual embedded image for autorun changes, preserving its boot records. Select CD-ROM and upload custom.iso. To bundle ISO instead of floppy, place it at dist/images/kolibri.iso and change manifest kind to cdrom and sha256 to its digest, then select Use bundled image.

## Deploy
Settings > Pages > Build and deployment > GitHub Actions. Run Build and deploy NU-OS. The target is https://evalrjcom.github.io/nu-os-browser/. Only dist is published. Assets are capped at 80 MiB. All launcher paths are relative. Before public binary redistribution, satisfy applicable licenses: provide matching complete corresponding source and notices for KolibriOS (GPLv2), added apps and firmware, and preserve v86 notices. Source: https://git.kolibrios.org/KolibriOS/kolibrios and https://github.com/copy/v86 . The build does not yet package complete corresponding source.

## Troubleshooting
- Use HTTP localhost or HTTPS, not file://; Web Crypto requires a secure context.
- Check browser Network tab for missing relative assets and verify WASM Content-Type application/wasm on localhost and Pages.
- Choose correct media type; raw bootable HDD is not a floppy. Boot signatures are heuristics.
- Guest Internet is offline by default. Optional authorized wss relay must implement v86 networking and guest needs supported driver and DHCP. Host online status does not prove guest connectivity. Pages cannot run a relay.
- Snapshots require same runtime, original image and memory settings. They may contain sensitive RAM contents; use only trusted snapshots. Replacing VM discards session changes; disk persistence is not guaranteed.
- Serial log shows output only if guest writes COM1.
- CI checks JavaScript syntax, image assets and local HTTP MIME; manual browser boot and controls testing remain necessary.
