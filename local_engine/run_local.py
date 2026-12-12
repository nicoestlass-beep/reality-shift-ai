"""Starts the free local engine on this PC and connects it to your private web page.

  1. engine  (server.py, SD-Turbo on the GPU)      127.0.0.1:8080
  2. gateway (gateway.py, token check)              127.0.0.1:8000
  3. Cloudflare quick tunnel (free, no account)     https://<random>.trycloudflare.com -> :8000
  4. announces wss://<random>.trycloudflare.com/ws to the page every 2 min (signed)

Config: a `.env` file next to this script with
  RSAI_SITE=https://reality-shift.onrender.com
  RSAI_GPU_SECRET=<same value as RSAI_GPU_SECRET on Render>
Stop with Ctrl+C (the page then shows the engine as offline within 10 min, at once on next connect).
"""
from __future__ import annotations

import hashlib
import hmac
import json
import os
import re
import shutil
import subprocess
import sys
import threading
import time
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent


def load_env() -> None:
    f = HERE / ".env"
    if f.exists():
        for line in f.read_text(encoding="utf-8").splitlines():
            if "=" in line and not line.strip().startswith("#"):
                k, v = line.split("=", 1)
                os.environ.setdefault(k.strip(), v.strip())


def register(site: str, secret: str, url: str) -> None:
    exp = int(time.time()) + 300
    sig = hmac.new(secret.encode(), f"rsai-register:{url}:{exp}".encode(), hashlib.sha256).hexdigest()
    req = urllib.request.Request(f"{site.rstrip('/')}/v1/gen/register", method="POST",
                                 data=json.dumps({"url": url, "exp": exp, "sig": sig}).encode(),
                                 headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=90) as r:   # Render free plan may need ~1 min to wake up
        r.read()


def main() -> None:
    load_env()
    site, secret = os.environ.get("RSAI_SITE"), os.environ.get("RSAI_GPU_SECRET")
    if not site or not secret:
        sys.exit("Créez le fichier .env (RSAI_SITE et RSAI_GPU_SECRET), voir l'en-tête de run_local.py")
    cloudflared = shutil.which("cloudflared") or str(HERE / "cloudflared.exe")
    gw_dir = HERE if (HERE / "gateway.py").exists() else HERE.parent / "gpu"
    py = sys.executable
    procs = [
        subprocess.Popen([py, str(HERE / "server.py"), "--port", "8080"], cwd=HERE),
        subprocess.Popen([py, "-m", "uvicorn", "gateway:app", "--host", "127.0.0.1", "--port", "8000"],
                         cwd=gw_dir, env={**os.environ, "JOYAI_UPSTREAM": "ws://127.0.0.1:8080/ws"}),
    ]
    tunnel = subprocess.Popen([cloudflared, "tunnel", "--no-autoupdate", "--url", "http://127.0.0.1:8000"],
                              stderr=subprocess.PIPE, text=True, encoding="utf-8", errors="replace")
    procs.append(tunnel)
    found: dict[str, str] = {}

    def read_tunnel() -> None:
        for line in tunnel.stderr:
            m = re.search(r"https://[a-z0-9-]+\.trycloudflare\.com", line)
            if m and "url" not in found:
                found["url"] = "wss://" + m.group(0)[len("https://"):] + "/ws"
    threading.Thread(target=read_tunnel, daemon=True).start()

    try:
        while "url" not in found:
            if tunnel.poll() is not None:
                sys.exit("cloudflared s'est arrêté")
            time.sleep(0.5)
        print("Tunnel :", found["url"], flush=True)
        while True:
            try:
                register(site, secret, found["url"])
                print(time.strftime("%H:%M:%S"), "moteur annoncé à la page", flush=True)
            except Exception as e:  # keep running; retry next round
                print("annonce impossible :", e, flush=True)
            for _ in range(120):
                if any(p.poll() is not None for p in procs):
                    sys.exit("un composant s'est arrêté, voir les messages ci-dessus")
                time.sleep(1)
    except KeyboardInterrupt:
        pass
    finally:
        for p in procs:
            p.terminate()


if __name__ == "__main__":
    main()
