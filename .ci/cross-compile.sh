#!/bin/bash
# The library compiles for each Apple platform: one build per SDK and triple, every one tried and the failures said at the end.
# Run by swift-ci as the `cross-compile` command (nightly and on demand). The installed SwiftPM resolves the manifest,
# since Xcode embeds an older one.
set -uo pipefail

failed=()
build() { # name, sdk, triple
    echo "::group::Compatibility · $1"
    local sdk_path
    sdk_path="$(xcrun --sdk "$2" --show-sdk-path)"
    if ! swift build --sdk "$sdk_path" --triple "$3" --target AemiJSON; then failed+=("$1"); fi
    echo "::endgroup::"
}

build iOS iphoneos arm64-apple-ios18.0
build tvOS appletvos arm64-apple-tvos18.0
build "watchOS (arm64_32)" watchos arm64_32-apple-watchos11.0
build "watchOS (arm64)" watchos arm64-apple-watchos11.0
build visionOS xros arm64-apple-xros2.0

if [ "${#failed[@]}" -gt 0 ]; then
    echo "::error::AemiJSON does not compile for: ${failed[*]}"
    exit 1
fi
