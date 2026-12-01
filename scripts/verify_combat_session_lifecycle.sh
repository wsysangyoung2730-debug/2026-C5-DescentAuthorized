#!/bin/bash
set -euo pipefail

# Runs the app's actual session store on macOS, without launching or controlling UI.
# Example: DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer bash scripts/verify_combat_session_lifecycle.sh
repository_root="$(cd "$(dirname "$0")/.." && pwd)"
if [[ -n "${C5_LIFECYCLE_BUILD_DIR:-}" ]]; then
    test_directory="$C5_LIFECYCLE_BUILD_DIR"
    mkdir -p "$test_directory"
else
    test_directory="$(mktemp -d "${TMPDIR:-/tmp}/c5-combat-session.XXXXXX")"
    trap 'rm -rf "$test_directory"' EXIT
fi

core_sources=()
while IFS= read -r -d '' source_file; do
    core_sources+=("$source_file")
done < <(find "$repository_root/DescentAuthorized/Core" -name '*.swift' -print0)

xcodebuild -version
xcrun --sdk macosx swiftc -parse-as-library -whole-module-optimization -swift-version 6 \
    -module-cache-path "$test_directory/module-cache" \
    "${core_sources[@]}" \
    "$repository_root/DescentAuthorized/Generated/RealityAssetIDs.swift" \
    "$repository_root/DescentAuthorized/Reality/RealitySceneDescriptor.swift" \
    "$repository_root/DescentAuthorized/App/GameSessionStore.swift" \
    "$repository_root/scripts/verify_combat_session_lifecycle.swift" \
    -o "$test_directory/verify-combat-session"

"$test_directory/verify-combat-session"
