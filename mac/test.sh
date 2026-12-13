#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=$(mktemp -d /tmp/kinwall-mac-tests.XXXXXX)
trap 'rm -rf "$OUT"' EXIT
xcrun swiftc modules/kinwall-native/ios/RoutineSchedule.swift mac/Shared/Core.swift mac/Shared/Simulation.swift mac/Shared/AppCatalog.swift mac/Shared/ShieldEnforcement.swift mac/Tests/main.swift -o "$OUT/tests"
"$OUT/tests"
