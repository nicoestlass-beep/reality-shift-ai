"""Reality Shift - local generative engine for a 12 GB NVIDIA GPU (RTX 5070 laptop).

A real diffusion model (SD-Turbo, 1-step image-to-image + TAESD fast VAE) redraws each camera frame
from the instruction written by our backend. Much lighter than JoyAI-Video-Edit (16B, needs ~28 GB):
expect visible flicker / identity drift compared to a video model. Measured numbers only: run
`--bench` on this PC.

It speaks JoyAI's streaming WebSocket protocol (MJPEG mode), so the web page and gpu/gateway.py work
unchanged: session_granted -> start{prompt} -> (frame_meta + JPEG)* -> (output_frame + JPEG)*.

  python server.py                       # engine on 127.0.0.1:8080 (put gateway.py in front)
  python server.py --bench photo.png --prompt "man with blue hair" --out out.png
"""

# NB: no `from __future__ import annotations` here: FastAPI must see the real WebSocket type of the
# nested endpoint, otherwise it treats it as a query parameter and refuses connections (403).
import argparse
import asyncio
import io
import json
import os
import time

import torch
from PIL import Image

MODEL = os.environ.get("RSAI_LOCAL_MODEL", "stabilityai/sd-turbo")
TAESD = os.environ.get("RSAI_LOCAL_TAESD", "madebyollin/taesd")
W = int(os.environ.get("RSAI_LOCAL_W", "384"))
H = int(os.environ.get("RSAI_LOCAL_H", "640"))
STRENGTH = float(os.environ.get("RSAI_LOCAL_STRENGTH", "0.45"))   # how much is redrawn (0..1): lower = closer to the camera, less painterly
STEPS = int(os.environ.get("RSAI_LOCAL_STEPS", "3"))              # steps*strength >= 1 (1 UNet pass)
MAX_FPS = float(os.environ.get("RSAI_LOCAL_MAX_FPS", "20"))
# SD-Turbo drifts to an illustration look with instruction-style prompts: anchor it on a photo.
PROMPT_PREFIX = os.environ.get("RSAI_LOCAL_PREFIX", "RAW photo, realistic, natural skin texture, sharp focus, ")


class Engine:
    def __init__(self) -> None:
        from diffusers import AutoencoderTiny, AutoPipelineForImage2Image
        self.pipe = AutoPipelineForImage2Image.from_pretrained(MODEL, torch_dtype=torch.float16, variant="fp16")
        self.pipe.vae = AutoencoderTiny.from_pretrained(TAESD, torch_dtype=torch.float16)
        self.pipe.to("cuda")
        self.pipe.unet.to(memory_format=torch.channels_last)
        self.pipe.set_progress_bar_config(disable=True)
        self.prompt = None
        self.embeds = None
        self.seed = 1234

    def set_prompt(self, prompt: str) -> None:
        # Our backend writes long instructions; CLIP keeps 77 tokens. Encode once per instruction.
        if prompt == self.prompt:
            return
        self.prompt = prompt
        with torch.inference_mode():
            self.embeds, _ = self.pipe.encode_prompt(PROMPT_PREFIX + prompt, "cuda", 1, False)

    def edit(self, img: Image.Image) -> Image.Image:
        src = cover(img, W, H)
        # Same noise every frame (fixed seed): the main lever against frame-to-frame flicker here.
        g = torch.Generator("cuda").manual_seed(self.seed)
        with torch.inference_mode():
            out = self.pipe(prompt_embeds=self.embeds, image=src, num_inference_steps=STEPS,
                            strength=STRENGTH, guidance_scale=0.0, generator=g).images[0]
        return out


def cover(img: Image.Image, w: int, h: int) -> Image.Image:
    s = max(w / img.width, h / img.height)
    r = img.convert("RGB").resize((round(img.width * s), round(img.height * s)), Image.BILINEAR)
    left, top = (r.width - w) // 2, (r.height - h) // 2
    return r.crop((left, top, left + w, top + h))


def bench(path: str, prompt: str, out: str, n: int = 30) -> None:
    eng = Engine()
    eng.set_prompt(prompt)
    img = Image.open(path)
    for _ in range(3):
        eng.edit(img)          # warm-up (CUDA kernels, allocations)
    torch.cuda.synchronize()
    t = time.perf_counter()
    for _ in range(n):
        res = eng.edit(img)
    torch.cuda.synchronize()
    ms = (time.perf_counter() - t) * 1000 / n
    res.save(out)
    cover(img, W, H).save(out.replace(".png", "_input.png"))
    print(json.dumps({"gpu": torch.cuda.get_device_name(0), "ms_per_frame": round(ms, 1), "fps": round(1000 / ms, 1),
                      "size": f"{W}x{H}", "strength": STRENGTH, "steps": STEPS,
                      "vram_peak_gb": round(torch.cuda.max_memory_allocated() / 2**30, 2), "out": out}))


def serve(host: str, port: int) -> None:
    import uvicorn
    from fastapi import FastAPI, WebSocket, WebSocketDisconnect

    app = FastAPI()
    eng = Engine()
    lock = asyncio.Lock()      # one GPU: one stream at a time

    @app.get("/health")
    def health():
        return {"ok": True, "engine": "sd-turbo-local", "size": f"{W}x{H}"}

    @app.websocket("/ws")
    async def ws(sock: WebSocket):
        await sock.accept()
        if lock.locked():
            await sock.send_text(json.dumps({"type": "queue_position", "position": 1, "ahead": 1}))
        async with lock:
            # Tell the client our input size and that we drop frames ourselves (latest frame wins),
            # so it streams continuously instead of waiting for each result.
            await sock.send_text(json.dumps({"type": "engine_info", "width": W, "height": H,
                                             "max_fps": MAX_FPS, "latest_frame_wins": True}))
            await sock.send_text(json.dumps({"type": "session_granted", "session_id": None}))
            state = {"session": None, "meta": None, "latest": None}
            wake = asyncio.Event()

            async def worker() -> None:
                while True:
                    await wake.wait()
                    wake.clear()
                    item, state["latest"] = state["latest"], None
                    if item is None:
                        continue
                    jpeg, m, sid = item
                    try:
                        img = Image.open(io.BytesIO(jpeg))
                        res = await asyncio.to_thread(eng.edit, img)
                    except Exception as e:  # one bad frame must not stop the stream
                        print("frame ignorée:", e, flush=True)
                        continue
                    buf = io.BytesIO(); res.save(buf, "JPEG", quality=85)
                    if sid == state["session"]:
                        await sock.send_text(json.dumps({"type": "output_frame", "session_id": sid, "index": 0, "count": 1,
                                                         "source_seq": m.get("seq"), "t_capture_ms": m.get("t_capture_ms")}))
                        await sock.send_bytes(buf.getvalue())
                    if state["latest"] is not None:
                        wake.set()

            task = asyncio.create_task(worker())
            try:
                while True:
                    msg = await sock.receive()
                    if msg.get("type") == "websocket.disconnect":
                        return
                    if msg.get("text"):
                        p = json.loads(msg["text"])
                        if p.get("type") == "start":
                            state["session"] = p.get("session_id")
                            await asyncio.to_thread(eng.set_prompt, p.get("prompt") or "a photo of a person")
                        elif p.get("session_id") != state["session"]:
                            continue
                        elif p.get("type") == "frame_meta":
                            state["meta"] = p
                        elif p.get("type") == "stop":
                            return
                        continue
                    if msg.get("bytes") is not None and state["session"] and state["meta"]:
                        # Latest frame wins: an older unprocessed frame is replaced (no queue, no lag).
                        state["latest"] = (msg["bytes"], state["meta"], state["session"])
                        state["meta"] = None
                        wake.set()
            except WebSocketDisconnect:
                return
            finally:
                task.cancel()

    uvicorn.run(app, host=host, port=port, log_level="warning")


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--bench")
    ap.add_argument("--prompt", default="photo of a person with long curly hair wearing a white sweater, photorealistic")
    ap.add_argument("--out", default="bench_out.png")
    ap.add_argument("--host", default="127.0.0.1")
    ap.add_argument("--port", type=int, default=8080)
    a = ap.parse_args()
    if a.bench:
        bench(a.bench, a.prompt, a.out)
    else:
        serve(a.host, a.port)
