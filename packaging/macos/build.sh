#!/bin/bash
# Сборка YMcensure для macOS: universal (Apple Silicon + Intel), YMcensure.app и .dmg.
# Запускать на Mac из корня репозитория:   bash packaging/macos/build.sh
# Нужны Go (go.dev/dl) и инструменты Xcode (xcode-select --install).
#
# Как у PulseSync: подпись локальная (codesign -s -), без сертификата Apple и нотаризации —
# при первом запуске macOS спросит, открывать ли программу от неизвестного разработчика.
set -euo pipefail

cd "$(dirname "$0")/../.."
ROOT=$(pwd)
OUT="$ROOT/dist/macos"
VERSION=$(sed -n 's/^var version = "\(v[^"]*\)".*/\1/p' cmd/YMcensure/main.go)
VERSION=${VERSION:-dev}
# FKC_VERSION — другой номер версии в программе (например, старый — проверить автообновление)
LDVER=""
if [ -n "${FKC_VERSION:-}" ]; then
	VERSION=$FKC_VERSION
	LDVER="-X main.version=$FKC_VERSION"
fi
# FKC_REPO — «владелец/репозиторий» на GitHub, откуда программа берёт обновления
if [ -n "${FKC_REPO:-}" ]; then
	LDVER="$LDVER -X ymcensure/internal/app.RepoURL=https://github.com/$FKC_REPO -X ymcensure/internal/app.releaseURL=https://api.github.com/repos/$FKC_REPO/releases/latest"
fi
APP="$OUT/YMcensure.app"
echo "YMcensure $VERSION → $OUT"

command -v go >/dev/null || { echo "нет Go: установите с https://go.dev/dl"; exit 1; }
command -v clang >/dev/null || { echo "нет инструментов Xcode: xcode-select --install"; exit 1; }

rm -rf "$OUT"
mkdir -p "$OUT/bin"

# 1. Программа для обеих архитектур (окно и строка меню — на Cocoa, поэтому CGO)
for ARCH in arm64 amd64; do
	echo "сборка ${ARCH}…"
	CGO_ENABLED=1 GOOS=darwin GOARCH=$ARCH MACOSX_DEPLOYMENT_TARGET=11.0 \
		go build -trimpath -ldflags "-s -w $LDVER" -o "$OUT/bin/YMcensure-$ARCH" ./cmd/YMcensure
done
lipo -create -output "$OUT/bin/YMcensure" "$OUT/bin/YMcensure-arm64" "$OUT/bin/YMcensure-amd64"
lipo -info "$OUT/bin/YMcensure"

# 2. Приложение
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$OUT/bin/YMcensure" "$APP/Contents/MacOS/YMcensure"

# иконка: из assets/icon_black.ico — набор размеров и .icns
ICONSET="$OUT/icon.iconset"
mkdir -p "$ICONSET"
sips -s format png assets/icon_black.ico --out "$OUT/icon.png" >/dev/null
for S in 16 32 128 256 512; do
	sips -z $S $S "$OUT/icon.png" --out "$ICONSET/icon_${S}x${S}.png" >/dev/null
	D=$((S * 2))
	sips -z $D $D "$OUT/icon.png" --out "$ICONSET/icon_${S}x${S}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/icon.icns"

SHORT=${VERSION#v}
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleName</key>
	<string>YMcensure</string>
	<key>CFBundleDisplayName</key>
	<string>YMcensure</string>
	<key>CFBundleIdentifier</key>
	<string>ru.censuregram.ymcensure</string>
	<key>CFBundleExecutable</key>
	<string>YMcensure</string>
	<key>CFBundleIconFile</key>
	<string>icon</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>$SHORT</string>
	<key>CFBundleVersion</key>
	<string>$SHORT</string>
	<key>LSMinimumSystemVersion</key>
	<string>11.0</string>
	<key>LSUIElement</key>
	<true/>
	<key>NSHighResolutionCapable</key>
	<true/>
	<key>NSAppleEventsUsageDescription</key>
	<string>Чтобы закрывать и перезапускать Яндекс Музыку при установке патча.</string>
</dict>
</plist>
PLIST

# 3. Локальная подпись (как у PulseSync)
codesign --force --deep --sign - --timestamp=none "$APP"
codesign --verify --deep --strict "$APP"

# 4. архив для автообновления: программа скачивает его из релиза и меняет приложение сама
#    (имя без версии — по нему программа ищет файл в релизе)
ZIP="$OUT/YMcensure-mac.zip"
ditto -c -k --keepParent "$APP" "$ZIP"

# 5. .dmg: приложение и ярлык «Программы» — перетащить
STAGE="$OUT/dmg"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
DMG="$OUT/YMcensure-$VERSION-universal.dmg"
hdiutil create -volname "YMcensure" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
rm -rf "$STAGE" "$ICONSET" "$OUT/icon.png" "$OUT/bin/YMcensure-arm64" "$OUT/bin/YMcensure-amd64"

echo
echo "готово:"
echo "  приложение: $APP"
echo "  установщик: $DMG"
echo "  для автообновления: $ZIP"
