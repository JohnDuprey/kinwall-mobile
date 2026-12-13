#!/bin/bash
# Check every slice: codesign --display otherwise inspects only the host architecture.
set -euo pipefail
: "${TEAM:?Set the expected Apple Developer team ID}"
for binary in "$@"; do
  codesign --verify --strict "$binary"
  architectures=$(lipo -archs "$binary")
  read -r -a slices <<< "$architectures"
  for arch in "${slices[@]}"; do
    signature=$(codesign -dvv --arch "$arch" "$binary" 2>&1)
    if ! grep -Fxq "TeamIdentifier=$TEAM" <<< "$signature"; then
      echo "$binary ($arch): signature belongs to a different team or has no team." >&2
      exit 1
    fi
    if ! grep -Eq '^CodeDirectory .*flags=0x[[:xdigit:]]+\(([^)]*,)?runtime[,)]' <<< "$signature"; then
      echo "$binary ($arch): hardened runtime is missing." >&2
      exit 1
    fi
    if ! timestamp=$(grep -E '^Timestamp=.+$' <<< "$signature"); then
      echo "$binary ($arch): secure timestamp is missing." >&2
      exit 1
    fi
    entitlements=$(codesign -d --xml --entitlements - --arch "$arch" "$binary" 2>/dev/null)
    if [[ -n "$entitlements" ]]; then
      plist=$(plutil -p - <<< "$entitlements")
      if grep -Fq '"com.apple.security.get-task-allow"' <<< "$plist"; then
        echo "$binary ($arch): unexpected get-task-allow entitlement." >&2
        exit 1
      fi
      # Restricted entitlements need an embedded provisioning profile, which the package has none of.
      if grep -Fq '"com.apple.application-identifier"' <<< "$plist"; then
        echo "$binary ($arch): restricted application-identifier entitlement without a provisioning profile." >&2
        exit 1
      fi
    fi
    printf '%s (%s): %s\n' "$binary" "$arch" "$timestamp"
  done
done
