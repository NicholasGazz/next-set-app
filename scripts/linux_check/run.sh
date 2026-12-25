#!/bin/bash
# Type-checks the app on Linux against stand-ins for Apple's frameworks, then runs the logic tests.
# It can't check layout, the real database, Health, encryption or anything else that needs an iPhone,
# and it lists the tests it leaves out. Passing here is not a passing build: that needs Xcode.
# Needs Swift 6.0 for Linux. SWIFT is the folder with swiftc in it.
#   scripts/linux_check/run.sh          type-check only, about 10 seconds
#   scripts/linux_check/run.sh test     also run the logic tests, about 30 seconds
set -euo pipefail
cd "$(dirname "$0")/../.."
swift=${SWIFT:-/opt/swiftroot/usr/bin}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/check" "$work/test"

typecheck() {
    python3 scripts/linux_check/prepare.py "$work/check"
    if ! "$swift/swiftc" -swift-version 5 -typecheck -parse-as-library -D DEBUG -module-name TrainingLog \
            "$work"/check/app/*.swift > "$work/check/log" 2>&1; then
        grep "error:" "$work/check/log" | sed "s#$work/check/app/##" | sort -u
        echo "TYPE CHECK FAILED"
        return 1
    fi
    echo "TYPE CHECK PASSED"
}

tests() {
    python3 scripts/linux_check/prepare.py "$work/test" test
    if ! "$swift/swiftc" -swift-version 5 -Onone -parse-as-library -D DEBUG -module-name TrainingLog -j4 \
            "$work"/test/app/*.swift -o "$work/test/run" > "$work/test/build" 2>&1; then
        grep "error:" "$work/test/build" | sed "s#$work/test/app/##" | sort -u
        echo "TESTS DID NOT BUILD"
        return 1
    fi
    local result=0
    "$work/test/run" > "$work/test/log" 2>&1 || result=1
    grep -E "error:|atal error|crashed:|Executed" "$work/test/log" | grep -v "^.*started at" | sed "s#$work/test/app/##" | uniq | tail -40
    [ $result = 0 ] && echo "LOGIC TESTS PASSED" || echo "LOGIC TESTS FAILED"
    return $result
}

if [ "${1:-}" = test ]; then
    typecheck > "$work/typecheck" & first=$!
    second=0
    tests || second=1
    wait $first || second=1
    cat "$work/typecheck"
    exit $second
fi
typecheck
