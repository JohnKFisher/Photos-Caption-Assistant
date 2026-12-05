#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
INFO_PLIST_SOURCE="$ROOT_DIR/Sources/PhotosCaptionAssistant/Resources/Info.plist"
PROMPTS_SOURCE_DIR="$ROOT_DIR/Prompts"
APP_NAME="Photos Caption Assistant"
EXECUTABLE_NAME="PhotosCaptionAssistant"
APP_BUNDLE="${1:-$ROOT_DIR/dist/$APP_NAME.app}"
BUILD_CATEGORY="${BUILD_CATEGORY:-Development}"
SKIP_CODESIGN="${SKIP_CODESIGN:-0}"
ARM64_TRIPLE="arm64-apple-macosx15.0"
X86_64_TRIPLE="x86_64-apple-macosx15.0"
ARM64_SCRATCH_PATH="$ROOT_DIR/.build/packaging/$BUILD_CATEGORY/$ARM64_TRIPLE"
X86_64_SCRATCH_PATH="$ROOT_DIR/.build/packaging/$BUILD_CATEGORY/$X86_64_TRIPLE"
UNIVERSAL_DIR="$ROOT_DIR/.build/packaging/$BUILD_CATEGORY/universal"
UNIVERSAL_WORK_DIR=""
ICON_PATH="$ROOT_DIR/Sources/PhotosCaptionAssistant/Resources/AppIcon.icns"
ENTITLEMENTS_PATH="$ROOT_DIR/Sources/PhotosCaptionAssistant/Resources/PhotosCaptionAssistant.entitlements"
CODE_SIGN_IDENTITY="${MACOS_CODESIGN_IDENTITY:-}"

if [[ $# -gt 1 ]]; then
  echo "Usage: $0 [output-app-path]" >&2
  exit 2
fi

case "$BUILD_CATEGORY" in
  Development|Public) ;;
  *) echo "BUILD_CATEGORY must be Development or Public: $BUILD_CATEGORY" >&2; exit 2 ;;
esac

case "$SKIP_CODESIGN" in
  0|1) ;;
  *) echo "SKIP_CODESIGN must be 0 or 1: $SKIP_CODESIGN" >&2; exit 2 ;;
esac

plist_read() {
  /usr/libexec/PlistBuddy -c "Print :$2" "$1"
}

swift_build_product() {
  local triple="$1"
  local scratch_path="$2"

  if [[ "$BUILD_CATEGORY" == "Public" ]]; then
    swift build \
      -c release \
      --triple "$triple" \
      --scratch-path "$scratch_path" \
      --package-path "$ROOT_DIR" \
      -Xswiftc -DPUBLIC_DISTRIBUTION \
      --product "$EXECUTABLE_NAME"
  else
    swift build \
      -c release \
      --triple "$triple" \
      --scratch-path "$scratch_path" \
      --package-path "$ROOT_DIR" \
      --product "$EXECUTABLE_NAME"
  fi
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

if [[ ! -f "$ROOT_DIR/VERSION" || ! -f "$ROOT_DIR/BUILD_NUMBER" ]]; then
  echo "Missing authoritative root VERSION or BUILD_NUMBER file." >&2
  exit 1
fi

CURRENT_VERSION="$(tr -d '\r\n' < "$ROOT_DIR/VERSION")"
CURRENT_BUILD="$(tr -d '\r\n' < "$ROOT_DIR/BUILD_NUMBER")"

if [[ ! "$CURRENT_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "CFBundleShortVersionString must be in major.minor.patch form: $CURRENT_VERSION" >&2
  exit 1
fi

if [[ ! "$CURRENT_BUILD" =~ ^[0-9]+$ ]]; then
  echo "CFBundleVersion must be an integer build number: $CURRENT_BUILD" >&2
  exit 1
fi

if [[ -e "$APP_BUNDLE" || -L "$APP_BUNDLE" ]]; then
  echo "Refusing to overwrite existing app bundle: $APP_BUNDLE" >&2
  exit 1
fi

ARM64_BIN_PATH="$(swift_bin_path "$ARM64_TRIPLE" "$ARM64_SCRATCH_PATH")"
X86_64_BIN_PATH="$(swift_bin_path "$X86_64_TRIPLE" "$X86_64_SCRATCH_PATH")"
ARM64_BINARY="$ARM64_BIN_PATH/$EXECUTABLE_NAME"
X86_64_BINARY="$X86_64_BIN_PATH/$EXECUTABLE_NAME"

swift_build_product "$ARM64_TRIPLE" "$ARM64_SCRATCH_PATH"
swift_build_product "$X86_64_TRIPLE" "$X86_64_SCRATCH_PATH"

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
UNIVERSAL_WORK_DIR="$(mktemp -d "$UNIVERSAL_DIR/build.XXXXXX")"
trap 'rm -rf "$UNIVERSAL_WORK_DIR"' EXIT
UNIVERSAL_BINARY="$UNIVERSAL_WORK_DIR/$EXECUTABLE_NAME"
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

mkdir -p "$(dirname "$APP_BUNDLE")"
mkdir "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources/Prompts"
cp "$UNIVERSAL_BINARY" "$APP_BUNDLE/Contents/MacOS/$EXECUTABLE_NAME"
chmod +x "$APP_BUNDLE/Contents/MacOS/$EXECUTABLE_NAME"
cp "$ICON_PATH" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
cp "$PROMPTS_SOURCE_DIR/photoprompt.txt" "$APP_BUNDLE/Contents/Resources/Prompts/photoprompt.txt"
cp "$PROMPTS_SOURCE_DIR/videoprompt.txt" "$APP_BUNDLE/Contents/Resources/Prompts/videoprompt.txt"

cp "$INFO_PLIST_SOURCE" "$APP_BUNDLE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Add :CFBundleDevelopmentRegion string en' "$APP_BUNDLE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Add :CFBundleExecutable string $EXECUTABLE_NAME" "$APP_BUNDLE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Add :CFBundleInfoDictionaryVersion string 6.0' "$APP_BUNDLE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Add :CFBundlePackageType string APPL' "$APP_BUNDLE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Add :CFBundleShortVersionString string $CURRENT_VERSION" "$APP_BUNDLE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Add :CFBundleVersion string $CURRENT_BUILD" "$APP_BUNDLE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Add :LSMinimumSystemVersion string 15.0' "$APP_BUNDLE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Add :NSPrincipalClass string NSApplication' "$APP_BUNDLE/Contents/Info.plist"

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

if [[ "$SKIP_CODESIGN" == "1" ]]; then
  echo "Signing deferred to centralized signing service."
elif [[ -n "$CODE_SIGN_IDENTITY" ]]; then
  codesign --force --sign "$CODE_SIGN_IDENTITY" --options runtime --timestamp \
    --entitlements "$ENTITLEMENTS_PATH" "$APP_BUNDLE"
else
  codesign --force --sign - "$APP_BUNDLE"
fi

# Managed folders can reattach Finder metadata after the bundle is copied.
if xattr -p com.apple.FinderInfo "$APP_BUNDLE" >/dev/null 2>&1; then
  xattr -d com.apple.FinderInfo "$APP_BUNDLE"
fi

if [[ "$SKIP_CODESIGN" == "0" ]]; then
  codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"
fi

echo "Built: $APP_BUNDLE"
echo "Version: $CURRENT_VERSION ($CURRENT_BUILD)"
echo "Architectures: $UNIVERSAL_ARCHS"
echo "Category: $BUILD_CATEGORY"
if [[ "$SKIP_CODESIGN" == "1" ]]; then
  echo "Signing: deferred to centralized service"
elif [[ -n "$CODE_SIGN_IDENTITY" ]]; then
  echo "Signing: Developer ID ($CODE_SIGN_IDENTITY)"
else
  echo "Signing: ad-hoc"
fi
