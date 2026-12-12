import httpx
import pytest
from fastapi.testclient import TestClient

from rsai_backend import app as app_module

client = TestClient(app_module.app)
H = {"X-RSAI-Access": "secret-code"}


@pytest.fixture(autouse=True)
def env(monkeypatch):
    monkeypatch.setenv("RSAI_ACCESS_CODE", "secret-code")
    monkeypatch.setenv("DECART_API_KEY", "dct_test")
    monkeypatch.setenv("RSAI_RATE_PER_MIN", "3")
    app_module._hits.clear()


def test_health():
    assert client.get("/health").json()["ok"] is True


def test_access_code_required():
    assert client.post("/v1/plan", json={"text": "annule"}).status_code == 401
    assert client.post("/v1/plan", json={"text": "annule"}, headers={"X-RSAI-Access": "bad"}).status_code == 401


def test_plan_stateless():
    r = client.post("/v1/plan", json={"text": "Fais-moi une apparence féminine"}, headers=H).json()
    assert r["state"]["gender"] == "feminine"
    r2 = client.post("/v1/plan", json={"text": "Rends ma peau plus foncée", "state": r["state"]}, headers=H).json()
    assert r2["state"]["gender"] == "feminine" and r2["state"]["skin"]["shift"] == 2
    assert "darker skin" in r2["prompt"]


def test_token_minting(monkeypatch):
    captured = {}

    class FakeClient:
        def __init__(self, *a, **k): ...
        async def __aenter__(self): return self
        async def __aexit__(self, *a): ...
        async def post(self, url, json, headers):
            captured.update(url=url, json=json, headers=headers)
            return httpx.Response(200, json={"apiKey": "ek_1", "token": "jwt", "expiresAt": "2026-12-12T13:00:00Z"})

    monkeypatch.setattr(app_module.httpx, "AsyncClient", FakeClient)
    r = client.post("/v1/realtime/token", json={"model": "lucy-latest"}, headers=H)
    assert r.status_code == 200
    assert r.json()["token"] == "jwt"
    assert captured["headers"]["X-API-KEY"] == "dct_test"
    assert captured["json"]["allowedModels"] == ["lucy-latest"]
    assert captured["json"]["expiresIn"] == 120
    assert "dct_test" not in r.text            # permanent key never leaks to the client


def test_token_model_allow_list():
    assert client.post("/v1/realtime/token", json={"model": "evil"}, headers=H).status_code == 400


def test_rate_limit(monkeypatch):
    codes = [client.post("/v1/realtime/token", json={"model": "nope"}, headers=H).status_code for _ in range(4)]
    assert codes[-1] == 429


def test_upstream_error_not_echoed(monkeypatch):
    class FakeClient:
        def __init__(self, *a, **k): ...
        async def __aenter__(self): return self
        async def __aexit__(self, *a): ...
        async def post(self, *a, **k):
            return httpx.Response(401, text="account foo@bar invalid key dct_test")

    monkeypatch.setattr(app_module.httpx, "AsyncClient", FakeClient)
    r = client.post("/v1/realtime/token", json={"model": "lucy-latest"}, headers=H)
    assert r.status_code == 502 and "foo@bar" not in r.text


def test_web_is_private(monkeypatch):
    monkeypatch.setenv("RSAI_SECURE_COOKIE", "0")
    c = TestClient(app_module.app)
    r = c.get("/")
    assert r.status_code == 200 and "Accès privé" in r.text and "app.js" not in r.text
    assert c.get("/static/app.js").status_code == 404
    assert c.post("/v1/plan", json={"text": "annule"}).status_code == 401
    assert c.post("/login", data={"code": "wrong"}).status_code == 401
    r = c.post("/login", data={"code": "secret-code"}, follow_redirects=False)
    assert r.status_code == 303 and "rsai_session" in r.headers["set-cookie"]
    assert "HttpOnly" in r.headers["set-cookie"] and "samesite=strict" in r.headers["set-cookie"].lower()
    assert "app.js" in c.get("/").text
    assert c.get("/static/app.js").status_code == 200
    assert c.post("/v1/plan", json={"text": "cheveux roux"}).json()["state"]["hair"]["color"] == "auburn red"


def test_session_cookie_signed_and_expiring(monkeypatch):
    good = app_module.make_session_cookie("secret-code")
    assert app_module.session_valid(good)
    exp, sig = good.split(".")
    assert not app_module.session_valid(f"{exp}.{'0' * len(sig)}")
    assert not app_module.session_valid(app_module.make_session_cookie("secret-code", now=0))
    monkeypatch.setenv("RSAI_ACCESS_CODE", "rotated")
    assert not app_module.session_valid(good)


def test_login_brute_force_limited(monkeypatch):
    c = TestClient(app_module.app)
    codes = [c.post("/login", data={"code": f"x{i}"}).status_code for i in range(6)]
    assert codes[-1] == 429


def test_login_tolerates_phone_keyboard(monkeypatch):
    from fastapi.testclient import TestClient
    from rsai_backend import app as appmod
    monkeypatch.setenv("RSAI_ACCESS_CODE", "l'été--42")
    monkeypatch.setenv("RSAI_SECURE_COOKIE", "0")
    appmod._hits.clear() if hasattr(appmod, "_hits") else None
    c = TestClient(appmod.app)
    r = c.post("/login", data={"code": " l\u2019e\u0301te\u0301\u2014" "42 "}, follow_redirects=False)
    assert r.status_code == 303


def test_login_explains_missing_code(monkeypatch):
    from fastapi.testclient import TestClient
    from rsai_backend import app as appmod
    monkeypatch.delenv("RSAI_ACCESS_CODE", raising=False)
    c = TestClient(appmod.app)
    r = c.post("/login", data={"code": "x"}, follow_redirects=False)
    assert r.status_code == 503 and "RSAI_ACCESS_CODE" in r.text


def test_gen_session_token_matches_gateway(monkeypatch):
    import importlib.util, sys
    from pathlib import Path
    from fastapi.testclient import TestClient
    from rsai_backend import app as appmod
    gw_path = Path(__file__).resolve().parents[2] / "gpu" / "gateway.py"
    spec = importlib.util.spec_from_file_location("rsai_gateway", gw_path)
    gw = importlib.util.module_from_spec(spec); spec.loader.exec_module(gw)
    monkeypatch.setenv("RSAI_ACCESS_CODE", "c0de")
    c = TestClient(appmod.app)
    monkeypatch.delenv("RSAI_GPU_URL", raising=False)
    assert c.post("/v1/gen/session", headers={"X-RSAI-Access": "c0de"}).status_code == 503
    monkeypatch.setenv("RSAI_GPU_URL", "ws://insecure/ws")
    monkeypatch.setenv("RSAI_GPU_SECRET", "s3cret")
    assert c.post("/v1/gen/session", headers={"X-RSAI-Access": "c0de"}).status_code == 503
    monkeypatch.setenv("RSAI_GPU_URL", "wss://pod-8000.proxy.runpod.net/ws")
    r = c.post("/v1/gen/session", headers={"X-RSAI-Access": "c0de"})
    assert r.status_code == 200
    tok = r.json()["token"]
    assert gw.token_valid(tok, "s3cret")
    assert not gw.token_valid(tok, "other")
    assert not gw.token_valid(tok, "s3cret", now=r.json()["expiresAt"] + 1)
    assert not gw.token_valid("garbage", "s3cret")
    assert c.post("/v1/gen/session").status_code == 401


def test_gpu_installer_up_to_date():
    import importlib.util
    from pathlib import Path
    root = Path(__file__).resolve().parents[2]
    spec = importlib.util.spec_from_file_location("bgi", root / "scripts" / "build_gpu_installer.py")
    m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
    assert (root / "gpu" / "install_runpod.sh").read_text() == m.build(), "run scripts/build_gpu_installer.py"


def test_pc_registration(monkeypatch):
    import hashlib, hmac, time
    from fastapi.testclient import TestClient
    from rsai_backend import app as appmod
    monkeypatch.setenv("RSAI_ACCESS_CODE", "c0de")
    monkeypatch.setenv("RSAI_GPU_SECRET", "s3cret")
    monkeypatch.delenv("RSAI_GPU_URL", raising=False)
    appmod._registered.update(url=None, at=0.0)
    c = TestClient(appmod.app)
    assert c.get("/health").json()["generativeConfigured"] is False
    url, exp = "wss://abc.trycloudflare.com/ws", int(time.time()) + 60
    sig = hmac.new(b"s3cret", f"rsai-register:{url}:{exp}".encode(), hashlib.sha256).hexdigest()
    assert c.post("/v1/gen/register", json={"url": url, "exp": exp, "sig": "0" * 64}).status_code == 401
    assert c.post("/v1/gen/register", json={"url": url, "exp": exp, "sig": sig}).status_code == 200
    assert c.get("/health").json()["generativeConfigured"] is True
    assert c.post("/v1/gen/session", headers={"X-RSAI-Access": "c0de"}).json()["url"] == url
    appmod._registered["at"] = time.time() - 3600   # stale -> offline
    assert c.post("/v1/gen/session", headers={"X-RSAI-Access": "c0de"}).status_code == 503


def test_pc_pairs_with_access_code(monkeypatch):
    import hashlib, hmac, importlib.util, time
    from pathlib import Path
    from fastapi.testclient import TestClient
    from rsai_backend import app as appmod
    root = Path(__file__).resolve().parents[2]
    spec = importlib.util.spec_from_file_location("run_local", root / "local_engine" / "run_local.py")
    rl = importlib.util.module_from_spec(spec); spec.loader.exec_module(rl)
    monkeypatch.setenv("RSAI_ACCESS_CODE", "Mon code d'été")
    monkeypatch.delenv("RSAI_GPU_SECRET", raising=False)
    monkeypatch.delenv("RSAI_GPU_URL", raising=False)
    appmod._registered.update(url=None, at=0.0)
    secret = rl.derive_secret(" Mon code d’été ")   # typed on the PC keyboard
    assert secret == appmod._gpu_secret()
    url, exp = "wss://x.trycloudflare.com/ws", int(time.time()) + 60
    sig = hmac.new(secret.encode(), f"rsai-register:{url}:{exp}".encode(), hashlib.sha256).hexdigest()
    c = TestClient(appmod.app)
    assert c.post("/v1/gen/register", json={"url": url, "exp": exp, "sig": sig}).status_code == 200


def test_pairing_code_flow(monkeypatch):
    from fastapi.testclient import TestClient
    from rsai_backend import app as appmod
    monkeypatch.setenv("RSAI_ACCESS_CODE", "c0de")
    monkeypatch.delenv("RSAI_GPU_SECRET", raising=False)
    appmod._hits.clear()
    c = TestClient(appmod.app)
    assert c.post("/v1/gen/pair-code").status_code == 401
    code = c.post("/v1/gen/pair-code", headers={"X-RSAI-Access": "c0de"}).json()["code"]
    assert c.post("/v1/gen/pair", json={"code": "WRONG123"}).status_code == 401
    r = c.post("/v1/gen/pair", json={"code": code.lower()[:4] + "-" + code.lower()[4:]})
    assert r.status_code == 200 and r.json()["secret"] == appmod._gpu_secret()
    assert c.post("/v1/gen/pair", json={"code": code}).status_code == 401   # single use
