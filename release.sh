#!/bin/zsh
# app.env içindeki sürümü yayımlar: derler, imzalar, etiketler, GitHub'a yükler.
# Kurulu uygulamalar bir gün içinde menülerinde "güncelle" satırını görür.
#   ./release.sh "Bu sürümde neler değişti"
set -euo pipefail
cd "$(dirname "$0")"
source ./app.env
NOTES="${1:?Sürüm notu gerekli: ./release.sh \"...\"}"
TAG="v$APP_VERSION"

[[ -z "$(git status --porcelain)" ]] || { echo "Kaydedilmemiş değişiklik var."; exit 1; }
[[ -z "$(git ls-remote --tags origin "$TAG")" ]] || { echo "$TAG zaten yayımlandı; app.env içindeki sürümü artır."; exit 1; }

UNIVERSAL=1 ./build.sh
APP="build/$APP_NAME.app"
codesign --verify --strict -R="anchor apple generic and certificate leaf[subject.OU] = \"$TEAM_ID\"" "$APP" \
  || { echo "Paket $TEAM_ID ekibinin imzasını taşımıyor; güncelleme olarak kurulamaz."; exit 1; }
ditto -c -k --keepParent "$APP" build/app.zip

git push origin HEAD
gh release create "$TAG" build/app.zip --repo "$REPOSITORY" --target "$(git rev-parse HEAD)" --title "$APP_NAME $APP_VERSION" --notes "$NOTES"
