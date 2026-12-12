// Reality Shift - on-device effects for the web page (no cloud, no key, free).
// MediaPipe Tasks Vision (self-hosted WASM) segments hair / skin / clothes in the browser, a WebGL2
// shader recolors each region while keeping its shading, and Face Landmarker (loaded only when
// makeup is asked) gives the lip contour. Nothing leaves the phone: frames never go to a server.
// Mirrors the iOS local tier (RSCore.LocalRenderPlan + rsRecolor kernel); the plan comes from the
// backend's /v1/plan `local` field so both clients share the same rules.

const BASE = "/static";
const MONK = ["#F6EDE4", "#F3E7DB", "#F7EAD0", "#EADABA", "#D7BD96", "#A07E56", "#825C43", "#604134", "#3A312A", "#292420"];
// MediaPipe selfie_multiclass_256x256 classes: 0 background, 1 hair, 2 body skin, 3 face skin, 4 clothes, 5 others.
const LIPS_OUTER = [61, 185, 40, 39, 37, 0, 267, 269, 270, 409, 291, 375, 321, 405, 314, 17, 84, 181, 91, 146];
const LIPS_INNER = [78, 191, 80, 81, 82, 13, 312, 311, 310, 415, 308, 324, 318, 402, 317, 14, 87, 178, 88, 95];

const hexToRGB = (h) => { const v = parseInt(h.replace("#", ""), 16); return [(v >> 16 & 255) / 255, (v >> 8 & 255) / 255, (v & 255) / 255]; };
const toLin = (c) => (c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4);
const linRGB = (rgb) => rgb.map(toLin);
const luma = (rgb) => 0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2];

const VERT = `#version 300 es
in vec2 p; out vec2 uv;
void main() { uv = vec2((p.x + 1.0) * 0.5, (1.0 - p.y) * 0.5); gl_Position = vec4(p, 0.0, 1.0); }`;

const FRAG = `#version 300 es
precision highp float;
in vec2 uv; out vec4 o;
uniform sampler2D uVideo, uMask, uLips;
uniform vec2 uMaskTexel;
uniform vec3 uHair, uSkin, uClothes, uLip;   // linear-light targets
uniform vec4 uOn;                            // strengths: hair, skin, clothes, lips
uniform vec3 uMean;                          // mean linear luma of hair, skin, clothes regions
const vec3 K = vec3(0.2126, 0.7152, 0.0722);
vec3 lin(vec3 c) { return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(0.04045, c)); }
vec3 srgb(vec3 c) { return mix(c * 12.92, 1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055, step(0.0031308, c)); }
vec4 soft(sampler2D t, vec2 at, vec2 d) {   // 3x3 tent blur: feathers the 256px mask edges
  vec4 s = texture(t, at) * 4.0;
  s += (texture(t, at + vec2(d.x, 0.0)) + texture(t, at - vec2(d.x, 0.0)) + texture(t, at + vec2(0.0, d.y)) + texture(t, at - vec2(0.0, d.y))) * 2.0;
  s += texture(t, at + d) + texture(t, at - d) + texture(t, at + vec2(d.x, -d.y)) + texture(t, at + vec2(-d.x, d.y));
  return s / 16.0;
}
// Texture-preserving recolor (same math as the iOS rsRecolor kernel).
vec3 recolor(vec3 src, vec3 target, float meanL, float a) {
  float l = dot(src, K);
  float ratio = clamp(l / max(meanL, 0.001), 0.0, 4.0);
  vec3 shaded = clamp(target * ratio, 0.0, 1.0);
  vec3 outc = mix(shaded, shaded + (src - l) * 0.15, 0.5);
  return mix(src, clamp(outc, 0.0, 1.0), clamp(a, 0.0, 1.0));
}
void main() {
  vec3 c = lin(texture(uVideo, uv).rgb);
  vec4 m = soft(uMask, uv, uMaskTexel);       // r hair, g skin, b clothes
  if (uOn.x > 0.0) c = recolor(c, uHair, uMean.x, m.r * uOn.x);
  if (uOn.y > 0.0) c = recolor(c, uSkin, uMean.y, m.g * uOn.y);
  if (uOn.z > 0.0) c = recolor(c, uClothes, uMean.z, m.b * uOn.z);
  if (uOn.w > 0.0) {                           // lip tint: keep luminance, take the lipstick's chroma
    float lm = soft(uLips, uv, uMaskTexel).r;
    float l = dot(c, K);
    vec3 tint = clamp(uLip * (l / max(dot(uLip, K), 0.01)) * 0.9, 0.0, 1.0);
    c = mix(c, tint, lm * uOn.w);
  }
  o = vec4(srgb(c), 1.0);
}`;

export class LocalEffects {
  constructor(video, canvas) {
    this.video = video;
    this.canvas = canvas;
    this.plan = null;
    this.running = false;
    this.segmenter = null;
    this.face = null;
    this.faceLoading = null;
    this.ema = null;                         // Float32 per-pixel soft masks (EMA over frames)
    this.mean = [0.18, 0.18, 0.18];
    this.measuredSkin = null;
    this.frame = 0;
    this.lastTs = -1;
    this.ms = 0;                             // measured processing time per frame (ms)
    this.onStatus = () => {};
  }

  /** Loads the segmentation runtime + model (~30 MB the first time, then cached by Safari). */
  async init() {
    const { FilesetResolver, ImageSegmenter, FaceLandmarker } = await import(`${BASE}/vendor/mediapipe/vision_bundle.mjs`);
    this.FaceLandmarker = FaceLandmarker;
    this.fileset = await FilesetResolver.forVisionTasks(`${BASE}/vendor/mediapipe/wasm`);
    const opts = (delegate) => ({
      baseOptions: { modelAssetPath: `${BASE}/models/selfie_multiclass_256x256.tflite`, delegate },
      runningMode: "VIDEO", outputCategoryMask: true, outputConfidenceMasks: false,
    });
    try { this.segmenter = await ImageSegmenter.createFromOptions(this.fileset, opts("GPU")); }
    catch { this.segmenter = await ImageSegmenter.createFromOptions(this.fileset, opts("CPU")); }
    this.setupGL();
  }

  async ensureFace() {
    if (this.face || this.faceLoading) return this.faceLoading;
    const opts = (delegate) => ({
      baseOptions: { modelAssetPath: `${BASE}/models/face_landmarker.task`, delegate },
      runningMode: "VIDEO", numFaces: 1,
    });
    this.faceLoading = this.FaceLandmarker.createFromOptions(this.fileset, opts("GPU"))
      .catch(() => this.FaceLandmarker.createFromOptions(this.fileset, opts("CPU")))
      .then((f) => { this.face = f; });
    return this.faceLoading;
  }

  setupGL() {
    const gl = this.canvas.getContext("webgl2", { premultipliedAlpha: false, preserveDrawingBuffer: true });
    if (!gl) throw new Error("WebGL2 indisponible sur ce navigateur.");
    this.gl = gl;
    const sh = (type, src) => {
      const s = gl.createShader(type); gl.shaderSource(s, src); gl.compileShader(s);
      if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(s));
      return s;
    };
    const prog = gl.createProgram();
    gl.attachShader(prog, sh(gl.VERTEX_SHADER, VERT));
    gl.attachShader(prog, sh(gl.FRAGMENT_SHADER, FRAG));
    gl.linkProgram(prog);
    if (!gl.getProgramParameter(prog, gl.LINK_STATUS)) throw new Error(gl.getProgramInfoLog(prog));
    gl.useProgram(prog);
    this.prog = prog;
    const buf = gl.createBuffer();
    gl.bindBuffer(gl.ARRAY_BUFFER, buf);
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 1, -1, -1, 1, 1, 1]), gl.STATIC_DRAW);
    const loc = gl.getAttribLocation(prog, "p");
    gl.enableVertexAttribArray(loc);
    gl.vertexAttribPointer(loc, 2, gl.FLOAT, false, 0, 0);
    const tex = (unit, name) => {
      const t = gl.createTexture();
      gl.activeTexture(gl.TEXTURE0 + unit); gl.bindTexture(gl.TEXTURE_2D, t);
      for (const [k, v] of [[gl.TEXTURE_MIN_FILTER, gl.LINEAR], [gl.TEXTURE_MAG_FILTER, gl.LINEAR], [gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE], [gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE]]) gl.texParameteri(gl.TEXTURE_2D, k, v);
      gl.uniform1i(gl.getUniformLocation(prog, name), unit);
      return t;
    };
    this.texVideo = tex(0, "uVideo");
    this.texMask = tex(1, "uMask");
    this.texLips = tex(2, "uLips");
    gl.pixelStorei(gl.UNPACK_ALIGNMENT, 1);
    this.u = Object.fromEntries(["uMaskTexel", "uHair", "uSkin", "uClothes", "uLip", "uOn", "uMean"].map((n) => [n, gl.getUniformLocation(prog, n)]));
    this.lipsCanvas = Object.assign(document.createElement("canvas"), { width: 256, height: 256 });
    this.lipsCtx = this.lipsCanvas.getContext("2d");
    this.probe = Object.assign(document.createElement("canvas"), { width: 64, height: 64 });
    this.probeCtx = this.probe.getContext("2d", { willReadFrequently: true });
  }

  /** `plan` = backend /v1/plan `local` field (hex colors). null or empty = plain camera. */
  setPlan(plan) {
    this.plan = plan;
    if (plan?.makeup) this.ensureFace().catch(() => this.onStatus("Maquillage indisponible (modèle visage non chargé)."));
  }

  get active() {
    const p = this.plan;
    return !!(p && (p.skin || p.hairColor || p.clothesColor || p.makeup));
  }

  start() {
    if (this.running) return;
    this.running = true;
    const loop = () => {
      if (!this.running) return;
      try { this.render(); } catch (e) { this.onStatus(`Effets locaux : ${e.message || e}`); }
      if (this.video.requestVideoFrameCallback) this.video.requestVideoFrameCallback(loop);
      else requestAnimationFrame(loop);
    };
    loop();
  }

  stop() { this.running = false; }

  segment(ts) {
    const res = this.segmenter.segmentForVideo(this.video, ts);
    const mask = res.categoryMask;
    if (!mask) return;
    const w = mask.width, h = mask.height, data = mask.getAsUint8Array();
    res.close?.();
    if (!this.ema || this.ema.length !== w * h * 3) { this.ema = new Float32Array(w * h * 3); this.mw = w; this.mh = h; this.rgba = new Uint8Array(w * h * 4); }
    const e = this.ema, out = this.rgba, a = 0.55;   // EMA weight of the new frame: steadier edges, small lag
    for (let i = 0; i < w * h; i++) {
      const c = data[i];
      const hair = c === 1 ? 1 : 0, skin = c === 2 || c === 3 ? 1 : 0, cloth = c === 4 ? 1 : 0;
      const j = i * 3;
      e[j] += (hair - e[j]) * a; e[j + 1] += (skin - e[j + 1]) * a; e[j + 2] += (cloth - e[j + 2]) * a;
      const k = i * 4;
      out[k] = e[j] * 255; out[k + 1] = e[j + 1] * 255; out[k + 2] = e[j + 2] * 255; out[k + 3] = 255;
    }
  }

  /** Every few frames: mean luminance (and mean skin color) of each region, for shading-preserving recolor. */
  measure() {
    if (!this.ema) return;
    const g = this.probeCtx;
    g.drawImage(this.video, 0, 0, 64, 64);
    const px = g.getImageData(0, 0, 64, 64).data;
    const sum = [0, 0, 0], wsum = [0, 0, 0], skin = [0, 0, 0];
    for (let y = 0; y < 64; y++) for (let x = 0; x < 64; x++) {
      const mi = (Math.floor(y * this.mh / 64) * this.mw + Math.floor(x * this.mw / 64)) * 3;
      const pi = (y * 64 + x) * 4;
      const rgb = [toLin(px[pi] / 255), toLin(px[pi + 1] / 255), toLin(px[pi + 2] / 255)];
      const l = luma(rgb);
      for (let r = 0; r < 3; r++) { const wgt = this.ema[mi + r]; sum[r] += l * wgt; wsum[r] += wgt; }
      const ws = this.ema[mi + 1];
      skin[0] += px[pi] * ws; skin[1] += px[pi + 1] * ws; skin[2] += px[pi + 2] * ws;
    }
    for (let r = 0; r < 3; r++) if (wsum[r] > 4) this.mean[r] = this.mean[r] * 0.7 + (sum[r] / wsum[r]) * 0.3;
    if (wsum[1] > 4) this.measuredSkin = skin.map((v) => v / wsum[1] / 255);
  }

  /** Monk level closest to the measured skin color, shifted by `steps` (relative skin edits). */
  relativeSkin(steps) {
    if (!this.measuredSkin) return null;
    let best = 0, bestD = Infinity;
    MONK.forEach((h, i) => { const c = hexToRGB(h); const d = c.reduce((s, v, k) => s + (v - this.measuredSkin[k]) ** 2, 0); if (d < bestD) { bestD = d; best = i; } });
    return MONK[Math.max(0, Math.min(9, best + steps))];
  }

  drawLips(ts) {
    const g = this.lipsCtx;
    g.clearRect(0, 0, 256, 256);
    if (!this.face) return false;
    const lm = this.face.detectForVideo(this.video, ts).faceLandmarks?.[0];
    if (!lm) return false;
    const path = (idx) => { g.moveTo(lm[idx[0]].x * 256, lm[idx[0]].y * 256); for (const i of idx.slice(1)) g.lineTo(lm[i].x * 256, lm[i].y * 256); g.closePath(); };
    g.fillStyle = "#fff";
    g.beginPath(); path(LIPS_OUTER); path(LIPS_INNER); g.fill("evenodd");   // lips only, mouth opening stays clear
    return true;
  }

  render() {
    const v = this.video, gl = this.gl;
    if (v.readyState < 2 || !v.videoWidth) return;
    if (this.canvas.width !== v.videoWidth || this.canvas.height !== v.videoHeight) {
      this.canvas.width = v.videoWidth; this.canvas.height = v.videoHeight;
    }
    const p = this.plan || {};
    let ts = performance.now();
    if (ts <= this.lastTs) ts = this.lastTs + 1;            // MediaPipe needs strictly increasing timestamps
    const t0 = ts;
    const needSeg = !!(p.skin || p.hairColor || p.clothesColor);
    if (needSeg) { this.segment(ts); if (this.frame % 6 === 0) this.measure(); }
    const lips = p.makeup && this.drawLips(ts + 0.5);
    this.lastTs = ts + 0.5;
    this.frame++;

    gl.viewport(0, 0, this.canvas.width, this.canvas.height);
    gl.activeTexture(gl.TEXTURE0); gl.bindTexture(gl.TEXTURE_2D, this.texVideo);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, v);
    if (needSeg && this.rgba) {
      gl.activeTexture(gl.TEXTURE1); gl.bindTexture(gl.TEXTURE_2D, this.texMask);
      gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, this.mw, this.mh, 0, gl.RGBA, gl.UNSIGNED_BYTE, this.rgba);
      gl.uniform2f(this.u.uMaskTexel, 1 / this.mw, 1 / this.mh);
    }
    if (lips) {
      gl.activeTexture(gl.TEXTURE2); gl.bindTexture(gl.TEXTURE_2D, this.texLips);
      gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, this.lipsCanvas);
    }
    let skinHex = null;
    if (p.skin?.mode === "absolute") skinHex = p.skin.color;
    else if (p.skin?.mode === "relative") skinHex = this.relativeSkin(p.skin.steps);
    const set3 = (u, hex) => gl.uniform3fv(u, linRGB(hexToRGB(hex || "#000000")));
    set3(this.u.uHair, p.hairColor); set3(this.u.uSkin, skinHex); set3(this.u.uClothes, p.clothesColor);
    set3(this.u.uLip, p.makeup?.lipColor);
    // Target luminance follows the target colour, shading follows the measured region (see recolor()).
    gl.uniform4f(this.u.uOn,
      needSeg && this.rgba && p.hairColor ? 0.85 : 0,
      needSeg && this.rgba && skinHex ? 0.6 : 0,
      needSeg && this.rgba && p.clothesColor ? 0.85 : 0,
      lips ? Math.min(1, (p.makeup?.lipOpacity || 0) * 1.4) : 0);
    gl.uniform3fv(this.u.uMean, this.mean);
    gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
    this.ms = this.ms * 0.9 + (performance.now() - t0) * 0.1;   // measured on this device, shown in the UI
  }
}
