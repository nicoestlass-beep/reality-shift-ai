"""Stand-in for JoyAI's streaming server (same WebSocket protocol, MJPEG mode) for end-to-end tests
of gateway + web client without a GPU. It does NOT generate anything: it inverts the frame and
writes the received instruction on it, so a test can prove frames and prompts went round-trip.

Run: uvicorn mock_engine:app --port 8080
"""
import io
import json

from fastapi import FastAPI, WebSocket, WebSocketDisconnect
from PIL import Image, ImageDraw, ImageOps

app = FastAPI()
STATS = {"starts": [], "frames": 0}


@app.get("/stats")
def stats():
    return STATS


@app.websocket("/ws")
async def ws(sock: WebSocket):
    await sock.accept()
    session, prompt, meta = None, "", None
    await sock.send_text(json.dumps({"type": "session_granted", "session_id": None}))
    try:
        while True:
            m = await sock.receive()
            if m.get("type") == "websocket.disconnect":
                return
            if m.get("text"):
                p = json.loads(m["text"])
                if p.get("type") == "start":
                    session, prompt = p["session_id"], p.get("prompt", "")
                    STATS["starts"].append({"prompt": prompt, "w": p.get("width"), "h": p.get("height"),
                                            "in": p.get("input_codec"), "out": p.get("output_codec")})
                elif p.get("session_id") != session:
                    continue
                elif p.get("type") == "frame_meta":
                    meta = p
                elif p.get("type") == "stop":
                    return
                continue
            if m.get("bytes") is not None and session and meta:
                img = ImageOps.invert(Image.open(io.BytesIO(m["bytes"])).convert("RGB"))
                ImageDraw.Draw(img).text((10, 10), prompt[:60], fill=(255, 255, 0))
                buf = io.BytesIO(); img.save(buf, "JPEG", quality=70)
                STATS["frames"] += 1
                await sock.send_text(json.dumps({"type": "output_frame", "session_id": session, "index": 0, "count": 1,
                                                 "source_seq": meta["seq"], "t_capture_ms": meta["t_capture_ms"]}))
                await sock.send_bytes(buf.getvalue())
                meta = None
    except WebSocketDisconnect:
        return
