#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
DIST="$ROOT/dist"
APP="$DIST/PotetoTranslatorEN.app"
CONTENTS="$APP/Contents"
MACOS="$CONTENTS/MacOS"
RESOURCES="$CONTENTS/Resources"

echo "=== 1/4 Preparing isolated Swift toolchain (system directories untouched) ==="
CLT="/Library/Developer/CommandLineTools"
FIX="/tmp/poteto-clt-fix"
if [ ! -e "$FIX/swift" ]; then
  rm -rf "$FIX"; mkdir -p "$FIX/include/swift"
  ln -s "$CLT/usr/lib/swift" "$FIX/swift"
  for f in "$CLT/usr/include/"*; do
    b="$(basename "$f")"
    [ "$b" = "swift" ] || ln -s "$f" "$FIX/include/$b"
  done
  ln -s "$CLT/usr/include/swift/bridging" "$FIX/include/swift/bridging"
  ln -s "$CLT/usr/include/swift/bridging.modulemap" "$FIX/include/swift/bridging.modulemap"
fi

SDK="$CLT/SDKs/MacOSX14.5.sdk"
[ -d "$SDK" ] || SDK="$CLT/SDKs/MacOSX14.4.sdk"
[ -d "$SDK" ] || SDK="$CLT/SDKs/MacOSX.sdk"
echo "resource-dir=$FIX/swift  sdk=$SDK"

echo "=== 2/4 Compiling Swift sources ==="
mkdir -p "$MACOS" "$RESOURCES"
swiftc -swift-version 5 -O \
  -target arm64-apple-macosx13.0 \
  -resource-dir "$FIX/swift" \
  -sdk "$SDK" \
  "$ROOT"/Sources/*.swift \
  -o "$MACOS/PotetoTranslatorEN"

echo "=== 3/4 Assembling .app bundle with bundled resources (ad-hoc signature) ==="
cp "$ROOT"/Resources/* "$RESOURCES/"
cat > "$CONTENTS/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Poteto Prompt Translator</string>
  <key>CFBundleDisplayName</key><string>Poteto Prompt Translator</string>
  <key>CFBundleExecutable</key><string>PotetoTranslatorEN</string>
  <key>CFBundleIdentifier</key><string>com.poteto.prompt-translator-en</string>
  <key>CFBundleVersion</key><string>1.0.0</string>
  <key>CFBundleShortVersionString</key><string>1.0.0</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIconName</key><string>AppIcon</string>
  <key>LSUIElement</key><true/>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSMicrophoneUsageDescription</key><string>Used for voice input of prompts. Audio is recognized in memory only, never written to disk or uploaded.</string>
  <key>NSSpeechRecognitionUsageDescription</key><string>Used to turn spoken requests into text. On-device recognition is used by default.</string>
</dict>
</plist>
PLIST
codesign --force --deep --sign - "$APP"

echo "=== 4/4 Running --selftest ==="
"$MACOS/PotetoTranslatorEN" --selftest
