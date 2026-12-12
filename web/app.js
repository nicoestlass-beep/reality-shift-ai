// Reality Shift - mobile web client (Safari on iPhone, no install).
// Chat commands are parsed by the backend (same engine + lexicon as the iOS app).
// Rendering, by priority:
//  1. IA générative (gen.js): the camera is redrawn live by JoyAI-Video-Edit on OUR rented GPU and
//     the result replaces the preview. Real appearance changes (hair, clothes, objects...).
//  2. Filtre couleur (local.js): fallback when the GPU is off. A colour filter on segmentation masks,
//     computed in the browser. Explicitly NOT presented as AI.
import { LocalEffects } from "/static/local.js";
import { GenerativeCamera } from "/static/gen.js";

const GEN_FR = { gender: "genre", age: "âge", "hair shape": "coupe / longueur", "facial hair": "barbe",
  "body shape": "silhouette", "hand object": "objet en main" };
const genFr = (k) => GEN_FR[k] || (k.startsWith("clothing:") ? "forme du vêtement" : k.startsWith("accessory:") ? "accessoire" : k);

const $ = (id) => document.getElementById(id);
const store = {
  load() { try { return JSON.parse(localStorage.getItem("rsai.session")) || null; } catch { return null; } },
  save(s) { localStorage.setItem("rsai.session", JSON.stringify(s)); },
};

let session = store.load() || { state: null, history: [] };   // history: previous states (undo)
let camStream = null;
let effects = null;       // LocalEffects (colour filter fallback), loaded on first camera start
let effectsError = null;
let localPlan = null;
let prompt = "";
let regions = ["all"];   // body parts the AI may redraw; the rest stays the real camera
let genAvailable = false; // server has a GPU engine configured
let aiOn = true;          // user toggle
let engine = null;        // GenerativeCamera

function say(text) { $("reply").textContent = text; }

async function api(path, body) {
  const res = await fetch(path, {
    method: "POST",
    // Same-origin: the private session cookie authenticates the page (no code stored in the browser).
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });
  if (res.status === 401) { location.reload(); throw new Error("Session expirée, reconnectez-vous."); }
  if (res.status === 429) throw new Error("Trop de tentatives, réessayez dans une minute.");
  if (!res.ok) {
    let detail = ""; try { detail = (await res.json()).detail || ""; } catch {}
    throw new Error(detail || `Erreur serveur (${res.status})`);
  }
  return res.json();
}

function isInitial(state) {
  if (!state) return true;
  return !state.gender && !state.age && !state.skin && !state.facialHair && !state.makeup && !state.handObject
    && !state.hair.color && !state.hair.length && !state.hair.texture && !state.hair.bald
    && !Object.keys(state.face).length && !Object.keys(state.body).length
    && !Object.keys(state.clothing).length && !state.accessories.length;
}

const showingGen = () => !!(camStream && engine?.active);
const showingEffects = () => !!(camStream && !showingGen() && effects?.active);

function refreshBadges() {
  const gen = showingGen();
  $("aibadge").hidden = !gen;
  $("cloud").hidden = !(engine && engine.status !== "off");
  let mode = camStream ? "Aperçu caméra" : "Caméra éteinte";
  if (gen) {
    mode = `IA générative · ${engine.latencyMs ?? "…"} ms · ${Math.round(engine.outFps)} i/s`;
    if (engine.stage === "preview") {
      const left = engine.stageEta ? Math.max(0, Math.round(engine.stageEta - (Date.now() - engine.stageSince) / 1000)) : null;
      mode = `Rendu HD en cours${left ? ` · ~${left} s` : "…"} · aperçu`;
    } else if (engine.stage === "avatar") mode = `IA HD animée · ${engine.latencyMs ?? "…"} ms · ${Math.round(engine.outFps)} i/s`;
  }
  else if (engine?.status === "connecting" || engine?.status === "queued") mode = "Connexion au moteur IA…";
  else if (showingEffects()) mode = `Filtre couleur (pas d'IA) · ${Math.round(effects.ms)} ms`;
  $("mode").textContent = mode;
  $("studioBtn").textContent = aiOn ? "Moteur IA : activé" : "Moteur IA : désactivé";
  $("studioBtn").disabled = !genAvailable;
  $("shotBtn").disabled = !camStream;
  $("pairBtn").hidden = genAvailable;
  $("gen").hidden = !gen;
  $("fx").hidden = !showingEffects();
  $("local").style.visibility = gen || showingEffects() ? "hidden" : "visible";
}
setInterval(() => { if (showingGen() || showingEffects()) refreshBadges(); }, 1000);

async function loadEffects() {
  if (effects || effectsError) return;
  try {
    const fx = new LocalEffects($("local"), $("fx"));
    fx.onStatus = say;
    await fx.init();                          // ~30 MB the first time (runtime + model), then cached
    effects = fx;
    effects.setPlan(localPlan);
    effects.start();
  } catch (e) {
    effectsError = e;
  }
  }

/** Starts, re-targets or stops the generative stream to match the current state. */
async function syncEngine() {
  const want = camStream && genAvailable && aiOn && !isInitial(session.state) && prompt;
  if (!want) { engine?.stop(); refreshBadges(); return; }
  if (!engine) {
    engine = new GenerativeCamera($("local"), $("gen"), api);
    engine.onStatus = (st, detail) => { if (detail) say(detail); refreshBadges(); };
  }
  if (engine.status === "off" || engine.status === "error") await engine.connect(prompt, regions);
  else if (engine.prompt !== prompt) engine.restart(prompt, regions);
  }

async function startCamera() {
  camStream = await navigator.mediaDevices.getUserMedia({
    audio: false,
    video: { facingMode: "user", width: { ideal: 720 }, height: { ideal: 1280 }, frameRate: { ideal: 30 } },
  });
  $("local").srcObject = camStream;
  $("camBtn").textContent = "Éteindre la caméra";
  if (session.state) {
    const cur = await api("/v1/plan", { text: "", state: session.state });
    localPlan = cur.local; prompt = cur.prompt; regions = cur.regions || ["all"];
  }
    await syncEngine();
  if (!genAvailable) loadEffects();
}

async function stopAll() {
  engine?.stop();
  camStream?.getTracks().forEach((t) => t.stop());
  camStream = null;
  effects?.stop();
  effects = null;              // released; reloaded (from cache) on next camera start
  $("local").srcObject = null;
  $("camBtn").textContent = "Activer la caméra";
  }

async function send(text) {
  const plan = await api("/v1/plan", { text, state: session.state });
  if (plan.control === "undo") {
    session.state = session.history.pop() || null;
  } else if (plan.commands.length) {
    session.history.push(session.state);
    session.state = plan.state;
  }
  session.history = session.history.slice(-100);
  store.save(session);
  const current = await api("/v1/plan", { text: "", state: session.state });
  prompt = current.prompt;
  regions = current.regions || ["all"];
  localPlan = current.local;
  effects?.setPlan(localPlan);
  await syncEngine();
  const lines = [];
  if (!plan.commands.length) lines.push("Je n'ai pas compris. Exemple : « cheveux roux », « peau plus foncée », « pull rouge », « maquillage discret ».");
  else lines.push(plan.control === "undo" ? "Dernière modification annulée." : `Compris (${plan.commands.length} modification${plan.commands.length > 1 ? "s" : ""}).`);
  if (plan.unparsed.length) lines.push(`Pas compris : « ${plan.unparsed.join(" », « ")} ».`);
  if (!genAvailable && !isInitial(session.state)) {
    const gen = [...new Set((localPlan?.requiresGenerative || []).map(genFr))];
    lines.push("Moteur IA non branché : seul un filtre couleur est appliqué" + (gen.length ? ` (pas de ${gen.join(", ")})` : "") + ".");
  }
  say(lines.join("\n"));
  }

async function capture() {
  // Saved only on this explicit tap; nothing is uploaded (share sheet = your choice).
  const gen = showingGen();
  const v = gen ? $("gen") : showingEffects() ? $("fx") : $("local");
  const c = $("canvas");
  c.width = v.videoWidth || v.width; c.height = v.videoHeight || v.height;
  const g = c.getContext("2d");
  g.drawImage(v, 0, 0);
  if (!gen && !showingEffects()) return saveOrShare(c, "Reality Shift");
  // Visible AI notice burned into the image.
  const fs = Math.max(14, c.width * 0.032), pad = fs * 0.6;
  const text = gen ? "Modifié par IA · Reality Shift" : "Image retouchée (filtre) · Reality Shift";
  g.font = `600 ${fs}px -apple-system, system-ui, sans-serif`;
  const w = g.measureText(text).width + pad * 2, h = fs + pad;
  g.fillStyle = "rgba(0,0,0,.55)";
  g.beginPath(); g.roundRect(c.width * 0.03, c.height - h - c.width * 0.03, w, h, h / 2); g.fill();
  g.fillStyle = "#fff"; g.fillText(text, c.width * 0.03 + pad, c.height - c.width * 0.03 - pad * 0.8);
  return saveOrShare(c, text);
}

async function saveOrShare(c, text) {
  const blob = await new Promise((r) => c.toBlob(r, "image/jpeg", 0.9));
  const file = new File([blob], `reality-shift-${Date.now()}.jpg`, { type: "image/jpeg" });
  if (navigator.canShare?.({ files: [file] })) {
    await navigator.share({ files: [file], text });          // share sheet -> ChatGPT, Claude, Messages...
  } else {
    const a = document.createElement("a"); a.href = URL.createObjectURL(blob); a.download = file.name; a.click();
  }
}

const guard = (fn) => async (...a) => { try { await fn(...a); } catch (e) { say(e.message || String(e)); refreshBadges(); } };

$("chat").addEventListener("submit", guard(async (e) => {
  e.preventDefault();
  const t = $("msg").value.trim();
  if (!t) return;
  $("msg").value = "";
  await send(t);
}));
$("camBtn").addEventListener("click", guard(() => (camStream ? stopAll() : startCamera())));
$("studioBtn").addEventListener("click", guard(async () => { aiOn = !aiOn; await syncEngine(); if (!aiOn) loadEffects(); }));
$("undoBtn").addEventListener("click", guard(() => send("annule")));
$("resetBtn").addEventListener("click", guard(() => send("reviens à mon apparence initiale")));
$("shotBtn").addEventListener("click", guard(capture));
$("pairBtn").addEventListener("click", guard(async () => {
  const { code } = await api("/v1/gen/pair-code", {});
  say(`Code d'association de votre PC : ${code.slice(0, 4)}-${code.slice(4)}\nValable 10 minutes, une seule fois. Donnez-le à Claude (ou lancez le moteur du PC avec ce code).`);
}));
$("settingsBtn").addEventListener("click", () => $("settings").showModal());
document.addEventListener("visibilitychange", () => { if (document.hidden) stopAll(); });
fetch("/health").then((r) => r.json()).then((h) => { genAvailable = !!h.generativeConfigured; refreshBadges(); }).catch(() => {});
refreshBadges();
