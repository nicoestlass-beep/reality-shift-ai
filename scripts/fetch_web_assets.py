#!/usr/bin/env python3
"""Downloads the on-device vision runtime and models served by the private web page.

Self-hosted (not loaded from a CDN at runtime) so the page only talks to our own server, and the
npm tarball is pinned and checked against its published sha512 integrity. Stdlib only (used in the
Docker build). Usage: python3 scripts/fetch_web_assets.py [web_dir]
"""
import base64
import hashlib
import io
import sys
import tarfile
import urllib.request
from pathlib import Path

TASKS_VISION = "https://registry.npmjs.org/@mediapipe/tasks-vision/-/tasks-vision-1.4.0.tgz"
TASKS_VISION_SHA512 = "XWynWyK9Zv9b7EjFt9gIRLe9GYUubpi0r7y8Tsr/4uoharaPxG1SpntU8l0XT47QenylzuvXnjQBzgnuAamc/g=="
WANTED = {
    "package/vision_bundle.mjs": "vendor/mediapipe/vision_bundle.mjs",
    "package/wasm/vision_wasm_internal.js": "vendor/mediapipe/wasm/vision_wasm_internal.js",
    "package/wasm/vision_wasm_internal.wasm": "vendor/mediapipe/wasm/vision_wasm_internal.wasm",
    "package/LICENSE": "vendor/mediapipe/LICENSE",
}
MODELS = {
    "models/selfie_multiclass_256x256.tflite":
        "https://storage.googleapis.com/mediapipe-models/image_segmenter/selfie_multiclass_256x256/float32/latest/selfie_multiclass_256x256.tflite",
    "models/face_landmarker.task":
        "https://storage.googleapis.com/mediapipe-models/face_landmarker/face_landmarker/float16/1/face_landmarker.task",
}


def get(url: str) -> bytes:
    with urllib.request.urlopen(url, timeout=120) as r:
        return r.read()


def main() -> None:
    web = Path(sys.argv[1] if len(sys.argv) > 1 else Path(__file__).resolve().parent.parent / "web")
    tgz = get(TASKS_VISION)
    digest = base64.b64encode(hashlib.sha512(tgz).digest()).decode()
    if digest != TASKS_VISION_SHA512:
        sys.exit("tasks-vision tarball integrity mismatch")
    with tarfile.open(fileobj=io.BytesIO(tgz)) as tar:
        for src, dst in WANTED.items():
            out = web / dst
            out.parent.mkdir(parents=True, exist_ok=True)
            out.write_bytes(tar.extractfile(src).read())
    for dst, url in MODELS.items():
        out = web / dst
        out.parent.mkdir(parents=True, exist_ok=True)
        if not out.exists():
            out.write_bytes(get(url))
    print("web assets ready in", web)


if __name__ == "__main__":
    main()
