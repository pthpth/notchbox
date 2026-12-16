#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

echo "==> [1/4] Building NotchBox (Release)..."
swift build -c release

BIN_PATH="$ROOT_DIR/.build/release/NotchBox"
strip -x "$BIN_PATH" || true

APP_DEST="${1:-/Applications/NotchBox.app}"
echo "==> [2/4] Assembling app bundle at $APP_DEST..."
rm -rf "$APP_DEST"
mkdir -p "$APP_DEST/Contents/MacOS" "$APP_DEST/Contents/Resources"

cp "$BIN_PATH" "$APP_DEST/Contents/MacOS/NotchBox"
chmod +x "$APP_DEST/Contents/MacOS/NotchBox"

# Generate AppIcon.icns programmatically using Swift + CoreGraphics + iconutil
ICON_TMP="$(mktemp -d)"
ICONSET="$ICON_TMP/AppIcon.iconset"
mkdir -p "$ICONSET"

swift - "$ICONSET" <<'SWIFT_ICON'
import AppKit
import Foundation

let outDir = URL(fileURLWithPath: CommandLine.arguments[1])
let specs: [(Int, String)] = [
    (16, "icon_16x16.png"), (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"), (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"), (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"), (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"), (1024, "icon_512x512@2x.png")
]

for (px, name) in specs {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let rect = NSRect(x: 0, y: 0, width: px, height: px).insetBy(dx: CGFloat(px) * 0.08, dy: CGFloat(px) * 0.08)
    let bgPath = NSBezierPath(roundedRect: rect, xRadius: CGFloat(px) * 0.22, yRadius: CGFloat(px) * 0.22)
    let grad = NSGradient(starting: NSColor(calibratedRed: 0.08, green: 0.11, blue: 0.19, alpha: 1.0),
                          ending: NSColor(calibratedRed: 0.18, green: 0.36, blue: 0.72, alpha: 1.0))!
    grad.draw(in: bgPath, angle: -45)

    // Draw top camera notch pill silhouette
    let notchW = rect.width * 0.52
    let notchH = rect.height * 0.19
    let notchRect = NSRect(x: rect.midX - notchW / 2, y: rect.maxY - notchH, width: notchW, height: notchH)
    NSColor.black.setFill()
    NSBezierPath(roundedRect: notchRect, xRadius: CGFloat(px) * 0.06, yRadius: CGFloat(px) * 0.06).fill()

    // Glowing cyan indicator dot inside notch
    let dotR = CGFloat(px) * 0.055
    let dotRect = NSRect(x: rect.midX - dotR / 2, y: notchRect.midY - dotR / 2, width: dotR, height: dotR)
    NSColor(calibratedRed: 0.35, green: 0.82, blue: 1.0, alpha: 1.0).setFill()
    NSBezierPath(ovalIn: dotRect).fill()

    NSGraphicsContext.restoreGraphicsState()
    let data = rep.representation(using: .png, properties: [:])!
    try data.write(to: outDir.appendingPathComponent(name))
}
SWIFT_ICON

/usr/bin/iconutil -c icns "$ICONSET" -o "$APP_DEST/Contents/Resources/AppIcon.icns"
rm -rf "$ICON_TMP"

cat > "$APP_DEST/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>NotchBox</string>
    <key>CFBundleExecutable</key>
    <string>NotchBox</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.notchbox.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>NotchBox</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>100</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeRole</key>
            <string>Viewer</string>
            <key>CFBundleURLName</key>
            <string>com.notchbox.app</string>
            <key>CFBundleURLSchemes</key>
            <array>
                <string>notchbox</string>
            </array>
        </dict>
    </array>
    <key>NSAppleEventsUsageDescription</key>
    <string>NotchBox controls Apple Music and Spotify playback from the notch.</string>
    <key>NSCalendarsFullAccessUsageDescription</key>
    <string>NotchBox displays upcoming calendar meetings in the notch.</string>
    <key>NSRemindersFullAccessUsageDescription</key>
    <string>NotchBox lets you view and complete Apple Reminders from the notch.</string>
    <key>NSCameraUsageDescription</key>
    <string>NotchBox shows a live camera mirror preview when opened. Nothing is recorded or saved.</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>NotchBox uses microphone access only when recording screen video with audio.</string>
</dict>
</plist>
PLIST

echo -n "APPL????" > "$APP_DEST/Contents/PkgInfo"

echo "==> [3/4] Code-signing $APP_DEST..."
/usr/bin/codesign --force --deep --sign - "$APP_DEST"
/usr/bin/codesign --verify --deep --strict "$APP_DEST"

echo "==> [4/4] Installing notchbox CLI to /opt/homebrew/bin/notchbox..."
cat > /opt/homebrew/bin/notchbox <<'CLI'
#!/bin/sh
# notchbox: Control NotchBox from Terminal via loopback HTTP API (127.0.0.1)
DOMAIN="com.notchbox.app"
PORT="${NOTCHBOX_PORT:-$(defaults read "$DOMAIN" notchbox.localAPIPort 2>/dev/null || echo 52526)}"
TOKEN="${NOTCHBOX_TOKEN:-$(defaults read "$DOMAIN" notchbox.localAPIToken 2>/dev/null)}"
esc() { printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' | tr '\n\t' '  '; }
api() { curl -sS -m 5 -X "$1" "http://127.0.0.1:$PORT$2" -H "Authorization: Bearer $TOKEN" ${3:+-H "Content-Type: application/json" -d "$3"}; echo; }
case "$1" in
  health)     curl -sS -m 5 "http://127.0.0.1:$PORT/v1/health"; echo ;;
  notify|n)   api POST /v1/notice "{\"title\":\"$(esc "$2")\",\"subtitle\":\"$(esc "$3")\",\"color\":\"${4:-blue}\"}" ;;
  progress)   api POST /v1/activity "{\"id\":\"$(esc "$2")\",\"progress\":${3:-50},\"label\":\"$(esc "${4:-$2}")\"}" ;;
  status)     api POST /v1/activity "{\"id\":\"$(esc "$2")\",\"text\":\"$(esc "$3")\",\"label\":\"$(esc "${4:-$2}")\"}" ;;
  done)       api DELETE "/v1/activity/$2" ;;
  timer)      api POST /v1/timer "{\"minutes\":${2:-25}}" ;;
  todo)       api POST /v1/todo "{\"text\":\"$(esc "$2")\"}" ;;
  todos)      api GET /v1/todos ;;
  copy)       api POST /v1/clipboard "{\"text\":\"$(esc "$2")\"}" ;;
  shelf)      shift; list=""; for f in "$@"; do p=$(cd "$(dirname "$f")" && pwd)/$(basename "$f"); list="$list\"$(esc "$p")\","; done
              api POST /v1/shelf "{\"paths\":[${list%,}]}" ;;
  stats)      api GET /v1/stats ;;
  open)       api POST /v1/open "{\"tab\":\"${2:-home}\"}" ;;
  run)        shift; start=$(date +%s); "$@"; code=$?; took=$(( $(date +%s) - start ))
              if [ $code -eq 0 ]; then t="Finished in ${took}s"; c="green"; else t="Failed (exit $code) after ${took}s"; c="red"; fi
              api POST /v1/notice "{\"title\":\"$t\",\"subtitle\":\"$(esc "$*")\",\"color\":\"$c\"}" >/dev/null
              exit $code ;;
  *) cat <<'HELP'
notchbox health                           Verify NotchBox loopback API is up
notchbox stats                            CPU, memory, disk, battery, network as JSON
notchbox notify "Title" ["subtitle"]      Show a toast banner in the notch
notchbox progress <id> <0-100> ["label"]  Show live progress pill in closed notch
notchbox status <id> "text" ["label"]     Show live status pill in closed notch
notchbox done <id>                        Remove live activity pill
notchbox timer [minutes]                  Start countdown timer
notchbox todo "text" | notchbox todos     Add or list to-dos
notchbox copy "text"                      Copy text into clipboard & history
notchbox shelf <files...>                 Add files onto the NotchBox Shelf
notchbox open [tab]                       Open a notch tab (home, files, stats, claude...)
notchbox run <command...>                 Run command and post pass/fail duration notice
HELP
  ;;
esac
CLI
chmod +x /opt/homebrew/bin/notchbox

echo "==> Done! Installed $APP_DEST and /opt/homebrew/bin/notchbox"
