#!/usr/bin/env bash
# Downloads on-device models into ios/RealityShift/Resources/Models (not committed: see .gitignore).
# Run on your Mac before building:  ./scripts/download_models.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST="$ROOT/ios/RealityShift/Resources/Models"
mkdir -p "$DEST"
# MediaPipe selfie multiclass segmenter (Apache-2.0): background, hair, body skin, face skin, clothes, others.
URL="https://storage.googleapis.com/mediapipe-models/image_segmenter/selfie_multiclass_256x256/float32/latest/selfie_multiclass_256x256.tflite"
echo "Downloading selfie_multiclass_256x256.tflite ..."
curl -fL --retry 3 -o "$DEST/selfie_multiclass_256x256.tflite" "$URL"
ls -lh "$DEST"
echo "OK. Re-run 'xcodegen generate' if the project was generated before the file existed."
