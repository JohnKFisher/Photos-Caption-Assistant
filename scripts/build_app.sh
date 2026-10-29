#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
INFO_PLIST_SOURCE="$ROOT_DIR/Sources/PhotosCaptionAssistant/Resources/Info.plist"
PROMPTS_SOURCE_DIR="$ROOT_DIR/Prompts"
APP_NAME="Photos Caption Assistant"
EXECUTABLE_NAME="PhotosCaptionAssistant"
APP_BUNDLE="$ROOT_DIR/dist/$APP_NAME.app"
ARM64_TRIPLE="arm64-apple-macosx15.0"
X86_64_TRIPLE="x86_64-apple-macosx15.0"
ARM64_SCRATCH_PATH="$ROOT_DIR/.build/packaging/$ARM64_TRIPLE"
X86_64_SCRATCH_PATH="$ROOT_DIR/.build/packaging/$X86_64_TRIPLE"
UNIVERSAL_DIR="$ROOT_DIR/.build/packaging/universal"
UNIVERSAL_BINARY="$UNIVERSAL_DIR/$EXECUTABLE_NAME"
ICON_PATH="$ROOT_DIR/Sources/PhotosCaptionAssistant/Resources/AppIcon.icns"
ENTITLEMENTS_PATH="$ROOT_DIR/Sources/PhotosCaptionAssistant/Resources/PhotosCaptionAssistant.entitlements"
CODE_SIGN_IDENTITY="${MACOS_CODESIGN_IDENTITY:-}"

plist_read() {
  /usr/libexec/PlistBuddy -c "Print :$2" "$1"
}

swift_bin_path() {
  local triple="$1"
  local scratch_path="$2"

  swift build \
    --show-bin-path \
    -c release \
    --triple "$triple" \
    --scratch-path "$scratch_path" \
    --package-path "$ROOT_DIR" \
    --product "$EXECUTABLE_NAME"
}

if [[ ! -f "$INFO_PLIST_SOURCE" ]]; then
  echo "Missing source Info.plist: $INFO_PLIST_SOURCE" >&2
  exit 1
fi

if [[ ! -f "$PROMPTS_SOURCE_DIR/photoprompt.txt" || ! -f "$PROMPTS_SOURCE_DIR/videoprompt.txt" ]]; then
  echo "Missing prompt files in: $PROMPTS_SOURCE_DIR" >&2
  exit 1
fi

if [[ ! -f "$ICON_PATH" ]]; then
  echo "Missing app icon: $ICON_PATH" >&2
  exit 1
fi

if [[ ! -f "$ENTITLEMENTS_PATH" ]]; then
  echo "Missing signing entitlements: $ENTITLEMENTS_PATH" >&2
  exit 1
fi

CURRENT_VERSION="$(plist_read "$INFO_PLIST_SOURCE" CFBundleShortVersionString)"
CURRENT_BUILD="$(plist_read "$INFO_PLIST_SOURCE" CFBundleVersion)"

if [[ ! "$CURRENT_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "CFBundleShortVersionString must be in major.minor.patch form: $CURRENT_VERSION" >&2
  exit 1
fi

if [[ ! "$CURRENT_BUILD" =~ ^[0-9]+$ ]]; then
  echo "CFBundleVersion must be an integer build number: $CURRENT_BUILD" >&2
  exit 1
fi

ARM64_BIN_PATH="$(swift_bin_path "$ARM64_TRIPLE" "$ARM64_SCRATCH_PATH")"
X86_64_BIN_PATH="$(swift_bin_path "$X86_64_TRIPLE" "$X86_64_SCRATCH_PATH")"
ARM64_BINARY="$ARM64_BIN_PATH/$EXECUTABLE_NAME"
X86_64_BINARY="$X86_64_BIN_PATH/$EXECUTABLE_NAME"

swift build \
  -c release \
  --triple "$ARM64_TRIPLE" \
  --scratch-path "$ARM64_SCRATCH_PATH" \
  --package-path "$ROOT_DIR" \
  --product "$EXECUTABLE_NAME"
swift build \
  -c release \
  --triple "$X86_64_TRIPLE" \
  --scratch-path "$X86_64_SCRATCH_PATH" \
  --package-path "$ROOT_DIR" \
  --product "$EXECUTABLE_NAME"

if [[ ! -f "$ARM64_BINARY" ]]; then
  echo "Missing arm64 release binary: $ARM64_BINARY" >&2
  exit 1
fi

if [[ ! -f "$X86_64_BINARY" ]]; then
  echo "Missing x86_64 release binary: $X86_64_BINARY" >&2
  exit 1
fi

ARM64_ARCHS="$(lipo -archs "$ARM64_BINARY")"
if [[ "$ARM64_ARCHS" != "arm64" ]]; then
  echo "Expected an arm64-only release binary, found '$ARM64_ARCHS': $ARM64_BINARY" >&2
  exit 1
fi

X86_64_ARCHS="$(lipo -archs "$X86_64_BINARY")"
if [[ "$X86_64_ARCHS" != "x86_64" ]]; then
  echo "Expected an x86_64-only release binary, found '$X86_64_ARCHS': $X86_64_BINARY" >&2
  exit 1
fi

mkdir -p "$UNIVERSAL_DIR"
lipo -create -output "$UNIVERSAL_BINARY" "$ARM64_BINARY" "$X86_64_BINARY"

if [[ ! -f "$UNIVERSAL_BINARY" ]]; then
  echo "Missing universal release binary: $UNIVERSAL_BINARY" >&2
  exit 1
fi

UNIVERSAL_ARCHS="$(lipo -archs "$UNIVERSAL_BINARY")"
for required_arch in arm64 x86_64; do
  if [[ " $UNIVERSAL_ARCHS " != *" $required_arch "* ]]; then
    echo "Universal release binary is missing $required_arch: $UNIVERSAL_BINARY ($UNIVERSAL_ARCHS)" >&2
    exit 1
  fi
done

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources/Prompts"
cp "$UNIVERSAL_BINARY" "$APP_BUNDLE/Contents/MacOS/$EXECUTABLE_NAME"
chmod +x "$APP_BUNDLE/Contents/MacOS/$EXECUTABLE_NAME"
cp "$ICON_PATH" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
cp "$PROMPTS_SOURCE_DIR/photoprompt.txt" "$APP_BUNDLE/Contents/Resources/Prompts/photoprompt.txt"
cp "$PROMPTS_SOURCE_DIR/videoprompt.txt" "$APP_BUNDLE/Contents/Resources/Prompts/videoprompt.txt"

cat > "$APP_BUNDLE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>$APP_NAME</string>
    <key>CFBundleExecutable</key>
    <string>$EXECUTABLE_NAME</string>
    <key>CFBundleIdentifier</key>
    <string>com.jkfisher.PhotosCaptionAssistant</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>$EXECUTABLE_NAME</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$CURRENT_VERSION</string>
    <key>CFBundleVersion</key>
    <string>$CURRENT_BUILD</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>Photos Caption Assistant needs automation access to read from Photos and update captions and keywords in Photos.</string>
    <key>NSPhotoLibraryUsageDescription</key>
    <string>Photos Caption Assistant reads selected photos and videos and writes generated captions and keywords back to Photos.</string>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
PLIST

printf 'APPL????' > "$APP_BUNDLE/Contents/PkgInfo"

APP_INFO_PLIST="$APP_BUNDLE/Contents/Info.plist"
APP_EXECUTABLE="$APP_BUNDLE/Contents/MacOS/$EXECUTABLE_NAME"
if [[ ! -x "$APP_EXECUTABLE" ]]; then
  echo "Missing executable in app bundle: $APP_EXECUTABLE" >&2
  exit 1
fi

if [[ "$(plist_read "$APP_INFO_PLIST" CFBundleExecutable)" != "$EXECUTABLE_NAME" ]]; then
  echo "Bundle executable name does not match: $APP_INFO_PLIST" >&2
  exit 1
fi

if [[ "$(plist_read "$APP_INFO_PLIST" CFBundleShortVersionString)" != "$CURRENT_VERSION" || \
      "$(plist_read "$APP_INFO_PLIST" CFBundleVersion)" != "$CURRENT_BUILD" ]]; then
  echo "Version metadata does not match the source Info.plist: $APP_INFO_PLIST" >&2
  exit 1
fi

plutil -lint "$APP_INFO_PLIST" >/dev/null
cmp -s "$ICON_PATH" "$APP_BUNDLE/Contents/Resources/AppIcon.icns" || {
  echo "App icon was not packaged correctly." >&2
  exit 1
}
cmp -s "$PROMPTS_SOURCE_DIR/photoprompt.txt" "$APP_BUNDLE/Contents/Resources/Prompts/photoprompt.txt" || {
  echo "Photo prompt was not packaged correctly." >&2
  exit 1
}
cmp -s "$PROMPTS_SOURCE_DIR/videoprompt.txt" "$APP_BUNDLE/Contents/Resources/Prompts/videoprompt.txt" || {
  echo "Video prompt was not packaged correctly." >&2
  exit 1
}

xattr -cr "$APP_BUNDLE"

if [[ -n "$CODE_SIGN_IDENTITY" ]]; then
  codesign --force --sign "$CODE_SIGN_IDENTITY" --options runtime --timestamp \
    --entitlements "$ENTITLEMENTS_PATH" "$APP_BUNDLE"
else
  codesign --force --sign - "$APP_BUNDLE"
fi

# Managed folders can reattach Finder metadata after the bundle is copied.
if xattr -p com.apple.FinderInfo "$APP_BUNDLE" >/dev/null 2>&1; then
  xattr -d com.apple.FinderInfo "$APP_BUNDLE"
fi

codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"

echo "Built: $APP_BUNDLE"
echo "Version: $CURRENT_VERSION ($CURRENT_BUILD)"
echo "Architectures: $UNIVERSAL_ARCHS"
if [[ -n "$CODE_SIGN_IDENTITY" ]]; then
  echo "Signing: Developer ID ($CODE_SIGN_IDENTITY)"
else
  echo "Signing: ad-hoc"
fi
