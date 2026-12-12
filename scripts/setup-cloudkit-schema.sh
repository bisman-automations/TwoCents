#!/usr/bin/env bash
# Creates the full CloudKit schema in the Development environment, including the
# system cloudkit.share type, then opens the CloudKit Console to deploy it to Production.
#
# Run it on your Mac (no iPhone needed):
#
#   scripts/setup-cloudkit-schema.sh
#
# (or TEAM_ID=ABCDE12345 scripts/setup-cloudkit-schema.sh to pick the team yourself)
#
# It builds a Debug copy of the Mac app and runs it in schema setup mode (a throwaway
# store, so your real budget data isn't touched), then prints the result. The Mac app
# uses the same iCloud container as the iPhone app, so this creates the whole schema.
#
# To use a connected iPhone instead (the old way), run it with --iphone. That replaces
# the TestFlight copy on the iPhone; reinstall it from TestFlight afterwards.
set -euo pipefail

cd "$(dirname "$0")/.."

# TEAM_ID is optional: without it, the Team ID is read from the Apple Development
# certificate in your keychain (the one Xcode uses to run apps on your iPhone).
if [ -z "${TEAM_ID:-}" ] || [ "${TEAM_ID}" = "YOUR_TEAM_ID" ]; then
  TEAM_ID=$(security find-certificate -c "Apple Development" -p 2>/dev/null \
    | openssl x509 -noout -subject -nameopt multiline 2>/dev/null \
    | awk -F' = ' '/organizationalUnitName/ {print $2; exit}' || true)
  if [ -z "$TEAM_ID" ]; then
    echo "Couldn't find your Team ID automatically."
    echo "Find it at https://developer.apple.com/account (Membership details), then run:"
    echo "  TEAM_ID=ABCDE12345 $0"
    exit 1
  fi
  echo "▸ Using Team ID from your Apple Development certificate"
fi
BUNDLE_ID=$(grep -E '^\s+APP_BUNDLE_ID:' project.yml | head -1 | awk '{print $2}')
CONTAINER_ID=$(grep -E '^\s+ICLOUD_CONTAINER_ID:' project.yml | head -1 | awk '{print $2}')
BUILD_DIR="build/schema-setup"

command -v xcodegen >/dev/null || { echo "Installing XcodeGen…"; brew install xcodegen; }

finish() {
  local log="$1" where="$2"
  if grep -q "TWOCENTS_SCHEMA_OK" "$log"; then
    echo
    echo "✅ Development schema is complete, including cloudkit.share."
    echo
    echo "Next, in the CloudKit Console (opening now): Development → Deploy Schema Changes… → Deploy."
    [ -n "$where" ] && echo "Then reinstall Two Cents from TestFlight on $where (this replaced it with a Debug copy)."
    open "https://icloud.developer.apple.com/dashboard/database/teams/$TEAM_ID/containers/$CONTAINER_ID/environments/DEVELOPMENT/types"
  else
    echo
    echo "❌ Schema setup didn't finish. Full output:"
    cat "$log"
    exit 1
  fi
}

if [ "${1:-}" != "--iphone" ]; then
  echo "▸ Generating the Xcode project…"
  xcodegen generate --quiet
  echo "▸ Building a Debug copy of the Mac app (CloudKit Development environment)…"
  xcodebuild build \
    -project TwoCents.xcodeproj \
    -scheme TwoCentsMac \
    -configuration Debug \
    -destination "platform=macOS" \
    -derivedDataPath "$BUILD_DIR" \
    -allowProvisioningUpdates \
    DEVELOPMENT_TEAM="$TEAM_ID" \
    -quiet
  APP_PATH=$(find "$BUILD_DIR/Build/Products/Debug" -maxdepth 1 -name "*.app" | head -1)
  [ -n "$APP_PATH" ] || { echo "Build finished but no .app was found."; exit 1; }
  EXECUTABLE=$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$APP_PATH/Contents/Info.plist")
  echo "▸ Running schema setup (takes up to a minute; a Two Cents window may flash open)…"
  LOG=$(mktemp)
  "$APP_PATH/Contents/MacOS/$EXECUTABLE" -initializeCloudKitSchema 2>&1 | tee "$LOG" | grep --line-buffered "TWOCENTS" || true
  finish "$LOG" ""
  exit 0
fi

echo "▸ Looking for a connected iPhone…"
DEVICES_JSON=$(mktemp)
xcrun devicectl list devices --json-output "$DEVICES_JSON" >/dev/null 2>&1 || true
DEVICE_LINE=$(python3 - "$DEVICES_JSON" <<'PY' || true
import json, sys
try:
    devices = json.load(open(sys.argv[1]))["result"]["devices"]
except Exception:
    devices = []
def usable(d):
    hw, conn = d.get("hardwareProperties", {}), d.get("connectionProperties", {})
    return (hw.get("platform") == "iOS" and hw.get("deviceType", "iPhone") == "iPhone"
            and conn.get("pairingState") == "paired"
            and conn.get("tunnelState") in ("connected", "available", "disconnected"))
# Prefer a device that's connected right now
devices.sort(key=lambda d: d.get("connectionProperties", {}).get("tunnelState") != "connected")
for d in devices:
    if usable(d):
        print(d["hardwareProperties"]["udid"], d.get("deviceProperties", {}).get("name", "iPhone"))
        break
PY
)
rm -f "$DEVICES_JSON"
DEVICE_UDID=${DEVICE_LINE%% *}
DEVICE_NAME=${DEVICE_LINE#* }
if [ -z "$DEVICE_UDID" ]; then
  echo "No paired iPhone found. This is what your Mac sees:"
  xcrun devicectl list devices || true
  echo
  echo "Connect the iPhone with a cable, unlock it, tap Trust if asked, and make sure"
  echo "Settings → Privacy & Security → Developer Mode is on. Then run this again."
  exit 1
fi
echo "  Using $DEVICE_NAME ($DEVICE_UDID)"

echo "▸ Generating the Xcode project…"
xcodegen generate --quiet

echo "▸ Building a Debug copy (CloudKit Development environment)…"
xcodebuild build \
  -project TwoCents.xcodeproj \
  -scheme TwoCents \
  -configuration Debug \
  -destination "id=$DEVICE_UDID" \
  -derivedDataPath "$BUILD_DIR" \
  -allowProvisioningUpdates \
  DEVELOPMENT_TEAM="$TEAM_ID" \
  -quiet

APP_PATH=$(find "$BUILD_DIR/Build/Products/Debug-iphoneos" -maxdepth 1 -name "*.app" | head -1)
[ -n "$APP_PATH" ] || { echo "Build finished but no .app was found."; exit 1; }

echo "▸ Installing on ${DEVICE_NAME}…"
xcrun devicectl device install app --device "$DEVICE_UDID" "$APP_PATH" >/dev/null

echo "▸ Running schema setup (keep the iPhone unlocked; this takes up to a minute)…"
LOG=$(mktemp)
xcrun devicectl device process launch \
  --device "$DEVICE_UDID" \
  --console \
  --terminate-existing \
  "$BUNDLE_ID" -- -initializeCloudKitSchema 2>&1 | tee "$LOG" | grep --line-buffered "TWOCENTS" || true

finish "$LOG" "$DEVICE_NAME"
