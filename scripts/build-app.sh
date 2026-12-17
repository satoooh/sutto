#!/usr/bin/env bash
set -euo pipefail

VERSION="${1:-0.1.0}"
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build"
APP_DIR="$BUILD_DIR/Sutto.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
FRAMEWORKS_DIR="$CONTENTS_DIR/Frameworks"
PLUGINS_DIR="$CONTENTS_DIR/PlugIns"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
QL_APPEX_DIR="$PLUGINS_DIR/SuttoQuickLook.appex"
ZIP_PATH="$BUILD_DIR/Sutto-${VERSION}-arm64.zip"
SHA_PATH="${ZIP_PATH}.sha256"

FEED_URL="${SUTTO_FEED_URL:-https://github.com/satoooh/sutto/releases/latest/download/appcast.xml}"
SPARKLE_PUBLIC_KEY="${SUTTO_SPARKLE_PUBLIC_KEY:-}"
if [[ -z "$SPARKLE_PUBLIC_KEY" && -f "$ROOT_DIR/Resources/SparklePublicKey.txt" ]]; then
  SPARKLE_PUBLIC_KEY="$(tr -d '[:space:]' < "$ROOT_DIR/Resources/SparklePublicKey.txt")"
fi

if [[ "${REQUIRE_SPARKLE_KEY:-0}" == "1" && -z "$SPARKLE_PUBLIC_KEY" ]]; then
  echo "ERROR: REQUIRE_SPARKLE_KEY=1 requires SUTTO_SPARKLE_PUBLIC_KEY or Resources/SparklePublicKey.txt" >&2
  exit 1
fi

python3 - "$VERSION" "$FEED_URL" "$SPARKLE_PUBLIC_KEY" <<'PY'
import base64, re, sys, urllib.parse

version, feed_url, key = sys.argv[1], sys.argv[2], sys.argv[3]

if not re.fullmatch(r"(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)", version):
    sys.stderr.write(f"ERROR: Version must be a strict numeric SemVer triplet (X.Y.Z), got: {version!r}\n")
    sys.exit(1)

if any(ord(c) <= 0x20 or ord(c) == 0x7F or c in '<>&"\'' for c in feed_url):
    sys.stderr.write("ERROR: SUTTO_FEED_URL contains disallowed whitespace, control, or XML characters\n")
    sys.exit(1)

parsed = urllib.parse.urlparse(feed_url)
try:
    port = parsed.port
except ValueError:
    sys.stderr.write("ERROR: SUTTO_FEED_URL has an invalid port\n")
    sys.exit(1)

if (
    parsed.scheme != "https"
    or not parsed.hostname
    or parsed.username is not None
    or parsed.password is not None
    or (port is not None and not (1 <= port <= 65535))
):
    sys.stderr.write("ERROR: SUTTO_FEED_URL must be an HTTPS URL with a valid hostname and no credentials\n")
    sys.exit(1)

if key:
    if any(ord(c) <= 0x20 or ord(c) == 0x7F for c in key):
        sys.stderr.write("ERROR: SUPublicEDKey contains whitespace or control characters\n")
        sys.exit(1)
    try:
        raw = base64.b64decode(key, validate=True)
    except Exception as exc:
        sys.stderr.write(f"ERROR: Invalid Base64 SUPublicEDKey: {exc}\n")
        sys.exit(1)
    if len(raw) != 32 or all(b == 0 for b in raw):
        sys.stderr.write(f"ERROR: SUPublicEDKey must decode to 32 non-zero bytes (got {len(raw)})\n")
        sys.exit(1)
PY

mkdir -p "$BUILD_DIR"

echo "==> Building Sutto and SuttoQuickLook (Release, arm64) version ${VERSION}"
swift build --package-path "$ROOT_DIR" -c release --arch arm64 --product Sutto
swift build --package-path "$ROOT_DIR" -c release --arch arm64 --product SuttoQuickLook

BIN_DIR="$(swift build --package-path "$ROOT_DIR" -c release --arch arm64 --show-bin-path)"
BIN_PATH="$BIN_DIR/Sutto"
QL_BIN_PATH="$BIN_DIR/SuttoQuickLook"
if [[ ! -x "$BIN_PATH" ]]; then
  echo "ERROR: Built binary not found at $BIN_PATH" >&2
  exit 1
fi
if [[ ! -x "$QL_BIN_PATH" ]]; then
  echo "ERROR: Built Quick Look binary not found at $QL_BIN_PATH" >&2
  exit 1
fi

SPARKLE_FRAMEWORK="$ROOT_DIR/.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
if [[ ! -d "$SPARKLE_FRAMEWORK" ]]; then
  echo "ERROR: Expected Sparkle.framework not found at $SPARKLE_FRAMEWORK" >&2
  exit 1
fi

SPARKLE_LICENSE="$ROOT_DIR/.build/artifacts/sparkle/Sparkle/LICENSE"
if [[ ! -f "$SPARKLE_LICENSE" ]]; then
  SPARKLE_LICENSE="$ROOT_DIR/.build/checkouts/Sparkle/LICENSE"
fi
if [[ ! -f "$SPARKLE_LICENSE" ]]; then
  echo "ERROR: Sparkle LICENSE file not found under $ROOT_DIR/.build" >&2
  exit 1
fi

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$FRAMEWORKS_DIR" "$PLUGINS_DIR" "$RESOURCES_DIR" "$QL_APPEX_DIR/Contents/MacOS"

cp "$BIN_PATH" "$MACOS_DIR/Sutto"
chmod +x "$MACOS_DIR/Sutto"
strip -x "$MACOS_DIR/Sutto" 2>/dev/null || true

cp "$QL_BIN_PATH" "$QL_APPEX_DIR/Contents/MacOS/SuttoQuickLook"
chmod +x "$QL_APPEX_DIR/Contents/MacOS/SuttoQuickLook"
strip -x "$QL_APPEX_DIR/Contents/MacOS/SuttoQuickLook" 2>/dev/null || true

# Strip any leftover build-machine LC_RPATH entries from SuttoQuickLook
QL_RPATHS="$(otool -l "$QL_APPEX_DIR/Contents/MacOS/SuttoQuickLook" | awk '/cmd LC_RPATH/{f=1; next} f && /^[[:space:]]*path /{sub(/^[[:space:]]*path /, ""); sub(/ \(offset [0-9]+\)$/, ""); print; f=0}')"
while IFS= read -r rp; do
  [[ -z "$rp" ]] && continue
  install_name_tool -delete_rpath "$rp" "$QL_APPEX_DIR/Contents/MacOS/SuttoQuickLook"
done <<< "$QL_RPATHS"
FINAL_QL_RPATHS="$(otool -l "$QL_APPEX_DIR/Contents/MacOS/SuttoQuickLook" | awk '/cmd LC_RPATH/{f=1; next} f && /^[[:space:]]*path /{sub(/^[[:space:]]*path /, ""); sub(/ \(offset [0-9]+\)$/, ""); print; f=0}')"
if [[ -n "$FINAL_QL_RPATHS" ]]; then
  echo "ERROR: Unexpected final LC_RPATH entries in SuttoQuickLook: $FINAL_QL_RPATHS" >&2
  exit 1
fi

echo "==> Embedding Sparkle.framework"
ditto "$SPARKLE_FRAMEWORK" "$FRAMEWORKS_DIR/Sparkle.framework"

# Ensure binary resolves @rpath/Sparkle.framework strictly from Contents/Frameworks
EXISTING_RPATHS="$(otool -l "$MACOS_DIR/Sutto" | awk '/cmd LC_RPATH/{f=1; next} f && /^[[:space:]]*path /{sub(/^[[:space:]]*path /, ""); sub(/ \(offset [0-9]+\)$/, ""); print; f=0}')"
HAS_FRAMEWORKS_RPATH=0
while IFS= read -r rp; do
  [[ -z "$rp" ]] && continue
  if [[ "$rp" == "@executable_path/../Frameworks" ]]; then
    HAS_FRAMEWORKS_RPATH=1
  else
    install_name_tool -delete_rpath "$rp" "$MACOS_DIR/Sutto"
  fi
done <<< "$EXISTING_RPATHS"
if [[ "$HAS_FRAMEWORKS_RPATH" -eq 0 ]]; then
  install_name_tool -add_rpath "@executable_path/../Frameworks" "$MACOS_DIR/Sutto"
fi

FINAL_RPATHS="$(otool -l "$MACOS_DIR/Sutto" | awk '/cmd LC_RPATH/{f=1; next} f && /^[[:space:]]*path /{sub(/^[[:space:]]*path /, ""); sub(/ \(offset [0-9]+\)$/, ""); print; f=0}')"
if [[ "$FINAL_RPATHS" != "@executable_path/../Frameworks" ]]; then
  echo "ERROR: Unexpected final LC_RPATH entries: $FINAL_RPATHS" >&2
  exit 1
fi

if [[ ! -d "$ROOT_DIR/Resources/Extensions" ]]; then
  echo "ERROR: Missing $ROOT_DIR/Resources/Extensions" >&2
  exit 1
fi

cp -R "$ROOT_DIR/Resources/"* "$RESOURCES_DIR/"
rm -f "$RESOURCES_DIR/Sutto.entitlements" "$RESOURCES_DIR/SuttoQuickLook.entitlements" "$RESOURCES_DIR/SparklePublicKey.txt"
if [[ ! -f "$RESOURCES_DIR/sutto-cli" ]]; then
  echo "ERROR: Missing $RESOURCES_DIR/sutto-cli" >&2
  exit 1
fi
chmod 0755 "$RESOURCES_DIR/sutto-cli"
if [[ ! -f "$ROOT_DIR/LICENSE" ]]; then
  echo "ERROR: Missing $ROOT_DIR/LICENSE" >&2
  exit 1
fi
cp "$ROOT_DIR/LICENSE" "$RESOURCES_DIR/LICENSE"
cp "$ROOT_DIR/Sources/CMD4C/LICENSE-MD4C.md" "$RESOURCES_DIR/LICENSE-MD4C.md"
cp "$SPARKLE_LICENSE" "$RESOURCES_DIR/LICENSE-Sparkle.txt"

if [[ ! -f "$RESOURCES_DIR/THIRD-PARTY-NOTICES.txt" ]]; then
  echo "ERROR: Missing $RESOURCES_DIR/THIRD-PARTY-NOTICES.txt" >&2
  exit 1
fi

echo "==> Verifying bundled extension asset checksums (SHA256SUMS)"
(cd "$RESOURCES_DIR/Extensions" && shasum -a 256 -c SHA256SUMS >/dev/null)

swift "$ROOT_DIR/scripts/generate-icon.swift" "$RESOURCES_DIR/AppIcon.icns"

SPARKLE_KEY_PLIST=""
if [[ -n "$SPARKLE_PUBLIC_KEY" ]]; then
  SPARKLE_KEY_PLIST=$'\t<key>SUPublicEDKey</key>\n\t<string>'"${SPARKLE_PUBLIC_KEY}"$'</string>\n'
fi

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
	<key>SUFeedURL</key>
	<string>${FEED_URL}</string>
${SPARKLE_KEY_PLIST}	<key>SUEnableAutomaticChecks</key>
	<true/>
	<key>SUAllowsAutomaticUpdates</key>
	<true/>
	<key>SUAutomaticallyUpdate</key>
	<true/>
	<key>SUAllowsPackageUpdates</key>
	<false/>
	<key>SUVerifyUpdateBeforeExtraction</key>
	<true/>
	<key>SUAllowsKeyRotationBeforeExtraction</key>
	<false/>
	<key>SURequireSignedFeed</key>
	<true/>
	<key>SURequireFeedBundleIdentifier</key>
	<true/>
	<key>SUSignedFeedFailureExpirationInterval</key>
	<integer>0</integer>
	<key>SUSendProfileInfo</key>
	<false/>
	<key>SUScheduledCheckInterval</key>
	<integer>86400</integer>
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

plutil -lint "$CONTENTS_DIR/Info.plist" >/dev/null

cat > "$QL_APPEX_DIR/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>en</string>
	<key>CFBundleDisplayName</key>
	<string>Sutto Quick Look</string>
	<key>CFBundleExecutable</key>
	<string>SuttoQuickLook</string>
	<key>CFBundleIdentifier</key>
	<string>io.github.satoooh.Sutto.QuickLook</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>SuttoQuickLook</string>
	<key>CFBundlePackageType</key>
	<string>XPC!</string>
	<key>CFBundleShortVersionString</key>
	<string>${VERSION}</string>
	<key>CFBundleVersion</key>
	<string>${VERSION}</string>
	<key>LSMinimumSystemVersion</key>
	<string>14.0</string>
	<key>NSExtension</key>
	<dict>
		<key>NSExtensionAttributes</key>
		<dict>
			<key>QLIsDataBasedPreview</key>
			<true/>
			<key>QLSupportedContentTypes</key>
			<array>
				<string>net.daringfireball.markdown</string>
				<string>public.markdown</string>
				<string>net.ia.markdown</string>
			</array>
			<key>QLSupportsSearchableItems</key>
			<false/>
		</dict>
		<key>NSExtensionPointIdentifier</key>
		<string>com.apple.quicklook.preview</string>
		<key>NSExtensionPrincipalClass</key>
		<string>SuttoQuickLookPreviewProvider</string>
	</dict>
</dict>
</plist>
EOF

plutil -lint "$QL_APPEX_DIR/Contents/Info.plist" >/dev/null

sign_bundle_inside_out() {
  local identity="$1"
  shift
  local sparkle_ver="$FRAMEWORKS_DIR/Sparkle.framework/Versions/B"
  local target

  for target in \
    "$sparkle_ver/XPCServices/Installer.xpc" \
    "$sparkle_ver/XPCServices/Downloader.xpc" \
    "$sparkle_ver/Autoupdate" \
    "$sparkle_ver/Updater.app" \
    "$FRAMEWORKS_DIR/Sparkle.framework"; do
    if [[ ! -e "$target" ]]; then
      echo "ERROR: Expected Sparkle bundle component missing: $target" >&2
      exit 1
    fi
    codesign --force --sign "$identity" "$@" "$target"
  done

  codesign --force --sign "$identity" "$@" \
    --entitlements "$ROOT_DIR/Resources/SuttoQuickLook.entitlements" \
    "$QL_APPEX_DIR"

  if [[ -n "${DEVELOPER_ID_IDENTITY:-}" ]]; then
    codesign --force --sign "$identity" "$@" \
      --entitlements "$ROOT_DIR/Resources/Sutto.entitlements" \
      "$APP_DIR"
  else
    codesign --force --sign "$identity" "$@" "$APP_DIR"
  fi
}

if [[ -n "${DEVELOPER_ID_IDENTITY:-}" ]]; then
  echo "==> Signing $APP_DIR with Developer ID + Hardened Runtime"
  sign_bundle_inside_out "$DEVELOPER_ID_IDENTITY" --options runtime --timestamp
  codesign --verify --deep --strict --verbose=2 "$APP_DIR"
else
  echo "==> Ad-hoc signing $APP_DIR (set DEVELOPER_ID_IDENTITY for Developer ID release)"
  sign_bundle_inside_out "-"
  codesign --verify --deep --strict "$APP_DIR"
fi

rm -f "$ZIP_PATH" "$SHA_PATH"
(cd "$BUILD_DIR" && ditto -c -k --sequesterRsrc --keepParent "Sutto.app" "$ZIP_PATH")

if [[ "${NOTARIZE:-0}" == "1" ]]; then
  if [[ -z "${DEVELOPER_ID_IDENTITY:-}" || -z "${APPLE_NOTARY_KEY_PATH:-}" || -z "${APPLE_NOTARY_KEY_ID:-}" || -z "${APPLE_NOTARY_ISSUER_ID:-}" ]]; then
    echo "ERROR: NOTARIZE=1 requires DEVELOPER_ID_IDENTITY, APPLE_NOTARY_KEY_PATH, APPLE_NOTARY_KEY_ID, and APPLE_NOTARY_ISSUER_ID" >&2
    exit 1
  fi
  echo "==> Submitting $ZIP_PATH to Apple Notarization service"
  NOTARY_JSON="$(xcrun notarytool submit "$ZIP_PATH" \
    --key "$APPLE_NOTARY_KEY_PATH" \
    --key-id "$APPLE_NOTARY_KEY_ID" \
    --issuer "$APPLE_NOTARY_ISSUER_ID" \
    --wait \
    --output-format json)"

  python3 - "$NOTARY_JSON" <<'PY'
import json, sys
data = json.loads(sys.argv[1])
status = data.get("status")
sub_id = data.get("id", "<unknown>")
print(f"==> Notarization result: status={status} id={sub_id}")
if status != "Accepted":
    sys.stderr.write(f"ERROR: Notarization failed (status={status}, id={sub_id})\n")
    sys.exit(1)
PY

  echo "==> Stapling notarization ticket to $APP_DIR"
  xcrun stapler staple "$APP_DIR"
  xcrun stapler validate "$APP_DIR"
  spctl --assess --type execute --verbose=2 "$APP_DIR"

  echo "==> Re-archiving stapled Sutto.app"
  rm -f "$ZIP_PATH"
  (cd "$BUILD_DIR" && ditto -c -k --sequesterRsrc --keepParent "Sutto.app" "$ZIP_PATH")
fi

(cd "$BUILD_DIR" && shasum -a 256 "$(basename "$ZIP_PATH")" > "$SHA_PATH")

SIZE_BYTES=$(stat -f%z "$ZIP_PATH")
SIZE_MIB=$(python3 -c "print(f'{${SIZE_BYTES} / (1024*1024):.2f}')")
MAX_BYTES=$((20 * 1024 * 1024))

echo "==> Built: $APP_DIR"
echo "==> Archive: $ZIP_PATH (${SIZE_BYTES} bytes, ${SIZE_MIB} MiB)"
echo "==> SHA-256: $(cat "$SHA_PATH")"

if (( SIZE_BYTES > MAX_BYTES )); then
  echo "ERROR: Archive exceeds 20 MiB limit (${SIZE_MIB} MiB)" >&2
  exit 1
fi
