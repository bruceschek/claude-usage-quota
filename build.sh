#!/usr/bin/env bash
# Build ClaudeUsageBar and assemble a proper .app bundle (menu-bar-only).
#
#   ./build.sh             # release build -> ./ClaudeUsageBar.app
#   ./build.sh --run       # build, then (re)launch from the project folder
#   ./build.sh --install   # build, copy to ~/Applications/, relaunch from there
#                          # (required for Launch at Login to work reliably)
set -euo pipefail

cd "$(dirname "$0")"

APP="ClaudeUsageBar"
BUNDLE="$APP.app"
CONFIG="release"
INSTALL_DIR="$HOME/Applications"

echo "==> Compiling ($CONFIG)…"
swift build -c "$CONFIG"
BIN="$(swift build -c "$CONFIG" --show-bin-path)/$APP"

echo "==> Assembling ${BUNDLE}…"
rm -rf "$BUNDLE"
mkdir -p "$BUNDLE/Contents/MacOS" "$BUNDLE/Contents/Resources"
cp "$BIN" "$BUNDLE/Contents/MacOS/$APP"
cp Resources/Info.plist "$BUNDLE/Contents/Info.plist"
RES_BUNDLE="$(swift build -c "$CONFIG" --show-bin-path)/${APP}_${APP}.bundle"
if [[ -d "$RES_BUNDLE" ]]; then
    cp -R "$RES_BUNDLE" "$BUNDLE/Contents/Resources/"
fi

# Ad-hoc codesign so the app launches without Gatekeeper friction.
codesign --force --sign - "$BUNDLE" >/dev/null 2>&1 || true

echo "==> Built $BUNDLE"

if [[ "${1:-}" == "--install" ]]; then
    mkdir -p "$INSTALL_DIR"
    echo "==> Installing to $INSTALL_DIR/${BUNDLE}…"
    pkill -x "$APP" 2>/dev/null || true
    sleep 0.3
    rm -rf "$INSTALL_DIR/$BUNDLE"
    cp -R "$BUNDLE" "$INSTALL_DIR/$BUNDLE"
    echo "==> Launching from ${INSTALL_DIR}…"
    open "$INSTALL_DIR/$BUNDLE"
    echo ""
    echo "    Installed at: $INSTALL_DIR/$BUNDLE"
    echo "    You can now tick 'Launch at login' in the panel."
    echo "    To update: run ./build.sh --install again."
elif [[ "${1:-}" == "--run" ]]; then
    echo "==> Relaunching…"
    pkill -x "$APP" 2>/dev/null || true
    sleep 0.3
    open "$BUNDLE"
fi
