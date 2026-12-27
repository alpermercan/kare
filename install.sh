#!/bin/bash
# Son sürümü indirir, imzasını doğrular ve kurar.
#   curl -fsSL https://raw.githubusercontent.com/alpermercan/kare/main/install.sh | bash
# Sonraki sürümler uygulamanın menüsünden gelir.
set -euo pipefail

REPO="alpermercan/kare"
BUNDLE_ID="com.alpermercan.kare"
TEAM_ID="A8898A79Z2"

fail() { printf 'Error: %s\n' "$1" >&2; exit 1; }

[ "$(uname -s)" = "Darwin" ] || fail "This app only runs on macOS."
[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ] || fail "macOS 14 or later is required."

url="$(curl -fsSL "https://api.github.com/repos/$REPO/releases/latest" \
  | grep -o '"browser_download_url": *"[^"]*\.zip"' | head -n 1 | cut -d'"' -f4)" || true
[ -n "$url" ] || fail "No release found. Build from source: https://github.com/$REPO"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
echo "Downloading $url"
curl -fsSL "$url" -o "$work/app.zip"
ditto -x -k "$work/app.zip" "$work/new"
app="$(find "$work/new" -maxdepth 1 -name '*.app' | head -n 1)"
[ -n "$app" ] || fail "The archive has no app in it."
codesign --verify --strict -R="anchor apple generic and identifier \"$BUNDLE_ID\" and certificate leaf[subject.OU] = \"$TEAM_ID\"" "$app" \
  || fail "Signature check failed. Nothing was installed."

# Zaten kuruluysa aynı yere, değilse Uygulamalar klasörüne
dest="/Applications"
[ -w "$dest" ] || dest="$HOME/Applications"
for old in "$HOME"/Applications/*.app /Applications/*.app; do
  [ "$(plutil -extract CFBundleIdentifier raw "$old/Contents/Info.plist" 2>/dev/null || true)" = "$BUNDLE_ID" ] || continue
  dest="$(dirname "$old")"
  pid="$(lsappinfo info -only pid "$BUNDLE_ID" 2>/dev/null | sed -n 's/.*=\([0-9]*\).*/\1/p')"
  if [ -n "$pid" ]; then kill "$pid" 2>/dev/null || true; sleep 1; fi
  rm -rf "$old"
done
mkdir -p "$dest"
mv "$app" "$dest/"
open "$dest/$(basename "$app")"
echo "Installed: $dest/$(basename "$app")"
