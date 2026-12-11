#!/bin/sh
# Regenerate the README screenshots in assets/ (macOS only). Uses a made-up desktop, not your screen.
set -e
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
clang -fobjc-arc -w -framework Cocoa -framework ScreenCaptureKit -framework QuartzCore -framework Carbon \
  -framework ServiceManagement -framework UniformTypeIdentifiers scripts/screenshots.m -o "$tmp/screenshots"
"$tmp/screenshots"
