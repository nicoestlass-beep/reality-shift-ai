// Reality Shift - mobile web client (Safari on iPhone, no install).
// Chat commands are parsed by the backend (same engine + lexicon as the iOS app). Rendering is the
// Studio IA tier only (Decart realtime over WebRTC): browsers cannot run the native local pipeline.
// No secret is embedded: the backend mints a short-lived token right before each connection.
import { createDecartClient, models } from "https://esm.sh/@decartai/sdk@0.3.0";

const $ = (id) => document.getElementById(id);
const store = {
  get code() { return localStorage.getItem("rsai.code") || ""; },
  set code(v) { localStorage.setItem("rsai.code", v); },
  load() { try { return JSON.parse(localStorage.getItem("rsai.session")) || null; } catch { return null; } },
  save(s) { localStorage.setItem("rsai.session", JSON.stringify(s)); },
};

let session = store.load() || { state: null, history: [] };   // history: previous states (undo)
let camStream = null;
let realtime = null;
let lastPrompt = "";

function say(text) { $("reply").textContent = text; }

async function api(path, body) {
  const res = await fetch(path, {
    method: "POST",
    headers: { "Content-Type": "application/json", "X-RSAI-Access": store.code },
    body: JSON.stringify(body),
  });
  if (res.status === 401) throw new Error("Code d'accès refusé : ouvrez ⚙︎ Paramètres.");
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

function refreshBadges() {
  $("aibadge").hidden = isInitial(session.state);
  $("cloud").hidden = !realtime;
  $("mode").textContent = realtime ? "Studio IA" : (camStream ? "Aperçu caméra" : "Caméra éteinte");
  $("studioBtn").textContent = realtime ? "Arrêter le Studio IA" : "Démarrer le Studio IA";
  $("studioBtn").disabled = !camStream && !realtime;
  $("shotBtn").disabled = !realtime;
}

async function startCamera() {
  // Decart realtime expects the model's frame size; portrait = width/height swapped.
  const model = models.realtime("lucy-2.5");
  camStream = await navigator.mediaDevices.getUserMedia({
    audio: false,
    video: { facingMode: "user", frameRate: model.fps, width: model.height, height: model.width },
  });
  $("local").srcObject = camStream;
  $("camBtn").textContent = "Éteindre la caméra";
  refreshBadges();
}

async function stopAll() {
  await stopStudio();
  camStream?.getTracks().forEach((t) => t.stop());
  camStream = null;
  $("local").srcObject = null;
  $("camBtn").textContent = "Activer la caméra";
  refreshBadges();
}

async function startStudio() {
  if (!store.code) { $("settings").showModal(); return; }
  say("Connexion au Studio IA…");
  const model = models.realtime("lucy-2.5");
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
  const prompt = (await api("/v1/plan", { text: "", state: session.state })).prompt;
  if (realtime && prompt !== lastPrompt) { realtime.setPrompt(prompt, { enhance: true }); lastPrompt = prompt; }
  const lines = [];
  if (!plan.commands.length) lines.push("Je n'ai pas compris. Exemple : « cheveux roux », « ajoute des lunettes », « remplace l'objet dans ma main par une pomme ».");
  else lines.push(plan.control === "undo" ? "Dernière modification annulée." : `Compris (${plan.commands.length} modification${plan.commands.length > 1 ? "s" : ""}).`);
  if (plan.unparsed.length) lines.push(`Pas compris : « ${plan.unparsed.join(" », « ")} ».`);
  if (!realtime && plan.commands.length) lines.push("Démarrez le Studio IA pour voir le rendu.");
  say(lines.join("\n"));
  refreshBadges();
}

async function capture() {
  const v = $("remote");
  const c = $("canvas");
  c.width = v.videoWidth; c.height = v.videoHeight;
  const g = c.getContext("2d");
  g.drawImage(v, 0, 0);
  // Visible AI notice burned into the image.
  const fs = Math.max(14, c.width * 0.032), pad = fs * 0.6, text = "Modifié par IA · Reality Shift";
  g.font = `600 ${fs}px -apple-system, system-ui, sans-serif`;
  const w = g.measureText(text).width + pad * 2, h = fs + pad;
  g.fillStyle = "rgba(0,0,0,.55)";
  g.beginPath(); g.roundRect(c.width * 0.03, c.height - h - c.width * 0.03, w, h, h / 2); g.fill();
  g.fillStyle = "#fff"; g.fillText(text, c.width * 0.03 + pad, c.height - c.width * 0.03 - pad * 0.8);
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
$("settingsBtn").addEventListener("click", () => { $("accessCode").value = store.code; $("settings").showModal(); });
$("settings").addEventListener("close", () => { if ($("accessCode").value) store.code = $("accessCode").value; });
document.addEventListener("visibilitychange", () => { if (document.hidden) stopAll(); });
refreshBadges();
