#!/usr/bin/env bash
# Copies the canonical shared files into the Swift package (SPM resources must live inside the package).
# Run after editing shared/lexicon.json or shared/fixtures/commands.json. CI fails if they diverge.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cp "$ROOT/shared/lexicon.json" "$ROOT/ios/Packages/RSCore/Sources/RSCore/Resources/lexicon.json"
cp "$ROOT/shared/fixtures/commands.json" "$ROOT/ios/Packages/RSCore/Tests/RSCoreTests/Resources/commands.json"
echo "shared files synced"
