#!/usr/bin/env bash
# No GitHub credential is ever used for public downloads.
set -euo pipefail
dir=$(cd "$(dirname "$0")" && pwd -P)
target=${1:?pass the requested release version}
[[ $target =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
current=$(cat "$dir/VERSION")
[[ "$target" != "$current" && $(printf '%s\n' "$current" "$target" | sort -V | tail -1) == "$target" ]]
test "$dir" = "$(readlink -f "$HOME/.local/opt/quillbase/current")"
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
cd "$work"
archive=Quillbase-linux-x64.tar.gz
for name in SHA256SUMS SHA256SUMS.asc "$archive"; do
  curl -fsSL --proto '=https' --proto-redir '=https' --max-time 150 --retry 2 \
    "https://github.com/Ureshipan/quillbase/releases/download/v$target/$name" -o "$name"
done
gpgv --keyring "$dir/release.gpg" SHA256SUMS.asc SHA256SUMS
grep -E '^[0-9a-f]{64}  Quillbase-linux-x64\.tar\.gz$' SHA256SUMS | sha256sum --check -
mkdir upgrade
tar --no-same-owner -xzf "$archive" -C upgrade
test "$(cat upgrade/VERSION)" = "$target"
bash upgrade/install.sh
