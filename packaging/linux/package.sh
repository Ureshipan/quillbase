#!/usr/bin/env bash
# Run in a clean Debian 12 build container, after flutter build linux.
set -euo pipefail
export LC_ALL=C
here=$(cd "$(dirname "$0")" && pwd)
cd "$here/../.."
bundle="$PWD/build/linux/x64/release/bundle"
out="$PWD/output"
version=$(sed -n 's/^version: \([0-9.]*\)+.*/\1/p' pubspec.yaml)
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
mkdir -p "$out"
# Catch regressions introduced by a plugin or a pre-built native asset.
python3 - "$bundle" <<'PY'
from pathlib import Path
import re, subprocess, sys
for p in Path(sys.argv[1]).rglob('*'):
    if not p.is_file(): continue
    with p.open('rb') as f:
        if f.read(4) != b'\x7fELF': continue
    versions = subprocess.check_output(['readelf', '--version-info', p], text=True)
    for name, limit in [('GLIBC', (2,36)), ('GLIBCXX',(3,4,30))]:
        required = max((tuple(int(c) for c in v.split('.')) for v in re.findall(r'\b'+name+r'_([0-9.]+)',versions)),default=())
        if required: print(p.name, name, '.'.join(map(str,required)))
        if required > limit: raise SystemExit('Incompatible library: '+str(p))
PY
stage=$(mktemp -d)
trap 'rm -rf -- "$stage"' EXIT
pkg="$stage/pkg"
install -d "$pkg"/{DEBIAN,opt/quillbase,usr/bin,usr/share/{applications,icons/hicolor/scalable/apps,keyrings},etc/apt/{sources.list.d,preferences.d}}
cp -a "$bundle/." "$pkg/opt/quillbase/"
printf 'deb\n' > "$pkg/opt/quillbase/INSTALL_KIND"
echo "$version" > "$pkg/opt/quillbase/VERSION"
install -m755 "$here/update.sh" "$pkg/opt/quillbase/"
ln -s /opt/quillbase/quillbase "$pkg/usr/bin/quillbase"
install -m 644 "$here/app.quillbase.quillbase.desktop" "$pkg/usr/share/applications/"
install -m 644 "$here/quillbase.svg" "$pkg/usr/share/icons/hicolor/scalable/apps/app.quillbase.quillbase.svg"
gpg --dearmor < "$here/release.asc" > "$pkg/usr/share/keyrings/quillbase.gpg"
cp "$pkg/usr/share/keyrings/quillbase.gpg" "$pkg/opt/quillbase/release.gpg"
cat > "$pkg/etc/apt/sources.list.d/quillbase.sources" <<'SOURCE'
Types: deb
URIs: https://github.com/Ureshipan/quillbase/releases/latest/download/
Suites: ./
Architectures: amd64
Signed-By: /usr/share/keyrings/quillbase.gpg
SOURCE
cat > "$pkg/etc/apt/preferences.d/quillbase" <<'PINS'
Package: quillbase
Pin: release o=Quillbase
Pin-Priority: 500

Package: *
Pin: release o=Quillbase
Pin-Priority: -1
PINS
cat > "$pkg/DEBIAN/control" <<CONTROL
Package: quillbase
Version: $version
Architecture: amd64
Section: editors
Priority: optional
Installed-Size: $(du -sk "$pkg/opt" | cut -f1)
Maintainer: Quillbase <quillbase@users.noreply.github.com>
Homepage: https://github.com/Ureshipan/quillbase
Depends: libc6 (>= 2.36), libstdc++6 (>= 12), libgtk-3-0, libsecret-1-0, libsecret-tools, libgl1, libegl1, xdg-utils, ca-certificates, gpgv, curl
Recommends: gnome-keyring | keepassxc
Description: Markdown knowledge base editor for GitHub
 Includes a desktop launcher and a signed APT source for Quillbase updates.
CONTROL
# Keeping the source and key as package-owned files removes both on uninstall.
desktop-file-validate "$pkg/usr/share/applications/app.quillbase.quillbase.desktop"
dpkg-deb --root-owner-group -Zxz --build "$pkg" "$out/Quillbase-linux-amd64.deb"
printf '%s\n' "$version" > "$bundle/VERSION"
cp "$pkg/usr/share/keyrings/quillbase.gpg" "$bundle/release.gpg"
cp "$here/"{install.sh,update.sh,quillbase.svg,app.quillbase.quillbase.desktop} "$bundle/"
chmod 755 "$bundle/"*.sh
tar -czf "$out/Quillbase-linux-x64.tar.gz" -C "$bundle" .
if [[ ${CI:-} == true ]]; then
  apt-get install -y --no-install-recommends "$out/Quillbase-linux-amd64.deb"
  for exe in /usr/bin/quillbase "$bundle/quillbase"; do
    timeout 10s xvfb-run -a "$exe" || test "$?" = 124
  done
  HOME="$stage/home" bash "$bundle/install.sh"
  test -x "$stage/home/.local/bin/quillbase"
  apt-get remove -y quillbase
  test ! -f /etc/apt/sources.list.d/quillbase.sources
fi
