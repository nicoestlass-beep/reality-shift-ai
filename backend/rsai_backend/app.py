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

import hashlib
import hmac
import mimetypes
import os
import time
import unicodedata
from collections import defaultdict, deque
from pathlib import Path
from typing import Any

import httpx
from fastapi import Cookie, Depends, FastAPI, Form, Header, HTTPException, Request
from fastapi.responses import FileResponse, HTMLResponse, RedirectResponse, Response
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel, Field

from .engine import (
    RuleBasedParser, TransformationSession, apply_command, compose_prompt, edit_regions, initial_state, local_render_plan,
    needs_generative,
)

DECART_TOKEN_URL = os.environ.get("DECART_BASE_URL", "https://api.decart.ai") + "/v1/client/tokens"
mimetypes.add_type("application/wasm", ".wasm")
WEB_DIR = Path(__file__).resolve().parent.parent.parent / "web"

app = FastAPI(title="Reality Shift AI backend", version="0.1.0")
_parser = RuleBasedParser()
_hits: dict[str, deque] = defaultdict(deque)


def _cfg(name: str, default: str | None = None) -> str | None:
    return os.environ.get(name, default)


SESSION_COOKIE = "rsai_session"
SESSION_DAYS = 30


def _session_sig(exp: int, code: str) -> str:
    return hmac.new(code.encode(), f"rsai-session:{exp}".encode(), hashlib.sha256).hexdigest()


def make_session_cookie(code: str, now: float | None = None) -> str:
    exp = int((time.time() if now is None else now) + SESSION_DAYS * 86400)
    return f"{exp}.{_session_sig(exp, code)}"


def session_valid(value: str | None) -> bool:
    """Signed with the access code: changing RSAI_ACCESS_CODE logs every device out."""
    code = _cfg("RSAI_ACCESS_CODE")
    if not code or not value or "." not in value:
        return False
    exp_s, sig = value.split(".", 1)
    if not exp_s.isdigit() or int(exp_s) < time.time():
        return False
    return hmac.compare_digest(sig, _session_sig(int(exp_s), code))


def require_access(x_rsai_access: str | None = Header(default=None),
                   rsai_session: str | None = Cookie(default=None)) -> None:
    """Accepts the access code header (iOS app) or the signed session cookie (web page)."""
    expected = _cfg("RSAI_ACCESS_CODE")
    if not expected:
        raise HTTPException(503, "Server not configured: set RSAI_ACCESS_CODE")
    if session_valid(rsai_session):
        return
    if not x_rsai_access or not hmac.compare_digest(x_rsai_access.encode(), expected.encode()):
        raise HTTPException(401, "Invalid access code")


def _too_many(key: str, limit: int) -> bool:
    now = time.monotonic()
    q = _hits[key]
    while q and now - q[0] > 60:
        q.popleft()
    if len(q) >= limit:
        return True
    q.append(now)
    return False


def rate_limit(request: Request) -> None:
    host = request.client.host if request.client else "unknown"
    if _too_many(f"token:{host}", int(_cfg("RSAI_RATE_PER_MIN", "6"))):
        raise HTTPException(429, "Too many token requests, retry in a minute")


@app.middleware("http")
async def private_site(request: Request, call_next):
    """The whole web client is private: without a valid session only the login page and /health
    are reachable. API routes do their own check (they also accept the iOS app header)."""
    path = request.url.path
    public = path in ("/login", "/health", "/static/styles.css") or path.startswith("/v1/")
    if not public and not session_valid(request.cookies.get(SESSION_COOKIE)):
        if request.method == "GET" and path == "/":
            return HTMLResponse(LOGIN_PAGE.format(error=""), headers=SECURITY_HEADERS)
        return Response(status_code=404)
    response = await call_next(request)
    for k, v in SECURITY_HEADERS.items():
        response.headers.setdefault(k, v)
    # Always revalidate the page and its scripts: Safari otherwise keeps an old version for hours.
    if path == "/" or path.endswith((".js", ".html", ".css")):
        response.headers["Cache-Control"] = "no-cache"
    return response


SECURITY_HEADERS = {
    "X-Content-Type-Options": "nosniff",
    "Referrer-Policy": "no-referrer",
    "X-Frame-Options": "DENY",
    "X-Robots-Tag": "noindex, nofollow",
    "Strict-Transport-Security": "max-age=31536000",
}

LOGIN_PAGE = """<!DOCTYPE html><html lang="fr"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1"><meta name="robots" content="noindex">
<title>Reality Shift</title><link rel="stylesheet" href="/static/styles.css"></head>
<body><main class="login"><h1>Reality Shift</h1><p>Accès privé.</p>
<form method="post" action="/login"><label>Code d'accès
<input name="code" type="password" autocomplete="current-password" autocapitalize="off" autocorrect="off" spellcheck="false" required autofocus></label>
<p class="err">{error}</p><button type="submit">Entrer</button></form></main></body></html>"""


@app.post("/login")
def login(request: Request, code: str = Form(...)) -> Response:
    host = request.client.host if request.client else "unknown"
    if _too_many(f"login:{host}", 5):
        return HTMLResponse(LOGIN_PAGE.format(error="Trop d'essais. Réessayez dans une minute."), status_code=429)
    expected = _cfg("RSAI_ACCESS_CODE")
    if not expected:
        return HTMLResponse(LOGIN_PAGE.format(
            error="Serveur non configuré : ajoutez la variable RSAI_ACCESS_CODE (exactement ce nom) sur Render."),
            status_code=503)
    if not hmac.compare_digest(_canon(code).encode(), _canon(expected).encode()):
        return HTMLResponse(LOGIN_PAGE.format(error="Code incorrect."), status_code=401)
    resp = RedirectResponse("/", status_code=303)
    resp.set_cookie(SESSION_COOKIE, make_session_cookie(expected), max_age=SESSION_DAYS * 86400,
                    httponly=True, secure=request.url.scheme == "https" or _cfg("RSAI_SECURE_COOKIE", "1") == "1",
                    samesite="strict")
    return resp


def _canon(code: str) -> str:
    """Tolerates what phone keyboards do to a typed code: Unicode form, smart quotes/dashes, edge spaces."""
    table = {"\u2019": "'", "\u2018": "'", "\u201c": '"', "\u201d": '"', "\u2013": "-", "\u2014": "--", "\u00a0": " "}
    return "".join(table.get(ch, ch) for ch in unicodedata.normalize("NFC", code)).strip()


@app.post("/logout")
def logout() -> Response:
    resp = RedirectResponse("/", status_code=303)
    resp.delete_cookie(SESSION_COOKIE)
    return resp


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
            "accessCodeConfigured": bool(_cfg("RSAI_ACCESS_CODE")),
            "generativeConfigured": bool(_gpu_url() and _gpu_secret())}


def _gpu_secret() -> str | None:
    """RSAI_GPU_SECRET, or derived from the access code so the owner's PC can pair without any
    extra Render setting (the PC asks for the access code once and keeps only this derived value)."""
    if _cfg("RSAI_GPU_SECRET"):
        return _cfg("RSAI_GPU_SECRET")
    code = _cfg("RSAI_ACCESS_CODE")
    if not code:
        return None
    return hmac.new(_canon(code).encode(), b"rsai-gpu-secret-v1", hashlib.sha256).hexdigest()


def make_gpu_token(secret: str, ttl_s: int = 60, now: float | None = None) -> tuple[str, int]:
    """Short-lived token checked by gpu/gateway.py (same HMAC scheme). Only needed to open the socket."""
    exp = int((time.time() if now is None else now) + ttl_s)
    sig = hmac.new(secret.encode(), f"rsai-gpu:{exp}".encode(), hashlib.sha256).hexdigest()
    return f"{exp}.{sig}", exp


_registered: dict[str, Any] = {"url": None, "at": 0.0}
REGISTER_FRESH_S = 600


class RegisterRequest(BaseModel):
    url: str = Field(max_length=300)
    exp: int
    sig: str = Field(max_length=128)


@app.post("/v1/gen/register")
def gen_register(body: RegisterRequest, request: Request) -> dict[str, Any]:
    """The owner's PC (local_engine/run_local.py) announces its current tunnel URL, signed with RSAI_GPU_SECRET.

    Quick tunnels get a new address at every start, so the PC re-registers every couple of minutes.
    """
    secret = _gpu_secret()
    host = request.client.host if request.client else "unknown"
    if _too_many(f"register:{host}", 10):
        raise HTTPException(429, "Too many requests")
    if not secret:
        raise HTTPException(503, "RSAI_GPU_SECRET not set")
    good = hmac.new(secret.encode(), f"rsai-register:{body.url}:{body.exp}".encode(), hashlib.sha256).hexdigest()
    if body.exp < time.time() or not hmac.compare_digest(body.sig, good):
        raise HTTPException(401, "bad signature")
    if not body.url.startswith("wss://"):
        raise HTTPException(400, "wss:// required")
    _registered.update(url=body.url, at=time.time())
    return {"ok": True}


_pairing: dict[str, Any] = {"code": None, "exp": 0.0}


@app.post("/v1/gen/pair-code", dependencies=[Depends(require_access)])
def gen_pair_code() -> dict[str, Any]:
    """Logged-in owner asks for a one-time code (10 min) to pair their PC engine, from the page."""
    import secrets as _secrets
    alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
    code = "".join(_secrets.choice(alphabet) for _ in range(8))
    _pairing.update(code=code, exp=time.time() + 600)
    return {"code": code, "expiresIn": 600}


class PairRequest(BaseModel):
    code: str = Field(max_length=16)


@app.post("/v1/gen/pair")
def gen_pair(body: PairRequest, request: Request) -> dict[str, Any]:
    """The PC trades the one-time code for the engine key (single use, HTTPS only in production)."""
    host = request.client.host if request.client else "unknown"
    if _too_many(f"pair:{host}", 5):
        raise HTTPException(429, "Too many requests")
    code = _pairing["code"]
    given = body.code.strip().upper().replace("-", "").replace(" ", "")
    if not code or time.time() > _pairing["exp"] or not hmac.compare_digest(given, code):
        raise HTTPException(401, "code invalide ou expiré")
    _pairing.update(code=None, exp=0.0)
    secret = _gpu_secret()
    if not secret:
        raise HTTPException(503, "serveur non configuré")
    return {"secret": secret}


def _gpu_url() -> str | None:
    if _cfg("RSAI_GPU_URL"):
        return _cfg("RSAI_GPU_URL")
    if _registered["url"] and time.time() - _registered["at"] < REGISTER_FRESH_S:
        return _registered["url"]
    return None


@app.post("/v1/gen/session", dependencies=[Depends(require_access), Depends(rate_limit)])
def gen_session() -> dict[str, Any]:
    """Where and how the camera connects to OUR generative engine (rented GPU or the owner's PC)."""
    url, secret = _gpu_url(), _gpu_secret()
    if not url or not secret:
        raise HTTPException(503, "Moteur IA hors ligne : allumez le moteur sur votre PC (ou configurez RSAI_GPU_URL).")
    if not url.startswith("wss://") and _cfg("RSAI_ALLOW_INSECURE_GPU") != "1":
        raise HTTPException(503, "RSAI_GPU_URL doit commencer par wss:// (flux chiffré).")
    token, exp = make_gpu_token(secret)
    return {"url": url, "token": token, "expiresAt": exp}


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
        "regions": edit_regions(state),
        "generativeEdits": needs_generative(state),
        "local": local_render_plan(state, _parser.lex),
    }


if WEB_DIR.exists():
    app.mount("/static", StaticFiles(directory=WEB_DIR), name="static")

    @app.get("/")
    def index() -> FileResponse:
        return FileResponse(WEB_DIR / "index.html")


__all__ = ["app", "TransformationSession"]
