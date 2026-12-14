#!/bin/bash
# Build and sign a pkg for the notarization step. Optionally pass its output path.
# ADHOC=1 builds an ad-hoc signed, unsigned pkg to check the payload only; never distribute it.
set -euo pipefail
# The release workflow runs with umask 077; Installer applies the modes recorded here.
umask 022
if [[ "${ADHOC:-}" == 1 ]]; then
  TEAM='' APP_SIGN_IDENTITY=- PKG_SIGN_IDENTITY=''
else
  : "${TEAM:?Use the same Apple Developer team as scripts/testflight.sh}"
  : "${APP_SIGN_IDENTITY:?Set the Developer ID Application identity}"
  : "${PKG_SIGN_IDENTITY:?Set the Developer ID Installer identity}"
fi
if (( $# > 1 )); then
  echo "Usage: $0 [output.pkg]" >&2
  exit 2
fi
destination=${1:-}
if [[ -n "$destination" && "$destination" != /* ]]; then destination="$PWD/$destination"; fi
cd "$(dirname "$0")/.."
OUT=$(mktemp -d "${TMPDIR:-/tmp}/kinwall-mac-package.XXXXXX")
trap 'rm -r "$OUT"' EXIT
VERSION=$(node -p "require('./package.json').version")
BUILD=$(node -p "const [a,b,c]=require('./package.json').version.split('.').map(Number); a*10000+b*100+c")
xcodebuild -project mac/KinwallMac.xcodeproj -scheme KinwallMac -configuration Release \
  -derivedDataPath "$OUT/build" -arch arm64 -arch x86_64 ONLY_ACTIVE_ARCH=NO \
  DEVELOPMENT_TEAM="$TEAM" CODE_SIGN_IDENTITY="$APP_SIGN_IDENTITY" \
  KINWALL_VERSION="$VERSION" KINWALL_BUILD="$BUILD" build
APP="$OUT/build/Build/Products/Release/Kinwall Helper.app"
DAEMON="$OUT/build/Build/Products/Release/KinwallDaemon"
# Verify the seal and nested code, then audit every Mach-O, including code stored as a resource.
codesign --verify --deep --strict "$APP"
verify=( "$APP/Contents/MacOS/Kinwall Helper" "$DAEMON" )
find "$APP" -type f -print0 > "$OUT/app-files"
while IFS= read -r -d '' path; do
  if [[ "$path" == "${verify[0]}" ]]; then continue; fi
  kind=$(file -b "$path")
  if [[ "$kind" == *Mach-O* ]]; then verify+=("$path"); fi
done < "$OUT/app-files"
if [[ -n "$TEAM" ]]; then mac/verify-signing.sh "${verify[@]}"; fi
ROOT="$OUT/root"
mkdir -p "$ROOT/Applications" "$ROOT/Library/PrivilegedHelperTools" "$ROOT/Library/LaunchDaemons" "$ROOT/Library/LaunchAgents"
ditto "$APP" "$ROOT/Applications/Kinwall Helper.app"
cp "$DAEMON" "$ROOT/Library/PrivilegedHelperTools/family.kinwall.mac.daemon"
cp mac/Packaging/family.kinwall.mac.uninstall "$ROOT/Library/PrivilegedHelperTools/"
cp mac/Packaging/family.kinwall.mac.daemon.plist "$ROOT/Library/LaunchDaemons/"
cp mac/Packaging/family.kinwall.mac.agent.plist "$ROOT/Library/LaunchAgents/"
# Plain modes whatever the umask. PrivilegedHelperTools is 1755 in case Installer creates it.
chmod -R u=rwX,go=rX "$ROOT"
chmod 755 "$ROOT/Applications/Kinwall Helper.app/Contents/MacOS/"* "$ROOT/Library/PrivilegedHelperTools/family.kinwall.mac."{daemon,uninstall}
chmod 644 "$ROOT/Library/LaunchDaemons/"*.plist "$ROOT/Library/LaunchAgents/"*.plist
chmod 1755 "$ROOT/Library/PrivilegedHelperTools"
sign_args=()
if [[ -n "$PKG_SIGN_IDENTITY" ]]; then sign_args=(--timestamp --sign "$PKG_SIGN_IDENTITY"); fi
if [[ -n "${SIGNING_KEYCHAIN:-}" ]]; then sign_args+=(--keychain "$SIGNING_KEYCHAIN"); fi
pkgbuild --root "$ROOT" --scripts mac/Packaging/scripts --identifier family.kinwall.mac.pkg \
  --version "$VERSION" --install-location / --ownership recommended --info mac/Packaging/PackageInfo \
  ${sign_args[@]+"${sign_args[@]}"} "$OUT/Kinwall-Helper.pkg"
if [[ -n "$PKG_SIGN_IDENTITY" ]]; then pkgutil --check-signature "$OUT/Kinwall-Helper.pkg"; fi
mac/check-pkg.sh "$OUT/Kinwall-Helper.pkg"
if [[ -z "$destination" ]]; then
  destination="$(mktemp -d "${TMPDIR:-/tmp}/kinwall-mac-signed.XXXXXX")/Kinwall-Helper.pkg"
fi
mv -f "$OUT/Kinwall-Helper.pkg" "$destination"
if [[ -n "$PKG_SIGN_IDENTITY" ]]; then
  echo "Signed package awaiting notarization: $destination"
else
  echo "Ad-hoc package for payload checks only: $destination"
fi
