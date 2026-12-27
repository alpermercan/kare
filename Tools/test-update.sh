#!/bin/zsh
# Güncellemeyi gerçek paketlerle, ağa çıkmadan sınar. Önce: swift build && UNIVERSAL=1 ./build.sh
set -euo pipefail
cd "$(dirname "$0")/.."
source ./app.env
D="$(mktemp -d)"; trap 'rm -rf "$D"' EXIT
SRC="build/$APP_NAME.app"
cp -R "$SRC" "$D/eski.app"
paket() { # ad, kaynak uygulama
  mkdir "$D/$1"; cp -R "$2" "$D/$1/$APP_NAME.app"
  ditto -c -k --keepParent "$D/$1/$APP_NAME.app" "$D/$1.zip"
  print -r -- "{\"tag_name\":\"v$APP_VERSION\",\"assets\":[{\"name\":\"app.zip\",\"browser_download_url\":\"file://$D/$1.zip\"}]}" > "$D/$1.json"
}
paket iyi "$SRC"
cp -R "$SRC" "$D/b.app"; echo x >> "$D/b.app/Contents/Resources/AppIcon.icns"; paket bozuk "$D/b.app"
cp -R "$SRC" "$D/s.app"; codesign --force --sign - "$D/s.app" 2>/dev/null; paket sahte "$D/s.app"
APP_TEST_HOME="$D/ev" APP_UPDATE_TEST="$D" APP_TEAM="$TEAM_ID" .build/debug/App --selftest
