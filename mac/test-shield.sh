#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=$(mktemp -d /tmp/kinwall-shield-tests.XXXXXX)
trap 'rm -rf "$OUT"' EXIT
xcrun swiftc modules/kinwall-native/ios/RoutineSchedule.swift mac/Shared/Core.swift \
  mac/Agent/Shield.swift mac/Tests/ShieldPresentation.swift -o "$OUT/checks"
"$OUT/checks"
