#!/usr/bin/env bash
# Starts JoyAI (private, 127.0.0.1:8080) and the gateway (public, :8000). Run after each pod start.
set -euo pipefail
: "${RSAI_GPU_SECRET:?Set RSAI_GPU_SECRET in the pod environment}"
W=/workspace
source $W/venv/bin/activate
cd $W/JoyAI-Video-Edit/deploy
export JOYOMNI_HOST=127.0.0.1 JOYOMNI_PORT=8080
export JOYOMNI_SAGE_ATTN=1 JOYOMNI_FA4_ATTN=0          # RTX 5090 settings from DEPLOYMENT.md
export JOYOMNI_PE_BACKEND=none
export JOYOMNI_WIDTH=${JOYOMNI_WIDTH:-840} JOYOMNI_HEIGHT=${JOYOMNI_HEIGHT:-480} JOYOMNI_FPS=${JOYOMNI_FPS:-24}
export JOYOMNI_RECORD_DIR=/tmp/joy-rec                  # not persisted; we never request recordings
nohup bash run_server.sh > $W/joyai.log 2>&1 &
echo "JoyAI starting (first start compiles kernels, can take several minutes): tail -f $W/joyai.log"
cd $W/rsai-gpu
exec uvicorn gateway:app --host 0.0.0.0 --port 8000
