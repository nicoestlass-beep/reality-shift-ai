"""JoyAI-Video-Edit + our token gateway on Modal (free Starter plan: $30 of credits per month).

One RTX PRO 6000 (96 GB, ~$3.39/h on Modal, i.e. ~8 h/month free). The container starts when the
iPhone connects and stops `scaledown_window` seconds after the last connection: you only spend
credits while using the camera (+ cold start, a few minutes). Set a $30 workspace budget in Modal
(Usage & Billing) so nothing can ever be charged: Modal stops workloads at the limit.

Setup (from any computer with Python, see docs/MOTEUR_GPU.md):
  pip install modal && modal setup                                   # sign in (browser)
  modal secret create rsai-gpu RSAI_GPU_SECRET=<long random phrase>  # same value on Render
  modal run gpu/modal_app.py::download                               # weights -> volume (CPU only)
  modal deploy gpu/modal_app.py                                      # prints the https URL
Then on Render: RSAI_GPU_URL = wss://<that-host>/ws and RSAI_GPU_SECRET = same phrase.
"""
from __future__ import annotations

import os
import subprocess
from pathlib import Path

import modal

JOY_COMMIT = "079ac87bd7532e1499ad668460e913c314f0e41d"   # pinned, reviewed 2026-12-12
GPU = "RTX-PRO-6000"                                       # tested by JoyAI: 480p@24 fps, 720p@16 fps
HERE = Path(__file__).resolve().parent

app = modal.App("reality-shift-gpu")
vol = modal.Volume.from_name("rsai-joyai", create_if_missing=True)   # weights + compile caches
CKPT = "/vol/checkpoints"

image = (
    modal.Image.from_registry("nvidia/cuda:12.8.1-devel-ubuntu22.04", add_python="3.10")
    .apt_install("git", "curl", "ffmpeg", "libgl1", "libglib2.0-0", "build-essential", "ninja-build")
    .run_commands(
        "git clone https://github.com/jd-opensource/JoyAI-Video-Edit.git /opt/joy",
        f"cd /opt/joy && git checkout {JOY_COMMIT}",
        "pip install --upgrade pip setuptools wheel",
        "pip install -r /opt/joy/deploy/requirements.txt",
        "pip install 'huggingface_hub[cli]' 'websockets>=12'",
    )
    # joyomni_ops (FP8 GEMM + fused kernels) built for Blackwell sm_120 (RTX PRO 6000). No GPU needed
    # at build time since the arch is given explicitly. SageAttention / FA4 are not used on this GPU.
    .run_commands(
        "git clone https://github.com/NVIDIA/cutlass.git /opt/joy/deploy/tmp/cutlass",
        "git -C /opt/joy/deploy/tmp/cutlass checkout dcf215af",
        "cd /opt/joy && JOYOMNI_OPS_CUDA_ARCHS=120a JOYOMNI_OPS_CUTLASS_DIR=/opt/joy/deploy/tmp/cutlass "
        "MAX_JOBS=8 pip install --no-build-isolation ./deploy/joyomni_ops",
    )
    .add_local_file(HERE / "gateway.py", "/opt/rsai/gateway.py")
)


@app.function(image=image, volumes={"/vol": vol}, timeout=3 * 3600, cpu=4)
def download() -> None:
    """One-off, CPU only (cheap): fetches the ~35 GB of weights into the persistent volume."""
    def run(cmd: str) -> None:
        print("+", cmd, flush=True)
        subprocess.run(cmd, shell=True, check=True)

    os.makedirs(CKPT, exist_ok=True)
    run(f"hf download jdopensource/JoyAI-Video-Edit --repo-type model --local-dir {CKPT}/JoyAI-Video-Edit "
        "--include 'dit/joyai_video_edit_dit_1101_face++.pth' 'vae/*'")
    run(f"hf download XiaomiMiMo/MiMo-VL-7B-RL-2508 --repo-type model --local-dir {CKPT}/MiMo-VL-7B-RL-2508")
    if not os.path.exists(f"{CKPT}/face_detection_yunet_2023mar.onnx"):
        run(f"curl -fsSL -o {CKPT}/face_detection_yunet_2023mar.onnx "
            "https://media.githubusercontent.com/media/opencv/opencv_zoo/main/models/face_detection_yunet/face_detection_yunet_2023mar.onnx")
    vol.commit()
    print("weights ready", flush=True)


@app.function(
    image=image,
    gpu=GPU,
    volumes={"/vol": vol},
    secrets=[modal.Secret.from_name("rsai-gpu")],
    timeout=3600,              # a single camera session can last up to 1 h
    scaledown_window=120,      # GPU released 2 min after the last connection
    max_containers=1,          # never more than one GPU billed
)
@modal.concurrent(max_inputs=4)
@modal.web_server(port=8000, startup_timeout=120)
def serve() -> None:
    env = {
        **os.environ,
        "JOYOMNI_HOST": "127.0.0.1", "JOYOMNI_PORT": "8080",          # engine never exposed directly
        "JOYOMNI_SAGE_ATTN": "0", "JOYOMNI_FA4_ATTN": "0",             # RTX PRO 6000 settings (DEPLOYMENT.md)
        "JOYOMNI_PE_BACKEND": "none",                                   # our backend writes the instruction
        "JOYOMNI_WIDTH": "840", "JOYOMNI_HEIGHT": "480", "JOYOMNI_FPS": "24",
        "JOYOMNI_CKPT_ROOT": CKPT,
        "JOYOMNI_PERSON_ONNX": "/nonexistent",                          # optional detector, disabled
        "JOYOMNI_CACHE_ROOT": "/vol/cache/rtxpro6000",                  # compile caches persist: faster next starts
        "JOYOMNI_RECORD_DIR": "/tmp/joy-rec",                           # nothing persisted
    }
    subprocess.Popen(["bash", "run_server.sh"], cwd="/opt/joy/deploy", env=env)
    # The gateway answers at once (Modal readiness); it waits for the engine while it warms up.
    subprocess.Popen(["uvicorn", "gateway:app", "--host", "0.0.0.0", "--port", "8000"], cwd="/opt/rsai", env=env)
