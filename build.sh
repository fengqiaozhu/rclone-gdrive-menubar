#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_DIR="${HOME}/Applications/GDriveStatus.app"
WEBGUI_DIR="${HOME}/.config/rclone/webgui"
PLIST_PATH="${HOME}/Library/LaunchAgents/org.rclone.gdrive-menubar.plist"

echo "==> Building GDriveStatus.app..."
mkdir -p "${APP_DIR}/Contents/MacOS"
cp "${SCRIPT_DIR}/Info.plist" "${APP_DIR}/Contents/Info.plist"
swiftc -O -framework Cocoa "${SCRIPT_DIR}/main.swift" -o "${APP_DIR}/Contents/MacOS/GDriveStatus"
codesign --force --deep --sign - "${APP_DIR}"

if [ -f "${SCRIPT_DIR}/webgui/index.html" ]; then
  echo "==> Installing local Web dashboard to ${WEBGUI_DIR}..."
  mkdir -p "${WEBGUI_DIR}"
  cp "${SCRIPT_DIR}/webgui/index.html" "${WEBGUI_DIR}/index.html"
fi

if [ "${1:-}" = "--install-agent" ]; then
  echo "==> Installing LaunchAgent (${PLIST_PATH})..."
  mkdir -p "${HOME}/Library/LaunchAgents" "${HOME}/Library/Logs/rclone"
  cat > "${PLIST_PATH}" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>org.rclone.gdrive-menubar</string>
    <key>ProgramArguments</key>
    <array>
        <string>${APP_DIR}/Contents/MacOS/GDriveStatus</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <dict>
        <key>SuccessfulExit</key>
        <false/>
    </dict>
    <key>ProcessType</key>
    <string>Interactive</string>
    <key>StandardOutPath</key>
    <string>${HOME}/Library/Logs/rclone/menubar-stdout.log</string>
    <key>StandardErrorPath</key>
    <string>${HOME}/Library/Logs/rclone/menubar-stderr.log</string>
</dict>
</plist>
EOF
  UID_NUM="$(id -u)"
  launchctl bootout "gui/${UID_NUM}/org.rclone.gdrive-menubar" 2>/dev/null || true
  sleep 0.5
  launchctl bootstrap "gui/${UID_NUM}" "${PLIST_PATH}"
  echo "==> LaunchAgent started."
elif launchctl print "gui/$(id -u)/org.rclone.gdrive-menubar" >/dev/null 2>&1; then
  echo "==> Restarting running LaunchAgent..."
  launchctl kickstart -k "gui/$(id -u)/org.rclone.gdrive-menubar"
fi

echo "==> Done: ${APP_DIR}"
