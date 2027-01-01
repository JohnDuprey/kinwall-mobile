#!/bin/bash
# Renders every widget, Live Activity layout and Watch complication to PNGs and contact sheets, so
# layout changes can be checked at every size without placing widgets by hand. The widget sources
# are compiled together with KinwallKit and a small app (Shots.swift, WatchShots.swift) that draws
# each view with ImageRenderer. Copies read \.shotFamily instead of \.widgetFamily (which can't be
# set outside WidgetKit), and la.py swaps the Live Activity context for a stand-in; the repo's files
# are never changed. The expanded Dynamic Island is
# only an approximation (medicine's at large text, cut at 160 points). Not covered: Watch corner complications.
#
#   scripts/widget-shots/run.sh [output dir]     # needs an iPhone and an Apple Watch simulator
# Set SHOTS_IPHONE and SHOTS_WATCH to dedicated simulator UUIDs to avoid shared devices.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); repo=$(cd "$here/../.." && pwd)
out="${1:-${TMPDIR:-/tmp}/kinwall-widget-shots}"; rm -rf "$out"; mkdir -p "$out"

prepare() { # $1 app name, $2 main file, $3.. widget files
  local app=$1 main=$2; shift 2
  local src="$out/$app-src"; mkdir -p "$src" "$out/$app.app"
  cp "$repo"/KinwallKit/Sources/KinwallKit/*.swift "$src/"
  for f in "$@"; do cp "$repo/$f" "$src/W_$(basename "$f")"; done
  cp "$here/$main" "$src/"
  sed -i '' -e 's/^@main$//' -e '/KinwallLiveActivity()/d' -e '/KinwallControls().body/d' -e '/^private extension String { var nilIfEmpty/d' \
    -e 's/^import KinwallKit$//' -e 's/@Environment(\\\.widgetFamily)/@Environment(\\.shotFamily)/' "$src"/W_*.swift
}
compile() { # $1 app name, $2 sdk, $3 target
  xcrun swiftc -parse-as-library -swift-version 5 -sdk "$(xcrun --sdk "$2" --show-sdk-path)" -target "$3" -module-name "$1" -O "$out/$1-src"/*.swift -o "$out/$1.app/$1"
}
plist() { # $1 app, $2 extra keys
  cat > "$out/$1.app/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>dev.kinwall.$1</string><key>CFBundleExecutable</key><string>$1</string>
<key>CFBundlePackageType</key><string>APPL</string><key>CFBundleVersion</key><string>1</string><key>CFBundleShortVersionString</key><string>1</string>$2</dict></plist>
P
  codesign -s - "$out/$1.app" >/dev/null 2>&1 || true
}
shoot() { # $1 device, $2 app
  xcrun simctl boot "$1" 2>/dev/null || true
  xcrun simctl install "$1" "$out/$2.app"
  if [ "$2" = Shots ]; then
    rm -f "$(xcrun simctl get_app_container "$1" "dev.kinwall.Shots" data)/Documents/locked-widget-providers-passed"
  fi
  xcrun simctl launch --console-pty "$1" "dev.kinwall.$2" >/dev/null 2>&1 || true
  cp -R "$(xcrun simctl get_app_container "$1" "dev.kinwall.$2" data)/Documents/shots/." "$out/png/"
}
device() { xcrun simctl list devices available | grep -E "$1" | head -1 | grep -oE '[0-9A-F-]{36}'; }

mkdir -p "$out/png"
prepare Shots Shots.swift targets/widgets/{KinwallWidgets,InteractiveWidgets,HealthWidgets,MoreWidgets,WidgetIntents}.swift modules/kinwall-native/ios/{KinwallActivityAttributes,SealedActivity,SealedPush,PushStore}.swift
cp "$repo/test/swift/LockedWidgetProviders.swift" "$out/Shots-src/"
sed -i '' '/^import KinwallKit$/d' "$out/Shots-src/LockedWidgetProviders.swift"
python3 "$here/la.py" "$repo/targets/widgets/LiveActivities.swift" "$out/Shots-src/W_LiveActivities.swift"
sed -e 's/^import KinwallKit$//' -e '/^internal import KinwallNative/d' "$repo/native/ios/LiveActivityIntents.swift" > "$out/Shots-src/LiveActivityIntents.swift"
compile Shots iphonesimulator arm64-apple-ios18.0-simulator
if [ -d "$repo/targets/widgets/Assets.xcassets" ]; then
  xcrun actool "$repo/targets/widgets/Assets.xcassets" --compile "$out/Shots.app" --platform iphonesimulator --minimum-deployment-target 18.0 --target-device iphone --target-device ipad >/dev/null
fi
plist Shots '<key>UILaunchScreen</key><dict/><key>MinimumOSVersion</key><string>18.0</string><key>UIDeviceFamily</key><array><integer>1</integer><integer>2</integer></array>'
prepare WatchShots WatchShots.swift targets/watch-widgets/WatchComplications.swift targets/watch/TimerRow.swift
compile WatchShots watchsimulator arm64-apple-watchos10.0-simulator
plist WatchShots '<key>WKApplication</key><true/><key>WKWatchOnly</key><true/><key>MinimumOSVersion</key><string>10.0</string>'
shoot "${SHOTS_IPHONE:-$(device 'iPhone 1[6-9] Pro \(')}" Shots
test -f "$(xcrun simctl get_app_container "${SHOTS_IPHONE:-$(device 'iPhone 1[6-9] Pro \(')}" dev.kinwall.Shots data)/Documents/locked-widget-providers-passed"
shoot "${SHOTS_WATCH:-$(device 'Apple Watch')}" WatchShots
python3 -I "$here/sheet.py" "$out/png" "$out/sheets" >/dev/null
echo "$(ls "$out/png" | wc -l | tr -d ' ') images; contact sheets in $out/sheets"
