# Brancher le moteur IA génératif (JoyAI-Video-Edit sur un GPU loué)

Pourquoi : voir `docs/AUDIT_MOTEUR.md`. Votre PC (RTX 5070 12 Go) ne suffit pas : il faut ~28 Go de mémoire GPU.

## Coût
RTX 5090 sur RunPod : 0,69 $/h (Community) à 1,39 $/h (Secure), **seulement quand le serveur est allumé**. Arrêtez-le (« Stop ») après usage. Stockage du disque arrêté : quelques centimes par jour.

## 1. Créer le serveur (une fois, ~45 min dont ~40 d'installation automatique)
1. Compte sur https://www.runpod.io, ajoutez ~10 $ de crédit.
2. **Pods → Deploy** → GPU **RTX 5090** → modèle « RunPod PyTorch » **CUDA 12.8**.
3. Disque : **Volume 120 Go** (monté sur `/workspace`).
4. **Expose HTTP Ports : `8000`**.
5. **Environment Variables** : `RSAI_GPU_SECRET` = une longue phrase aléatoire (notez-la).
6. Deploy, puis **Connect → Web Terminal**.
7. Copiez le fichier `gpu/install_runpod.sh` du dépôt dans le terminal (`nano install.sh`, coller, Ctrl+O, Ctrl+X) puis `bash install.sh`. À la fin il démarre tout seul.
8. Vérifiez `https://<id-du-pod>-8000.proxy.runpod.net/health` → `"engine": true` (le premier démarrage compile des noyaux : plusieurs minutes).

## 2. Relier la page web (Render → Environment)
- `RSAI_GPU_URL` = `wss://<id-du-pod>-8000.proxy.runpod.net/ws`
- `RSAI_GPU_SECRET` = la même phrase qu'à l'étape 1.5
Save Changes. `/health` de la page doit afficher `"generativeConfigured": true`.

## 3. Utilisation
Ouvrez la page sur l'iPhone, activez la caméra, décrivez la transformation : l'image transformée **remplace l'aperçu caméra**. En haut : latence mesurée (capture → image transformée affichée) et images/s reçues.
Les fois suivantes : RunPod → Start le pod → Web Terminal → `bash /workspace/rsai-gpu/start.sh`.

## Sécurité
- Seul le port 8000 (passerelle) est exposé ; JoyAI écoute sur 127.0.0.1. La passerelle exige un jeton signé valable 60 s, émis par votre page privée.
- Flux chiffré (wss). Aucune image n'est enregistrée sur le serveur (enregistrements JoyAI jamais demandés, dossier temporaire).

## Ce qui est testé / pas testé
- ✅ Chaîne complète page web → jeton → passerelle → moteur → image affichée, testée avec un **faux moteur** au même protocole (`gpu/dev/mock_engine.py`) : consignes transmises et changées en direct, ~25 i/s en local.
- ❌ Pas encore testé avec le vrai JoyAI sur GPU (pas de GPU ici) : qualité, latence réelle 5G/Wi-Fi, installation sur RunPod.
