#!/usr/bin/env bash
# Run only on the release signing machine, inside a directory containing
# the already signed APK and the three Linux files from the same commit.
set -euo pipefail
version=$(dpkg-deb -f Quillbase-linux-amd64.deb Version)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
[[ $(dpkg-deb -f Quillbase-linux-amd64.deb Package) == quillbase ]]
files=(Quillbase-android.apk Quillbase-linux-x64.tar.gz Quillbase-linux-amd64.deb "quillbase-$version-1-x86_64.pkg.tar.zst")
sha256sum "${files[@]}" > SHA256SUMS
stage=$(mktemp -d)
trap 'rm -rf -- "$stage"' EXIT
cp Quillbase-linux-amd64.deb "$stage/"
(
  cd "$stage"
  apt-ftparchive packages . | sed 's@^Filename: \./@Filename: @' > Packages
  gzip -n -9c Packages > Packages.gz
  apt-ftparchive -o APT::FTPArchive::Release::Origin=Quillbase \
    -o APT::FTPArchive::Release::Label=Quillbase \
    -o APT::FTPArchive::Release::Architectures=amd64 release . > Release
)
cp "$stage"/Packages{,.gz} .
sign=(gpg --local-user 783EF3A097F6501DED7F15AFD7EE2243B389B51A --digest-algo SHA256)
if [[ -n "${QUILLBASE_GPG_PASS_FILE:-}" ]]; then
  sign+=(--batch --pinentry-mode loopback --passphrase-file "$QUILLBASE_GPG_PASS_FILE")
fi
"${sign[@]}" --armor --detach-sign --output SHA256SUMS.asc SHA256SUMS
"${sign[@]}" --clearsign --output InRelease "$stage/Release"
gpg --dearmor < "$(dirname "$0")/../packaging/linux/release.asc" > "$stage/public.gpg"
gpgv --keyring "$stage/public.gpg" SHA256SUMS.asc SHA256SUMS
gpgv --keyring "$stage/public.gpg" InRelease
