#!/usr/bin/env bash
set -euo pipefail

VERSION="${1:-0.1.0}"
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build"
APP_DIR="$BUILD_DIR/Sutto.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
ZIP_PATH="$BUILD_DIR/Sutto-${VERSION}-arm64.zip"

mkdir -p "$BUILD_DIR"

echo "==> Building Sutto (Release, arm64) version ${VERSION}"
swift build --package-path "$ROOT_DIR" -c release --arch arm64 --product Sutto

BIN_PATH="$(swift build --package-path "$ROOT_DIR" -c release --arch arm64 --show-bin-path)/Sutto"
if [[ ! -x "$BIN_PATH" ]]; then
  echo "ERROR: Built binary not found at $BIN_PATH" >&2
  exit 1
fi

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_PATH" "$MACOS_DIR/Sutto"
chmod +x "$MACOS_DIR/Sutto"
strip -x "$MACOS_DIR/Sutto" 2>/dev/null || true

if [[ ! -d "$ROOT_DIR/Resources/Extensions" ]]; then
  echo "ERROR: Missing $ROOT_DIR/Resources/Extensions" >&2
  exit 1
fi

cp -R "$ROOT_DIR/Resources/"* "$RESOURCES_DIR/"
cp "$ROOT_DIR/Sources/CMD4C/LICENSE-MD4C.md" "$RESOURCES_DIR/LICENSE-MD4C.md"

if [[ ! -f "$RESOURCES_DIR/THIRD-PARTY-NOTICES.txt" ]]; then
  echo "ERROR: Missing $RESOURCES_DIR/THIRD-PARTY-NOTICES.txt" >&2
  exit 1
fi

echo "==> Verifying bundled extension asset checksums (SHA256SUMS)"
(cd "$RESOURCES_DIR/Extensions" && shasum -a 256 -c SHA256SUMS >/dev/null)

swift "$ROOT_DIR/scripts/generate-icon.swift" "$RESOURCES_DIR/AppIcon.icns"

cat > "$CONTENTS_DIR/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>en</string>
	<key>CFBundleLocalizations</key>
	<array>
		<string>en</string>
		<string>ja</string>
	</array>
	<key>CFBundleDisplayName</key>
	<string>Sutto</string>
	<key>CFBundleExecutable</key>
	<string>Sutto</string>
	<key>CFBundleIconFile</key>
	<string>AppIcon</string>
	<key>CFBundleIdentifier</key>
	<string>io.github.satoooh.Sutto</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>Sutto</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>${VERSION}</string>
	<key>CFBundleVersion</key>
	<string>${VERSION}</string>
	<key>LSApplicationCategoryType</key>
	<string>public.app-category.productivity</string>
	<key>LSMinimumSystemVersion</key>
	<string>14.0</string>
	<key>NSHighResolutionCapable</key>
	<true/>
	<key>NSPrincipalClass</key>
	<string>NSApplication</string>
	<key>CFBundleDocumentTypes</key>
	<array>
		<dict>
			<key>CFBundleTypeName</key>
			<string>Markdown Document</string>
			<key>CFBundleTypeRole</key>
			<string>Editor</string>
			<key>LSHandlerRank</key>
			<string>Alternate</string>
			<key>LSItemContentTypes</key>
			<array>
				<string>net.daringfireball.markdown</string>
			</array>
			<key>NSDocumentClass</key>
			<string>SuttoDocument</string>
		</dict>
		<dict>
			<key>CFBundleTypeName</key>
			<string>Plain Text Document</string>
			<key>CFBundleTypeRole</key>
			<string>Editor</string>
			<key>LSHandlerRank</key>
			<string>Alternate</string>
			<key>LSItemContentTypes</key>
			<array>
				<string>public.plain-text</string>
				<string>public.utf8-plain-text</string>
				<string>public.text</string>
			</array>
			<key>NSDocumentClass</key>
			<string>SuttoDocument</string>
		</dict>
	</array>
	<key>UTImportedTypeDeclarations</key>
	<array>
		<dict>
			<key>UTTypeConformsTo</key>
			<array>
				<string>public.plain-text</string>
			</array>
			<key>UTTypeDescription</key>
			<string>Markdown Document</string>
			<key>UTTypeIdentifier</key>
			<string>net.daringfireball.markdown</string>
			<key>UTTypeTagSpecification</key>
			<dict>
				<key>public.filename-extension</key>
				<array>
					<string>md</string>
					<string>markdown</string>
				</array>
			</dict>
		</dict>
	</array>
</dict>
</plist>
EOF

echo "==> Ad-hoc signing $APP_DIR"
codesign --force --deep --sign - "$APP_DIR"

rm -f "$ZIP_PATH"
(cd "$BUILD_DIR" && ditto -c -k --sequesterRsrc --keepParent "Sutto.app" "$ZIP_PATH")

SIZE_BYTES=$(stat -f%z "$ZIP_PATH")
SIZE_MIB=$(python3 -c "print(f'{${SIZE_BYTES} / (1024*1024):.2f}')")
MAX_BYTES=$((20 * 1024 * 1024))

echo "==> Built: $APP_DIR"
echo "==> Archive: $ZIP_PATH (${SIZE_BYTES} bytes, ${SIZE_MIB} MiB)"

if (( SIZE_BYTES > MAX_BYTES )); then
  echo "ERROR: Archive exceeds 20 MiB limit (${SIZE_MIB} MiB)" >&2
  exit 1
fi
