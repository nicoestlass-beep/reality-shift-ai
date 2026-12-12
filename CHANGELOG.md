# Changelog

## 0.2.0 — 2026-12-12
### Ajouté
- Page web privée : écran de connexion par code, cookie signé HMAC 30 jours (HttpOnly, SameSite=strict, Secure), anti-force brute, en-têtes de sécurité, tout le reste en 404 sans session. Blueprint Render (`render.yaml`, docs/WEB_PRIVATE.md).
- Effets locaux dans la page web (`web/local.js`) : MediaPipe Tasks Vision 1.4.0 auto-hébergé (WASM + modèles téléchargés au build, intégrité npm vérifiée), segmentation multiclasse → recoloration cheveux / teint (Monk absolu ou relatif) / haut, teinte des lèvres via Face Landmarker, shader WebGL2 en lumière linéaire (même calcul que le noyau iOS). Aucune image ne quitte l'appareil. Le SDK Decart n'est chargé qu'au démarrage du Studio IA.
- `/v1/plan` renvoie `local` (plan de rendu local, miroir de `RSCore.LocalRenderPlan`). 48 tests pytest.
### Corrigé
- iOS : `LocalRenderPlan` init public, API Decart réelle (`DecartRealtimeManager`), API Swift MediaPipe 1.4 (`ImageSegmenterOptions` par initialiseur, `MPMask.uint8Elements`). CI iOS sur macos-26 (Xcode 26.6 requis par MediaPipe).

## 0.1.0 — 2026-12-12
### Ajouté
- Audit technologique sourcé (docs/TECH_AUDIT.md) et architecture hybride local + Studio IA.
- `shared/lexicon.json` et `shared/fixtures/commands.json` : vocabulaire et 27 cas de test communs.
- Backend FastAPI : jetons Decart éphémères (code d'accès, limite de débit, liste de modèles, durée max), `/v1/plan`, service du client web. 43 tests pytest verts.
- RSCore (Swift) : analyseur FR/EN, session avec annulation, composition de prompt, plan de rendu local, filtre One Euro, descriptions FR. Tests XCTest écrits.
- App iOS : caméra AVFoundation, détection Vision + MediaPipe multiclasse, masque d'objet tenu, rendu Core Image + noyaux Metal (carnation, cheveux, vêtements, maquillage, traits, lunettes, objet recoloré/effacé/remplacé), affichage Metal, HUD de performance, photo/vidéo avec mention « Modifié par IA », galerie et partage, Studio IA Decart, chat hybride (règles + Apple Foundation Models), interface SwiftUI (caméra, chat, 4 panneaux de transformation, historique, galerie, paramètres, suppression des données).
- Client web Safari : discussion + Studio IA + capture partagée.
- CI GitHub Actions (backend, RSCore, build iOS non signé).
