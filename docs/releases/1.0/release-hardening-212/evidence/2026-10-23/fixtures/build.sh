#!/bin/bash
set -euo pipefail
repository_root='/Users/sangyoung/.codex/.chatgpt-projects/g-p-6a72d926fdc08191bf2f8c4848fade1f/c5-final-assets'
fixture_directory='/tmp/c5-release-20261023-fixtures'
core_sources=()
while IFS= read -r source_file; do
    core_sources+=("$repository_root/$source_file")
done < <(cd "$repository_root" && rg --files DescentAuthorized/Core -g '*.swift')
xcrun --sdk macosx swiftc -whole-module-optimization -swift-version 6 \
    -module-cache-path "$fixture_directory/module-cache" \
    "${core_sources[@]}" \
    "$repository_root/DescentAuthorized/Generated/RealityAssetIDs.swift" \
    "$repository_root/DescentAuthorized/Reality/RealitySceneDescriptor.swift" \
    "$fixture_directory/main.swift" \
    -o "$fixture_directory/make-fixtures"
"$fixture_directory/make-fixtures"
