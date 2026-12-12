// Reality Shift - generative camera: the camera feed is redrawn by a real-time video diffusion model
// (JoyAI-Video-Edit, 16B, on OUR rented GPU) and the result replaces the camera preview directly.
//
// Wire protocol = JoyAI's own streaming server (deploy/static/index.html in its repo), MJPEG mode:
//   client -> {type:"start", session_id, prompt, width, height, fps, input_codec:"mjpeg", output_codec:"mjpeg"}
//   client -> {type:"frame_meta", session_id, seq, t_capture_ms} then the JPEG bytes, per frame
//   server -> {type:"output_frame", source_seq, t_capture_ms, ...} then the edited JPEG bytes
//   client -> {type:"ack", session_id, recv} (flow control), {type:"ping", ...} every second
// A new "start" on the same socket restarts the stream with a new instruction (no reconnection).
// The socket goes through gpu/gateway.py, opened with a 60 s token minted by our backend.

let SEND_W = 480, SEND_H = 848;              // portrait; JoyAI snaps to its 840x480 grid (engine_info may override)
let FPS = 24;
const MAX_IN_FLIGHT = 12;                     // frames sent but not yet returned: beyond, skip (no lag build-up)
// With a latest-frame engine, more than 2 frames in flight only piles up in the 5G/tunnel buffers and
// turns into seconds of delay (measured on iPhone: 2-6 s); too few caps the rate at window/RTT (2 frames
// at 450 ms = 4 i/s). So the window adapts: grows while the delay stays low, shrinks as soon as it climbs.
const WINDOW_MIN = 2, WINDOW_MAX = 5, DELAY_LOW_MS = 450, DELAY_HIGH_MS = 750;

export class GenerativeCamera {
  constructor(video, out, api) {
    this.video = video;
    this.out = out;                            // <canvas> shown in place of the camera preview
    this.api = api;
    this.ws = null;
    this.sessionId = null;
    this.prompt = "";
    this.regions = ["all"];
    this.lastSrc = 0;                          // seq of the newest frame the engine sent back
    this.window = 3;                           // frames allowed in flight (adaptive)
    this.granted = false;
    this.seq = 0;
    this.recv = 0;
    this.pendingMeta = null;
    this.latencyMs = null;                     // capture -> edited frame displayed, measured end to end
    this.outFps = 0;
    this.status = "off";                       // off | connecting | queued | live | error
    this.onStatus = () => {};
    this.onFrame = () => {};
    this.grab = Object.assign(document.createElement("canvas"), { width: SEND_W, height: SEND_H });
    this.grabCtx = this.grab.getContext("2d");
    this.outCtx = out.getContext("2d");
    this.timer = null;
    this.pinger = null;
    this.encoding = false;
    this.lastOut = 0;
    this.latestWins = false;
    this.stage = null;                          // "preview" while the HD portrait renders, then "avatar"
    this.stageEta = null; this.stageSince = 0;                    // engine drops stale frames itself: stream freely
  }

  get active() { return this.status === "live"; }

  setStatus(s, detail = "") { this.status = s; this.onStatus(s, detail); }

  async connect(prompt, regions = ["all"]) {
    this.prompt = prompt; this.regions = regions;
    if (this.ws) return this.restart(prompt, regions);
    this.setStatus("connecting");
    const { url, token } = await this.api("/v1/gen/session", {});
    const ws = new WebSocket(`${url}?t=${encodeURIComponent(token)}`);
    ws.binaryType = "arraybuffer";
    this.ws = ws;
    ws.onmessage = (ev) => this.onMessage(ev);
    ws.onclose = (ev) => {
      if (this.ws !== ws) return;
      this.cleanup();
      this.setStatus(ev.code === 4401 ? "error" : "off", ev.code === 4401 ? "Accès refusé par le serveur GPU." : "Connexion au moteur fermée.");
    };
    ws.onerror = () => this.setStatus("error", "Serveur GPU injoignable (est-il allumé ?).");
    this.pinger = setInterval(() => this.send({ type: "ping", t: Date.now(), recv: this.recv }), 1000);
  }

  send(obj) {
    if (this.ws?.readyState === WebSocket.OPEN && this.sessionId) this.ws.send(JSON.stringify({ session_id: this.sessionId, ...obj }));
  }

  start() {
    this.sessionId = crypto.randomUUID().replace(/-/g, "");
    this.seq = 0; this.recv = 0; this.lastSrc = 0; this.pendingMeta = null;
    this.ws.send(JSON.stringify({
      type: "start", session_id: this.sessionId, prompt: this.prompt, regions: this.regions,
      width: SEND_W, height: SEND_H, fps: FPS, use_pe: false,
      input_codec: "mjpeg", output_codec: "mjpeg", output_quality: 82,
    }));
    clearInterval(this.timer);
    this.timer = setInterval(() => this.pushFrame(), 1000 / FPS);
  }

  restart(prompt, regions = this.regions) {
    this.prompt = prompt; this.regions = regions;
    if (this.granted) this.start();             // server tears the old stream down and starts the new instruction
  }

  onMessage(ev) {
    if (typeof ev.data === "string") {
      const msg = JSON.parse(ev.data);
      if (msg.session_id && this.sessionId && msg.session_id !== this.sessionId && msg.type !== "session_granted") return;
      switch (msg.type) {
        case "engine_info":
          SEND_W = msg.width || SEND_W; SEND_H = msg.height || SEND_H;
          FPS = Math.min(30, msg.max_fps || FPS);
          this.latestWins = !!msg.latest_frame_wins;
          this.grab.width = SEND_W; this.grab.height = SEND_H;
          break;
        case "engine_stage":
          this.stage = msg.stage; this.stageEta = msg.eta_s ?? null;
          if (msg.stage === "preview") this.stageSince = Date.now();
          this.onStatus(this.status, msg.stage === "avatar" ? "Rendu HD prêt." : "");
          break;
        case "engine_warming": this.setStatus("queued", "Démarrage du moteur IA sur le GPU (quelques minutes au premier lancement)…"); break;
        case "engine_error": this.setStatus("error", "Le moteur IA n'a pas démarré sur le GPU."); break;
        case "queue_position": this.setStatus("queued", `File d'attente : ${msg.ahead ?? msg.position}`); break;
        case "session_granted": this.granted = true; this.start(); this.setStatus("connecting", "Moteur prêt, premières images…"); break;
        case "output_frame": this.pendingMeta = msg; if (msg.source_seq) this.lastSrc = Math.max(this.lastSrc, msg.source_seq); break;
        case "session_timeout": this.stop(); this.setStatus("off", "Session libérée après inactivité."); break;
        default: break;
      }
      return;
    }
    const meta = this.pendingMeta; this.pendingMeta = null;
    this.recv++;
    this.send({ type: "ack", recv: this.recv });
    createImageBitmap(new Blob([ev.data], { type: "image/jpeg" })).then((bmp) => {
      if (this.out.width !== bmp.width || this.out.height !== bmp.height) { this.out.width = bmp.width; this.out.height = bmp.height; }
      this.outCtx.drawImage(bmp, 0, 0);
      bmp.close?.();
      const now = performance.now();
      if (this.lastOut) this.outFps = this.outFps * 0.9 + (1000 / Math.max(1, now - this.lastOut)) * 0.1;
      this.lastOut = now;
      if (meta?.t_capture_ms) {
        this.latencyMs = Date.now() - meta.t_capture_ms;   // same clock: real end-to-end delay
        if (this.latencyMs > DELAY_HIGH_MS) this.window = Math.max(WINDOW_MIN, this.window - 1);
        else if (this.latencyMs < DELAY_LOW_MS) this.window = Math.min(WINDOW_MAX, this.window + 0.25);
      }
      if (this.status !== "live") this.setStatus("live");
      this.onFrame();
    }).catch(() => {});
  }

  pushFrame() {
    const v = this.video, ws = this.ws;
    if (!ws || ws.readyState !== WebSocket.OPEN || !this.granted || this.encoding || v.readyState < 2) return;
    // Never queue on the phone: skip a frame if the network has not sent the previous ones yet.
    if (ws.bufferedAmount > (this.latestWins ? 60_000 : 600_000)) return;
    if (this.latestWins && this.seq - this.lastSrc >= Math.floor(this.window)) return;
    if (!this.latestWins && this.seq - this.recv > MAX_IN_FLIGHT) return;
    // Center-crop ("cover") the camera into the portrait send size.
    const vw = v.videoWidth, vh = v.videoHeight, s = Math.max(SEND_W / vw, SEND_H / vh);
    const dw = vw * s, dh = vh * s;
    this.grabCtx.drawImage(v, (SEND_W - dw) / 2, (SEND_H - dh) / 2, dw, dh);
    const t = Date.now();
    this.encoding = true;
    this.grab.toBlob((blob) => {
      this.encoding = false;
      if (!blob || this.ws !== ws || ws.readyState !== WebSocket.OPEN) return;
      this.seq++;
      this.send({ type: "frame_meta", seq: this.seq, t_capture_ms: t });
      ws.send(blob);
    }, "image/jpeg", this.latestWins ? 0.6 : 0.7);
  }

  cleanup() {
    clearInterval(this.timer); this.timer = null;
    clearInterval(this.pinger); this.pinger = null;
    this.granted = false; this.ws = null; this.sessionId = null;
  }

  stop() {
    const ws = this.ws;
    if (!ws) return;
    try { this.send({ type: "stop" }); ws.close(); } catch {}
    this.cleanup();
    this.setStatus("off");
  }
}
