#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export CLANG_MODULE_CACHE_PATH="$PWD/.build/clang-module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/swift-module-cache"
TEST_FRAMEWORKS="$(xcode-select -p)/Library/Developer/Frameworks"
TEST_FLAGS=()
if [ -d "$TEST_FRAMEWORKS/Testing.framework" ]; then
    TEST_FLAGS=(-Xswiftc -F -Xswiftc "$TEST_FRAMEWORKS" -Xlinker -F -Xlinker "$TEST_FRAMEWORKS" -Xlinker -rpath -Xlinker "$TEST_FRAMEWORKS" -Xlinker -rpath -Xlinker "$(xcode-select -p)/Library/Developer/usr/lib")
fi
swift test --disable-xctest --enable-swift-testing --disable-sandbox --cache-path .build/cache --config-path .build/config --security-path .build/security "${TEST_FLAGS[@]}"
if [ "${1:-}" != "--core-only" ]; then
    .build/debug/Foldr --smoke-test
fi
