# Changelog

## 0.1.0 — 2026-12-12
### Ajouté
- Audit technologique sourcé (docs/TECH_AUDIT.md) et architecture hybride local + Studio IA.
- `shared/lexicon.json` et `shared/fixtures/commands.json` : vocabulaire et 27 cas de test communs.
- Backend FastAPI : jetons Decart éphémères (code d'accès, limite de débit, liste de modèles, durée max), `/v1/plan`, service du client web. 43 tests pytest verts.
- RSCore (Swift) : analyseur FR/EN, session avec annulation, composition de prompt, plan de rendu local, filtre One Euro, descriptions FR. Tests XCTest écrits.
- App iOS : caméra AVFoundation, détection Vision + MediaPipe multiclasse, masque d'objet tenu, rendu Core Image + noyaux Metal (carnation, cheveux, vêtements, maquillage, traits, lunettes, objet recoloré/effacé/remplacé), affichage Metal, HUD de performance, photo/vidéo avec mention « Modifié par IA », galerie et partage, Studio IA Decart, chat hybride (règles + Apple Foundation Models), interface SwiftUI (caméra, chat, 4 panneaux de transformation, historique, galerie, paramètres, suppression des données).
- Client web Safari : discussion + Studio IA + capture partagée.
- CI GitHub Actions (backend, RSCore, build iOS non signé).
