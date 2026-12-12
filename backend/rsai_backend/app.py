"""Reality Shift AI backend.

Responsibilities (deliberately small):
  * Mint SHORT-LIVED Decart client tokens so that the permanent DECART_API_KEY never ships in the
    iOS app or the web page.
  * Parse chat commands for the web client (same engine + lexicon as the iOS app).
  * Serve the mobile web client (Safari) from /.

The backend never receives camera frames: in generative mode the device streams directly to the
provider over WebRTC with the ephemeral token.

Environment variables:
  DECART_API_KEY       permanent key (server side only). Required for /v1/realtime/token.
  RSAI_ACCESS_CODE     passcode the app/web page must send (header X-RSAI-Access). Required.
  RSAI_TOKEN_TTL       token lifetime in seconds (default 120).
  RSAI_MAX_SESSION_S   max realtime session length in seconds (default 600).
  RSAI_MODELS          comma separated allow-list (default "lucy-2.5,lucy-2.6,lucy-latest,lucy-restyle-2").
  RSAI_RATE_PER_MIN    token requests allowed per client IP per minute (default 6).
"""
from __future__ import annotations

import hmac
import os
import time
from collections import defaultdict, deque
from pathlib import Path
from typing import Any

import httpx
from fastapi import Depends, FastAPI, Header, HTTPException, Request
from fastapi.responses import FileResponse
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel, Field

from .engine import (
    RuleBasedParser, TransformationSession, apply_command, compose_prompt, initial_state, needs_generative,
)

DECART_TOKEN_URL = os.environ.get("DECART_BASE_URL", "https://api.decart.ai") + "/v1/client/tokens"
WEB_DIR = Path(__file__).resolve().parent.parent.parent / "web"

app = FastAPI(title="Reality Shift AI backend", version="0.1.0")
_parser = RuleBasedParser()
_hits: dict[str, deque] = defaultdict(deque)


def _cfg(name: str, default: str | None = None) -> str | None:
    return os.environ.get(name, default)


def require_access(x_rsai_access: str | None = Header(default=None)) -> None:
    expected = _cfg("RSAI_ACCESS_CODE")
    if not expected:
        raise HTTPException(503, "Server not configured: set RSAI_ACCESS_CODE")
    if not x_rsai_access or not hmac.compare_digest(x_rsai_access.encode(), expected.encode()):
        raise HTTPException(401, "Invalid access code")


def rate_limit(request: Request) -> None:
    limit = int(_cfg("RSAI_RATE_PER_MIN", "6"))
    key = request.client.host if request.client else "unknown"
    now = time.monotonic()
    q = _hits[key]
    while q and now - q[0] > 60:
        q.popleft()
    if len(q) >= limit:
        raise HTTPException(429, "Too many token requests, retry in a minute")
    q.append(now)


class TokenRequest(BaseModel):
    model: str = "lucy-2.5"


class TokenResponse(BaseModel):
    apiKey: str
    token: str
    expiresAt: str
    model: str


@app.get("/health")
def health() -> dict[str, Any]:
    return {"ok": True, "decartConfigured": bool(_cfg("DECART_API_KEY")),
            "accessCodeConfigured": bool(_cfg("RSAI_ACCESS_CODE"))}


@app.post("/v1/realtime/token", response_model=TokenResponse,
          dependencies=[Depends(require_access), Depends(rate_limit)])
async def realtime_token(body: TokenRequest) -> TokenResponse:
    api_key = _cfg("DECART_API_KEY")
    if not api_key:
        raise HTTPException(503, "Server not configured: set DECART_API_KEY")
    allowed = [m.strip() for m in _cfg("RSAI_MODELS", "lucy-2.5,lucy-2.6,lucy-latest,lucy-restyle-2").split(",") if m.strip()]
    if body.model not in allowed:
        raise HTTPException(400, f"Model not allowed. Allowed: {allowed}")
    payload = {
        "expiresIn": int(_cfg("RSAI_TOKEN_TTL", "120")),
        "allowedModels": [body.model],
        "constraints": {"realtime": {"maxSessionDuration": int(_cfg("RSAI_MAX_SESSION_S", "600"))}},
        "metadata": {"app": "reality-shift-ai"},
    }
    async with httpx.AsyncClient(timeout=15) as client:
        resp = await client.post(DECART_TOKEN_URL, json=payload,
                                 headers={"X-API-KEY": api_key, "User-Agent": "reality-shift-ai-backend/0.1"})
    if resp.status_code >= 400:
        # Never echo upstream bodies verbatim to clients: they could contain account details.
        raise HTTPException(502, f"Token provider error ({resp.status_code})")
    data = resp.json()
    return TokenResponse(apiKey=data["apiKey"], token=data["token"], expiresAt=data["expiresAt"], model=body.model)


class PlanRequest(BaseModel):
    text: str = Field(max_length=1000)
    state: dict | None = None


@app.post("/v1/plan", dependencies=[Depends(require_access)])
def plan(body: PlanRequest) -> dict[str, Any]:
    """Stateless: the client keeps its own session state and history and sends the current state."""
    parsed = _parser.parse(body.text)
    state = body.state or initial_state()
    control = None
    for cmd in parsed.commands:
        if cmd["op"] in ("undo", "reset"):
            control = cmd["op"]
            if cmd["op"] == "reset":
                state = initial_state()
            continue
        state = apply_command(state, cmd)
    return {
        "commands": parsed.commands,
        "unparsed": parsed.unparsed,
        "control": control,
        "state": state,
        "prompt": compose_prompt(state),
        "generativeEdits": needs_generative(state),
    }


if WEB_DIR.exists():
    app.mount("/static", StaticFiles(directory=WEB_DIR), name="static")

    @app.get("/")
    def index() -> FileResponse:
        return FileResponse(WEB_DIR / "index.html")


__all__ = ["app", "TransformationSession"]
