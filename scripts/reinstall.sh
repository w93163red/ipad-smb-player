#!/bin/zsh
# Keeps the free personal-team build alive: checks the provisioning profile
# expiry and, when under 2 days, rebuilds (Xcode renews the profile) and
# reinstalls over the local network. Skips silently when the iPad is offline.
set -u
DEVICE_ID="${IPAD_UDID:-00008027-001D79880278402E}"
TEAM_ID="${TEAM_ID:-FTQBWUY29S}"
REPO="/Users/ling/code/ipad-player"
APP="/tmp/dd-device/Build/Products/Debug-iphoneos/iPadPlayer.app"
LOG="/tmp/ipadplayer-reinstall.log"
exec >>"$LOG" 2>&1
echo "=== $(date) ==="

if ! xcrun devicectl list devices 2>/dev/null | grep -q "$DEVICE_ID.*connected"; then
  echo "iPad not connected, skip"
  exit 0
fi

NEEDS_BUILD=1
PROFILE="$APP/embedded.mobileprovision"
if [[ -f "$PROFILE" ]]; then
  EXPIRY=$(security cms -D -i "$PROFILE" 2>/dev/null | plutil -extract ExpirationDate raw - 2>/dev/null)
  if [[ -n "$EXPIRY" ]]; then
    EXP_EPOCH=$(date -j -f "%Y-%m-%dT%H:%M:%SZ" "$EXPIRY" +%s 2>/dev/null || echo 0)
    NOW=$(date +%s)
    LEFT=$(( (EXP_EPOCH - NOW) / 86400 ))
    echo "profile expires $EXPIRY (${LEFT}d left)"
    if (( LEFT > 2 )); then NEEDS_BUILD=0; fi
  fi
fi

if (( NEEDS_BUILD )); then
  echo "rebuilding with fresh profile"
  cd "$REPO" || exit 1
  xcodebuild -project iPadPlayer.xcodeproj -scheme iPadPlayer \
    -destination "platform=iOS,id=$DEVICE_ID" -derivedDataPath /tmp/dd-device \
    DEVELOPMENT_TEAM="$TEAM_ID" CODE_SIGN_STYLE=Automatic -allowProvisioningUpdates build \
    || { echo "build failed"; exit 1; }
  xcrun devicectl device install app --device "$DEVICE_ID" "$APP" || { echo "install failed"; exit 1; }
  echo "reinstalled"
else
  echo "profile still fresh, nothing to do"
fi
