#!/bin/bash
# Build and sign a local pkg only. Notarization/publication are separate, human-run steps.
set -euo pipefail
: "${TEAM:?Use the same Apple Developer team as scripts/testflight.sh}"
: "${APP_SIGN_IDENTITY:?Set the existing team's Developer ID Application identity}"
: "${PKG_SIGN_IDENTITY:?Set the existing team's Developer ID Installer identity}"
cd "$(dirname "$0")/.."
OUT=$(mktemp -d /tmp/kinwall-mac-package.XXXXXX)
VERSION=$(node -p "require('./package.json').version")
BUILD=$(node -p "const [a,b,c]=require('./package.json').version.split('.').map(Number); a*10000+b*100+c")
xcodebuild -project mac/KinwallMac.xcodeproj -scheme KinwallMac -configuration Release \
  -derivedDataPath "$OUT/build" -arch arm64 -arch x86_64 ONLY_ACTIVE_ARCH=NO \
  DEVELOPMENT_TEAM="$TEAM" CODE_SIGN_IDENTITY="$APP_SIGN_IDENTITY" \
  KINWALL_VERSION="$VERSION" KINWALL_BUILD="$BUILD" build
APP="$OUT/build/Build/Products/Release/Kinwall Helper.app"
DAEMON="$OUT/build/Build/Products/Release/KinwallDaemon"
# Refuse a certificate from a different team rather than reconfigure signing.
for signed_path in "$APP" "$DAEMON"; do
  codesign --verify --strict "$signed_path"
  codesign -dv --verbose=4 "$signed_path" 2>&1 | /usr/bin/grep -Fx "TeamIdentifier=$TEAM" >/dev/null
done
ROOT="$OUT/root"
mkdir -p "$ROOT/Applications" "$ROOT/Library/PrivilegedHelperTools" "$ROOT/Library/LaunchDaemons" "$ROOT/Library/LaunchAgents"
ditto "$APP" "$ROOT/Applications/Kinwall Helper.app"
cp "$DAEMON" "$ROOT/Library/PrivilegedHelperTools/family.kinwall.mac.daemon"
cp mac/Packaging/family.kinwall.mac.daemon.plist "$ROOT/Library/LaunchDaemons/"
cp mac/Packaging/family.kinwall.mac.agent.plist "$ROOT/Library/LaunchAgents/"
pkgbuild --root "$ROOT" --scripts mac/Packaging/scripts --identifier family.kinwall.mac.pkg \
  --version "$VERSION" --install-location / --ownership recommended --sign "$PKG_SIGN_IDENTITY" "$OUT/Kinwall-Helper.pkg"
pkgutil --check-signature "$OUT/Kinwall-Helper.pkg"
echo "Signed package: $OUT/Kinwall-Helper.pkg (not notarized; do not distribute yet)"
