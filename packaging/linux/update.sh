#!/usr/bin/env bash
# No GitHub credential is ever used for public downloads.
set -euo pipefail
dir=$(cd "$(dirname "$0")" && pwd -P)
target=${1:?pass the requested release version}
[[ $target =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
current=$(cat "$dir/VERSION")
[[ "$target" != "$current" && $(printf '%s\n' "$current" "$target" | sort -V | tail -1) == "$target" ]]
kind=user
if [[ "$dir" == /opt/quillbase ]]; then
  kind=$(cat "$dir/INSTALL_KIND")
else
  test "$dir" = "$(readlink -f "$HOME/.local/opt/quillbase/current")"
fi
case "$kind" in
  deb) archive=Quillbase-linux-amd64.deb ;;
  arch) archive="quillbase-$target-1-x86_64.pkg.tar.zst" ;;
  user) archive=Quillbase-linux-x64.tar.gz ;;
  *) exit 1 ;;
esac
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
cd "$work"
for name in SHA256SUMS SHA256SUMS.asc "$archive"; do
  curl -fsSL --proto '=https' --proto-redir '=https' --max-time 150 --retry 2 \
    "https://github.com/Ureshipan/quillbase/releases/download/v$target/$name" -o "$name"
done
gpgv --keyring "$dir/release.gpg" SHA256SUMS.asc SHA256SUMS
awk -v file="$archive" '$2 == file && NF == 2 {print $1 "  " file}' SHA256SUMS | sha256sum --check -
case "$kind" in
  deb)
    test "$(dpkg-deb -f "$archive" Package)" = quillbase
    test "$(dpkg-deb -f "$archive" Version)" = "$target"
    pkexec /usr/bin/dpkg --install "$work/$archive"
    ;;
  arch)
    test "$(pacman -Qp "$archive")" = "quillbase $target-1"
    pkexec /usr/bin/pacman -U --noconfirm "$work/$archive"
    ;;
  user)
    mkdir upgrade
    tar --no-same-owner -xzf "$archive" -C upgrade
    test "$(cat upgrade/VERSION)" = "$target"
    bash upgrade/install.sh
    ;;
esac
