#!/bin/zsh
# Uygulamayı derler, .app paketini kurar ve imzalar.
#   ./build.sh            → build/<ad>.app
#   ./build.sh --install  → ~/Applications/<ad>.app olarak kurar ve başlatır
set -euo pipefail
cd "$(dirname "$0")"
source ./app.env
# Çalıştırılabilir dosyanın adında ASCII dışı harf olursa imza bozulur; görünen ad etkilenmez.
EXEC="$(perl -CSA -MUnicode::Normalize -Mutf8 -e '$_ = NFKD($ARGV[0]); tr/ı/i/; s/[^\x20-\x7E]//g; s/^\s+|\s+$//g; print length ? $_ : "App"' "$APP_NAME")"
BUNDLE_ID="$(plutil -extract CFBundleIdentifier raw Resources/Info.plist)"

# Yayın paketi Intel Mac'lerde de çalışsın: UNIVERSAL=1 ./build.sh
ARCH=(); [[ -n "${UNIVERSAL:-}" ]] && ARCH=(--arch arm64 --arch x86_64)
swift build -c release -j 4 $ARCH
BIN="$(swift build -c release $ARCH --show-bin-path)/App"

APP="build/$APP_NAME.app"
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$EXEC"
cp -R Resources/AppIcon.icns Resources/tr.lproj "$APP/Contents/Resources/"
PLIST="$APP/Contents/Info.plist"
cp Resources/Info.plist "$PLIST"
for key in CFBundleName CFBundleDisplayName; do plutil -replace $key -string "$APP_NAME" "$PLIST"; done
plutil -replace CFBundleExecutable -string "$EXEC" "$PLIST"
for key in CFBundleShortVersionString CFBundleVersion; do plutil -replace $key -string "$APP_VERSION" "$PLIST"; done
plutil -insert AppRepository -string "$REPOSITORY" "$PLIST"
plutil -insert AppTeam -string "$TEAM_ID" "$PLIST"

# Sabit bir kimlikle imzalanırsa Ekran Kaydı izni yeniden derlemede kaybolmaz.
# SIGN_IDENTITY verilmezse bu Mac'teki ilk geliştirici kimliği, o da yoksa geçici imza kullanılır.
IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Apple Development: [^"]*\)".*/\1/p' | grep -v "Created via API" | head -1 || true)}"
codesign --force --options runtime --sign "${IDENTITY:--}" "$APP" 2>/dev/null
codesign --verify --strict "$APP"
echo "Derlendi: $APP"

if [[ "${1:-}" == "--install" ]]; then
  # Çalışan kopya adından değil kimliğinden bulunur; ad değişmiş olabilir.
  PID="$(lsappinfo info -only pid "$BUNDLE_ID" 2>/dev/null | sed -n 's/.*=\([0-9]*\).*/\1/p')"
  if [[ -n "$PID" ]]; then
    kill "$PID"
    for _ in {1..30}; do kill -0 "$PID" 2>/dev/null || break; sleep 0.1; done
  fi
  mkdir -p "$HOME/Applications"
  for old in "$HOME"/Applications/*.app(N); do
    id="$(plutil -extract CFBundleIdentifier raw "$old/Contents/Info.plist" 2>/dev/null || true)"
    [[ "$id" == "$BUNDLE_ID" ]] && rm -rf "$old"
  done
  cp -R "$APP" "$HOME/Applications/"
  open "$HOME/Applications/$APP_NAME.app"
  echo "Kuruldu: ~/Applications/$APP_NAME.app"
fi
