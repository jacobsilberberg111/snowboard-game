#!/bin/sh
# Gesture detector harness: compiles the pure-Swift Core + synthetic IMU tests.
# SWIFTC can point at any Swift 5.9+ compiler.
set -e
cd "$(dirname "$0")/../.."
SWIFTC=${SWIFTC:-swiftc}
"$SWIFTC" -swift-version 5 -O PhoneShred/Core/*.swift Tools/gesturetest/main.swift -o /tmp/phoneshred-gesturetest
/tmp/phoneshred-gesturetest
