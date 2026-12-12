"""Secure gateway in front of JoyAI-Video-Edit on the rented GPU.

JoyAI's own server (127.0.0.1:8080) has no authentication and serves a debug UI. This gateway is
the only port exposed: it accepts a WebSocket on /ws?t=<token> only with a short-lived token minted
by our backend (HMAC-SHA256 with RSAI_GPU_SECRET, shared by both), then relays frames both ways.
Nothing is stored: frames only pass through memory.

Run:  RSAI_GPU_SECRET=... uvicorn gateway:app --host 0.0.0.0 --port 8000
"""
from __future__ import annotations

import asyncio
import hashlib
import hmac
import os
import time

import websockets
from fastapi import FastAPI, WebSocket, WebSocketDisconnect
from fastapi.responses import JSONResponse

UPSTREAM = os.environ.get("JOYAI_UPSTREAM", "ws://127.0.0.1:8080/ws")
app = FastAPI(title="Reality Shift GPU gateway")


def token_valid(token: str | None, secret: str | None, now: float | None = None) -> bool:
    if not token or not secret or "." not in token:
        return False
    exp_s, sig = token.split(".", 1)
    try:
        exp = int(exp_s)
    except ValueError:
        return False
    if exp < (time.time() if now is None else now):
        return False
    good = hmac.new(secret.encode(), f"rsai-gpu:{exp}".encode(), hashlib.sha256).hexdigest()
    return hmac.compare_digest(sig, good)


@app.get("/health")
async def health() -> JSONResponse:
    try:
        async with websockets.connect(UPSTREAM, open_timeout=3):
            up = True
    except Exception:
        up = False
    return JSONResponse({"ok": True, "engine": up})


WARMUP_S = int(os.environ.get("RSAI_ENGINE_WARMUP_S", "900"))


async def _connect_engine(ws: WebSocket):
    """The engine needs minutes to load after a cold start: tell the phone, retry until ready."""
    deadline = time.monotonic() + WARMUP_S
    while True:
        try:
            return await websockets.connect(UPSTREAM, max_size=16 * 1024 * 1024, open_timeout=10)
        except OSError:
            if time.monotonic() > deadline:
                await ws.send_text('{"type": "engine_error", "message": "engine did not start"}')
                return None
            await ws.send_text('{"type": "engine_warming"}')
            await asyncio.sleep(3)


@app.websocket("/ws")
async def relay(ws: WebSocket) -> None:
    if not token_valid(ws.query_params.get("t"), os.environ.get("RSAI_GPU_SECRET")):
        await ws.close(code=4401)
        return
    await ws.accept()
    try:
        up = await _connect_engine(ws)
        if up is None:
            return
        async with up:
            async def client_to_engine() -> None:
                while True:
                    msg = await ws.receive()
                    if msg.get("type") == "websocket.disconnect":
                        return
                    if msg.get("bytes") is not None:
                        await up.send(msg["bytes"])
                    elif msg.get("text") is not None:
                        await up.send(msg["text"])

            async def engine_to_client() -> None:
                async for data in up:
                    if isinstance(data, bytes):
                        await ws.send_bytes(data)
                    else:
                        await ws.send_text(data)

            tasks = [asyncio.create_task(client_to_engine()), asyncio.create_task(engine_to_client())]
            _, pending = await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
            for t in pending:
                t.cancel()
    except (WebSocketDisconnect, websockets.ConnectionClosed, OSError):
        pass
    finally:
        try:
            await ws.close()
        except Exception:
            pass
