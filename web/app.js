// Reality Shift - mobile web client (Safari on iPhone, no install).
// Chat commands are parsed by the backend (same engine + lexicon as the iOS app).
// Two rendering tiers, like the iOS app:
//  - Effets locaux (local.js): hair / skin / clothes recolor + lip tint computed IN the browser. Free,
//    no key, frames never leave the phone.
//  - Studio IA (Decart realtime over WebRTC): generative edits (gender, age, objects...). Optional,
//    paid, needs DECART_API_KEY on the server. The backend mints a short-lived token per connection;
//    no secret is embedded in this page.
import { LocalEffects } from "/static/local.js";

const GEN_FR = { gender: "genre", age: "âge", "hair shape": "coupe / longueur", "facial hair": "barbe",
  "body shape": "silhouette", "hand object": "objet en main" };
const genFr = (k) => GEN_FR[k] || (k.startsWith("clothing:") ? "forme du vêtement (la couleur est appliquée en local)" : k.startsWith("accessory:") ? "accessoire" : k);

const $ = (id) => document.getElementById(id);
const store = {
  load() { try { return JSON.parse(localStorage.getItem("rsai.session")) || null; } catch { return null; } },
  save(s) { localStorage.setItem("rsai.session", JSON.stringify(s)); },
};

let session = store.load() || { state: null, history: [] };   // history: previous states (undo)
let camStream = null;
let realtime = null;
let lastPrompt = "";
let effects = null;       // LocalEffects, loaded on first camera start
let effectsError = null;
let localPlan = null;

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
  if (!res.ok) throw new Error(`Erreur serveur (${res.status})`);
  return res.json();
}

function isInitial(state) {
  if (!state) return true;
  return !state.gender && !state.age && !state.skin && !state.facialHair && !state.makeup && !state.handObject
    && !state.hair.color && !state.hair.length && !state.hair.texture && !state.hair.bald
    && !Object.keys(state.face).length && !Object.keys(state.body).length
    && !Object.keys(state.clothing).length && !state.accessories.length;
}

const showingEffects = () => !!(camStream && !realtime && effects?.active);

function refreshBadges() {
  $("aibadge").hidden = !realtime || isInitial(session.state);
  $("cloud").hidden = !realtime;
  let mode = camStream ? "Aperçu caméra" : "Caméra éteinte";
  if (realtime) mode = "Studio IA";
  else if (showingEffects()) mode = `Filtre couleur (pas d'IA) · ${Math.round(effects.ms)} ms`;
  else if (camStream && !effects && !effectsError) mode = "Chargement des effets…";
  $("mode").textContent = mode;
  $("studioBtn").textContent = realtime ? "Arrêter le Studio IA" : "Démarrer le Studio IA";
  $("studioBtn").disabled = !camStream && !realtime;
  $("shotBtn").disabled = !camStream;
  $("fx").hidden = !showingEffects();
  $("local").style.visibility = showingEffects() ? "hidden" : "visible";
}
setInterval(() => { if (showingEffects()) refreshBadges(); }, 1000);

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
    say(`Effets locaux indisponibles sur ce navigateur : ${e.message || e}`);
  }
  refreshBadges();
}

async function startCamera() {
  camStream = await navigator.mediaDevices.getUserMedia({
    audio: false,
    video: { facingMode: "user", width: { ideal: 720 }, height: { ideal: 1280 }, frameRate: { ideal: 30 } },
  });
  $("local").srcObject = camStream;
  $("camBtn").textContent = "Éteindre la caméra";
  if (!localPlan && session.state) localPlan = (await api("/v1/plan", { text: "", state: session.state })).local;
  refreshBadges();
  loadEffects();
}

async function stopAll() {
  await stopStudio();
  camStream?.getTracks().forEach((t) => t.stop());
  camStream = null;
  effects?.stop();
  effects = null;              // released; reloaded (from cache) on next camera start
  $("local").srcObject = null;
  $("camBtn").textContent = "Activer la caméra";
  refreshBadges();
}

async function startStudio() {
  say("Connexion au Studio IA…");
  // Loaded only when the Studio is used: the local mode never contacts a third party.
  const { createDecartClient, models } = await import("https://esm.sh/@decartai/sdk@0.3.0");
  const model = models.realtime("lucy-2.5");
  // Decart expects the model's frame size (portrait = width/height swapped).
  await camStream.getVideoTracks()[0].applyConstraints({ width: model.height, height: model.width, frameRate: model.fps }).catch(() => {});
  const client = createDecartClient({
    // Called before every dial: each connection uses a fresh 2-minute token from our backend.
    apiKeyProvider: async () => (await api("/v1/realtime/token", { model: "lucy-2.5" })).apiKey,
  });
  const plan = await api("/v1/plan", { text: "", state: session.state });
  lastPrompt = plan.prompt;
  realtime = await client.realtime.connect(camStream, {
    model,
    mirror: "auto",
    onRemoteStream: (remote) => { $("remote").srcObject = remote; $("remote").hidden = false; $("local").hidden = true; },
    initialState: { prompt: { text: lastPrompt, enhance: true } },
  });
  realtime.on?.("error", (e) => say(`Studio IA : ${e?.message || e}`));
  say("Studio IA actif. Décrivez une transformation.");
  refreshBadges();
}

async function stopStudio() {
  if (!realtime) return;
  try { realtime.disconnect(); } catch {}
  realtime = null;
  $("remote").hidden = true; $("local").hidden = false; $("remote").srcObject = null;
  refreshBadges();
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
  const prompt = current.prompt;
  localPlan = current.local;
  effects?.setPlan(localPlan);
  if (realtime && prompt !== lastPrompt) { realtime.setPrompt(prompt, { enhance: true }); lastPrompt = prompt; }
  const lines = [];
  if (!plan.commands.length) lines.push("Je n'ai pas compris. Exemple : « cheveux roux », « peau plus foncée », « pull rouge », « maquillage discret ».");
  else lines.push(plan.control === "undo" ? "Dernière modification annulée." : `Compris (${plan.commands.length} modification${plan.commands.length > 1 ? "s" : ""}).`);
  if (plan.unparsed.length) lines.push(`Pas compris : « ${plan.unparsed.join(" », « ")} ».`);
  const gen = [...new Set((localPlan?.requiresGenerative || []).map(genFr))];
  if (!realtime && gen.length) lines.push(`Visible seulement avec le Studio IA : ${gen.join(", ")}.`);
  say(lines.join("\n"));
  refreshBadges();
}

async function capture() {
  // Saved only on this explicit tap; nothing is uploaded (share sheet = your choice).
  const v = realtime ? $("remote") : showingEffects() ? $("fx") : $("local");
  const c = $("canvas");
  c.width = v.videoWidth || v.width; c.height = v.videoHeight || v.height;
  const g = c.getContext("2d");
  g.drawImage(v, 0, 0);
  if (isInitial(session.state) && !realtime) return saveOrShare(c, "Reality Shift");
  // Visible AI notice burned into the image.
  const fs = Math.max(14, c.width * 0.032), pad = fs * 0.6;
  const text = realtime ? "Modifié par IA · Reality Shift" : "Image retouchée (filtre) · Reality Shift";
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
$("studioBtn").addEventListener("click", guard(() => (realtime ? stopStudio() : startStudio())));
$("undoBtn").addEventListener("click", guard(() => send("annule")));
$("resetBtn").addEventListener("click", guard(() => send("reviens à mon apparence initiale")));
$("shotBtn").addEventListener("click", guard(capture));
$("settingsBtn").addEventListener("click", () => $("settings").showModal());
document.addEventListener("visibilitychange", () => { if (document.hidden) stopAll(); });
refreshBadges();
