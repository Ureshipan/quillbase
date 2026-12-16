#!/usr/bin/env bash
# Install this bundle for one desktop user, keeping app data separate.
set -euo pipefail
cd "$(dirname "$0")"
base="$HOME/.local/opt/quillbase"
share="${XDG_DATA_HOME:-$HOME/.local/share}"
version=$(cat VERSION)
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
test -x ./quillbase
if [[ $EUID == 0 && ${CI:-} != true ]]; then
  echo 'Запустите установку от своего пользователя без sudo.' >&2
  exit 1
fi
mkdir -p "$base" "$HOME/.local/bin" "$share/applications" "$share/icons/hicolor/scalable/apps"
link="$HOME/.local/bin/quillbase"
if [[ -e "$link" && "$(readlink "$link" || true)" != "$base/current/quillbase" ]]; then
  echo "Уже существует $link" >&2
  exit 1
fi
stage=$(mktemp -d "$base/$version.XXXXXX")
trap 'rm -rf -- "$stage"' EXIT
cp -a -- quillbase lib data VERSION install.sh update.sh release.gpg quillbase.svg app.quillbase.quillbase.desktop "$stage/"
install -m 644 quillbase.svg "$share/icons/hicolor/scalable/apps/app.quillbase.quillbase.svg"
desktop="$share/applications/app.quillbase.quillbase.desktop"
# Escape shell-reserved characters in the freedesktop Exec string.
python3 - "$link" "$desktop" <<'PY'
from pathlib import Path
import sys
exe = sys.argv[1]
if '\n' in exe or '\r' in exe: raise SystemExit('Unsupported home path')
exe = ''.join(('\\' + c if c in '\\`"$' else c) for c in exe).replace('\\','\\\\').replace('%','%%')
entry = Path('app.quillbase.quillbase.desktop').read_text()
Path(sys.argv[2]).write_text(entry.replace('Exec=quillbase', 'Exec="' + exe + '"'))
PY
ln -sfn "$base/current/quillbase" "$link"
ln -s "$stage" "$stage.next"
trap - EXIT
mv -Tf "$stage.next" "$base/current"
echo "Quillbase $version · $link"

