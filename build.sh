#!/usr/bin/env bash
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
echo "==> Validating JS syntax..."
node --check "$DIR/hooks/hook.mjs"
node --check "$DIR/sidecars/speed_panel/main.mjs"
node --check "$DIR/sidecars/speed_panel/app.js"

if [[ "$(uname -s)" == "Darwin" ]]; then
  if ! command -v clang >/dev/null 2>&1; then
    echo "ERROR: clang not found. Run: xcode-select --install" >&2
    exit 1
  fi
  echo "==> Building macOS Retina HUD (TokenSpeedHUD.app) for $(uname -m)..."
  APP_CONTENTS="$DIR/bin/TokenSpeedHUD.app/Contents"
  mkdir -p "$APP_CONTENTS/MacOS"
  cat > "$APP_CONTENTS/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key>
  <string>com.antigravity.plugin.token-speed-hud</string>
  <key>CFBundleName</key>
  <string>TokenSpeedHUD</string>
  <key>CFBundleExecutable</key>
  <string>token-speed-hud</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
PLIST
  clang -Wall -O2 -fobjc-arc -framework Cocoa -framework CoreGraphics -framework ApplicationServices \
    "$DIR/hud/hud.m" -o "$APP_CONTENTS/MacOS/token-speed-hud"
  codesign --force --deep --sign - --identifier com.antigravity.plugin.token-speed-hud "$DIR/bin/TokenSpeedHUD.app" 2>/dev/null || true
  node -e 'process.stdout.write(process.arch)' > "$APP_CONTENTS/.built-arch"
  echo "==> Built successfully: $APP_CONTENTS/MacOS/token-speed-hud"
else
  echo "==> Non-macOS platform detected: Sidecar panel & Hooks require no compilation and work out of the box."
fi
