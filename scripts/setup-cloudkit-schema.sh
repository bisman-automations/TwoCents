#!/usr/bin/env bash
# Creates the full CloudKit schema in the Development environment, including the
# system cloudkit.share type, then opens the CloudKit Console to deploy it to Production.
#
# Run it on your Mac with your iPhone connected and unlocked:
#
#   TEAM_ID=ABCDE12345 scripts/setup-cloudkit-schema.sh
#
# It builds a Debug copy of Two Cents, installs it on the iPhone, launches it in schema
# setup mode (a throwaway store, so your real budget data isn't touched), and prints
# the result. Afterwards, reinstall Two Cents from TestFlight.
set -euo pipefail

cd "$(dirname "$0")/.."

: "${TEAM_ID:?Set TEAM_ID to your Apple Developer Team ID, e.g. TEAM_ID=ABCDE12345 $0}"
BUNDLE_ID=$(grep -E '^\s+APP_BUNDLE_ID:' project.yml | head -1 | awk '{print $2}')
CONTAINER_ID=$(grep -E '^\s+ICLOUD_CONTAINER_ID:' project.yml | head -1 | awk '{print $2}')
BUILD_DIR="build/schema-setup"

command -v xcodegen >/dev/null || { echo "Installing XcodeGen…"; brew install xcodegen; }

echo "▸ Looking for a connected iPhone…"
DEVICES_JSON=$(mktemp)
xcrun devicectl list devices --json-output "$DEVICES_JSON" >/dev/null
read -r DEVICE_UDID DEVICE_NAME < <(python3 - "$DEVICES_JSON" <<'PY'
import json, sys
devices = json.load(open(sys.argv[1]))["result"]["devices"]
for d in devices:
    hw, conn = d.get("hardwareProperties", {}), d.get("connectionProperties", {})
    if hw.get("platform") == "iOS" and conn.get("tunnelState") in ("connected", "available"):
        print(hw.get("udid"), d.get("deviceProperties", {}).get("name", "iPhone"))
        break
PY
)
rm -f "$DEVICES_JSON"
[ -n "${DEVICE_UDID:-}" ] || { echo "No connected iPhone found. Connect it with a cable (or on the same Wi-Fi), unlock it, and try again."; exit 1; }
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

echo "▸ Installing on $DEVICE_NAME…"
xcrun devicectl device install app --device "$DEVICE_UDID" "$APP_PATH" >/dev/null

echo "▸ Running schema setup (keep the iPhone unlocked; this takes up to a minute)…"
LOG=$(mktemp)
xcrun devicectl device process launch \
  --device "$DEVICE_UDID" \
  --console \
  --terminate-existing \
  "$BUNDLE_ID" -initializeCloudKitSchema 2>&1 | tee "$LOG" | grep --line-buffered "TWOCENTS" || true

if grep -q "TWOCENTS_SCHEMA_OK" "$LOG"; then
  echo
  echo "✅ Development schema is complete, including cloudkit.share."
  echo
  echo "Next:"
  echo "  1. In the CloudKit Console (opening now): Development → Deploy Schema Changes… → Deploy."
  echo "     The list should include \"Create cloudkit.share type\"."
  echo "  2. Reinstall Two Cents from TestFlight on $DEVICE_NAME (this replaced it with a Debug copy)."
  open "https://icloud.developer.apple.com/dashboard/database/teams/$TEAM_ID/containers/$CONTAINER_ID/environments/DEVELOPMENT/types"
else
  echo
  echo "❌ Schema setup didn't finish. Full output:"
  cat "$LOG"
  exit 1
fi
