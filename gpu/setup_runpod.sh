#!/usr/bin/env bash
# Installs JoyAI-Video-Edit + our secure gateway on a RunPod GPU pod (RTX 5090, 32 GB).
# Pod template: "RunPod PyTorch" with CUDA 12.8 (nvcc >= 12.8 is required for Blackwell sm_120).
# Expose HTTP port 8000 in the pod settings. Set the pod env var RSAI_GPU_SECRET (same value as on
# Render). Then, in the pod's web terminal:
#   paste the content of gpu/install_runpod.sh (self-contained, generated) into a file and run it. First run: ~30-60 min (CUDA builds + ~40 GB of
# weights). Everything goes to /workspace so a stopped pod keeps it; later starts use start.sh only.
set -euo pipefail

: "${RSAI_GPU_SECRET:?Set RSAI_GPU_SECRET in the pod environment first}"
W=/workspace
JOY=$W/JoyAI-Video-Edit
JOY_COMMIT=079ac87bd7532e1499ad668460e913c314f0e41d   # pinned, reviewed 2026-12-12

nvcc --version | grep -q "release 12\.[89]\|release 1[3-9]" || { echo "nvcc >= 12.8 required (pick a CUDA 12.8 template)"; exit 1; }
nvidia-smi --query-gpu=name,memory.total --format=csv

python3 -m venv $W/venv --system-site-packages 2>/dev/null || true
source $W/venv/bin/activate
python -m pip install -q --upgrade pip setuptools wheel "huggingface_hub[cli]"

if [ ! -d "$JOY/.git" ]; then git clone https://github.com/jd-opensource/JoyAI-Video-Edit.git "$JOY"; fi
git -C "$JOY" fetch -q origin && git -C "$JOY" checkout -q "$JOY_COMMIT"
cd "$JOY"
python -m pip install -r deploy/requirements.txt

export CUDA_HOME=${CUDA_HOME:-/usr/local/cuda}
# SageAttention (RTX 5090 path), with JoyAI's CUDA-graph stream patch.
if ! python -c "import sageattention" 2>/dev/null; then
  rm -rf deploy/tmp/SageAttention
  git clone -q https://github.com/thu-ml/SageAttention.git deploy/tmp/SageAttention
  (cd deploy/tmp/SageAttention && git checkout -q d1a57a546c3d395b1ffcbeecc66d81db76f3b4b5 \
    && git apply ../../sageattention-cudagraph-stream.patch \
    && TORCH_CUDA_ARCH_LIST=12.0 EXT_PARALLEL=4 NVCC_APPEND_FLAGS="--threads 8" MAX_JOBS=16 python setup.py install)
fi
# joyomni_ops (FP8 GEMM + fused kernels).
if ! python -c "import joyomni_ops" 2>/dev/null; then
  [ -d deploy/tmp/cutlass ] || git clone -q https://github.com/NVIDIA/cutlass.git deploy/tmp/cutlass
  git -C deploy/tmp/cutlass checkout -q dcf215af
  export JOYOMNI_OPS_CUDA_ARCHS=$(python -c "import torch; cc=torch.cuda.get_device_capability(0); print(f'{cc[0]}{cc[1]}a' if cc[0] >= 9 else f'{cc[0]}{cc[1]}')")
  JOYOMNI_OPS_CUTLASS_DIR=$(pwd)/deploy/tmp/cutlass python -m pip install --no-build-isolation ./deploy/joyomni_ops
fi

# Weights (no Qwen prompt enhancer: our backend already writes the English instruction).
mkdir -p deploy/deps/checkpoints
hf download jdopensource/JoyAI-Video-Edit --repo-type model \
  --local-dir deploy/deps/checkpoints/JoyAI-Video-Edit \
  --include "dit/joyai_video_edit_dit_1101_face++.pth" "vae/*"
hf download XiaomiMiMo/MiMo-VL-7B-RL-2508 --repo-type model \
  --local-dir deploy/deps/checkpoints/MiMo-VL-7B-RL-2508
[ -f deploy/deps/checkpoints/face_detection_yunet_2023mar.onnx ] || curl -fsSL -o deploy/deps/checkpoints/face_detection_yunet_2023mar.onnx \
  https://media.githubusercontent.com/media/opencv/opencv_zoo/main/models/face_detection_yunet/face_detection_yunet_2023mar.onnx

# Gateway (the only exposed port).
mkdir -p $W/rsai-gpu
# @@EMBED gateway.py@@
# @@EMBED start.sh@@
python -m pip install -q "websockets>=12" "fastapi>=0.110" "uvicorn[standard]>=0.29"
chmod +x $W/rsai-gpu/start.sh
echo "Install done. Starting..."
exec $W/rsai-gpu/start.sh
