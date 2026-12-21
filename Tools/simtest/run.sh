#!/bin/sh
# Type-checks the pure-Swift Core and runs the headless sim tests (Linux or macOS).
# SWIFTC can point at any Swift 5.9+ compiler.
set -e
cd "$(dirname "$0")/../.."
SWIFTC=${SWIFTC:-swiftc}
"$SWIFTC" -swift-version 5 -O PhoneShred/Core/*.swift Tools/simtest/main.swift -o /tmp/phoneshred-simtest
/tmp/phoneshred-simtest
