#!/bin/zsh
# Copies the helper tools into the app bundle (runs as an Xcode post-build phase).
#
#   Resources/exiftool/exiftool      ExifTool's Perl script (its lib/ comes from the resources folder reference)
#   Resources/mkvpropedit            MKV/WebM tag editor, with its dylibs in Resources/mkvpropedit-libs
#
# mkvpropedit and its libraries are produced from Homebrew by ../../scripts/bundle-mkvpropedit.sh (the same script
# the Tauri build uses; it rewrites the load paths to @executable_path/../Resources/mkvpropedit-libs, which is
# correct for a binary placed directly in Contents/Resources). If they have not been produced, the app falls
# back to a system install at run time, so this only warns.
set -euo pipefail

ROOT="${SRCROOT:A:h}"
RESOURCES="${TARGET_BUILD_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}"
mkdir -p "$RESOURCES/exiftool"

EXIFTOOL_SCRIPT="$ROOT/src-tauri/exiftool-aarch64-apple-darwin"
if [[ -f "$EXIFTOOL_SCRIPT" ]]; then
  cp -f "$EXIFTOOL_SCRIPT" "$RESOURCES/exiftool/exiftool"
  chmod 755 "$RESOURCES/exiftool/exiftool"
else
  echo "warning: $EXIFTOOL_SCRIPT is missing; Metid will look for a system exiftool" >&2
fi

MKV_BIN="$ROOT/src-tauri/mkvpropedit-aarch64-apple-darwin"
MKV_LIBS="$ROOT/src-tauri/mkvpropedit-libs"
if [[ -f "$MKV_BIN" && -d "$MKV_LIBS" ]]; then
  cp -f "$MKV_BIN" "$RESOURCES/mkvpropedit"
  chmod 755 "$RESOURCES/mkvpropedit"
  rm -rf "$RESOURCES/mkvpropedit-libs"
  cp -R "$MKV_LIBS" "$RESOURCES/mkvpropedit-libs"
else
  echo "warning: bundled mkvpropedit not found (run scripts/bundle-mkvpropedit.sh); MKV/WebM editing will use a system install" >&2
fi
