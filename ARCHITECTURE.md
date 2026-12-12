# Architecture

```
                         ┌──────────────── iPhone (app SwiftUI) ─────────────────────────────┐
  « Rends ma peau  ──►   │ Chat ─► CommandInterpreter ─► [EditCommand] ─► TransformationSession │
   plus foncée »         │        (Apple FM @Generable          (état par couches + undo,      │
  ou contrôles tactiles  │         ou règles FR/EN)              persisté sur l'appareil)      │
                         │                                              │ AppearanceState      │
                         │                    ┌─────────────────────────┴───────────┐          │
                         │                    ▼                                     ▼          │
                         │      LocalRenderPlan.make()                 PromptComposer.prompt() │
                         │                    │                                     │          │
   MODE DIRECT (local)   │  CameraEngine ─► DetectionEngine ─► LocalRenderer ─► MetalPreview   │
                         │  AVFoundation    Vision + MediaPipe   Core Image +     (+ MediaRecorder│
                         │  1280×720 30 ips  (seulement ce que    noyaux Metal     avec mention IA)│
                         │                   le plan demande)                                  │
   MODE STUDIO IA        │  DecartRealtimeEngine (WebRTC/LiveKit) ◄── prompt ── ◄──────────────┘│
   (cloud, explicite)    │        ▲ jeton éphémère                                             │
                         └────────┼────────────────────────────────────────────────────────────┘
                                  │ HTTPS + code d'accès
                         ┌────────┴──────────┐        ┌───────────────────────┐
                         │ Backend FastAPI   │ ─────► │ Decart API (clé       │
                         │ /v1/realtime/token│        │ permanente côté       │
                         │ /v1/plan, /web    │        │ serveur uniquement)   │
                         └───────────────────┘        └───────────────────────┘
```

## Modules

| Module | Dossier | Rôle | Testé où |
|---|---|---|---|
| **RSCore** (Swift package, Foundation seul) | `ios/Packages/RSCore` | Lexique, analyseur FR/EN, `EditCommand`, `AppearanceState`, `TransformationSession` (undo/reset), `PromptComposer`, `LocalRenderPlan`, filtre One Euro, descriptions FR | `swift test` (Mac ou Linux) — **non exécuté ici** (pas de toolchain Swift) |
| Moteur caméra | `ios/RealityShift/Camera` | AVCaptureSession, buffers portrait BGRA, miroir selfie, pas de file d'attente (latence) | Sur iPhone |
| Moteur de détection | `ios/RealityShift/Detection` | Vision (visage, mains, personne), MediaPipe multiclasse, masque d'objet tenu, lissage temporel (One Euro + moyenne exponentielle des masques) | Sur iPhone |
| Moteur de rendu | `ios/RealityShift/Rendering` | `LocalRenderer` (peau, cheveux, vêtements, maquillage, objet, déformations, lunettes), noyaux Metal, affichage Metal, mesures de performance | Sur iPhone |
| Moteur génératif | `ios/RealityShift/Generative` | Protocole `GenerativeEngine`, implémentation Decart, jetons via backend | Sur iPhone + backend |
| Moteur conversationnel | `ios/RealityShift/Chat` | `HybridInterpreter` : règles d'abord, Apple Foundation Models si la phrase n'est pas entièrement comprise | Règles : tests ; LLM : sur iPhone |
| Capture | `ios/RealityShift/Capture` | Photo/vidéo des images **rendues**, mention « Modifié par IA » incrustée, galerie locale, Photos sur demande | Sur iPhone |
| Paramètres / sessions | `ios/RealityShift/Settings`, `App/AppModel.swift` | Réglages, Keychain (code d'accès), suppression des données, persistance de session | Sur iPhone |
| Interface | `ios/RealityShift/UI` | Caméra plein écran, chat, panneaux Physique / Visage & cheveux / Vêtements / Objets & mains, galerie, historique, paramètres | Sur iPhone |
| Backend | `backend/` | Jetons éphémères Decart, analyse de commandes pour le web, sert le client web | `pytest` (43 tests, verts) |
| Client web | `web/` | Discussion + Studio IA depuis Safari, capture partagée avec mention IA | Syntaxe vérifiée ; navigateur non testé |
| Données partagées | `shared/` | `lexicon.json` (vocabulaire), `fixtures/commands.json` (cas de test communs Swift/Python) | Les deux suites |

## Décisions clés (et pourquoi)

1. **Une seule représentation des modifications** (`EditCommand` → `AppearanceState`). Chat, boutons, LLM et web produisent les mêmes commandes : on peut combiner, annuler une modification sans toucher aux autres, et rejouer l'état dans n'importe quel moteur de rendu.
2. **Le plan de rendu décide des détecteurs.** Rien ne tourne si rien n'est demandé ; des lunettes n'activent que la détection du visage ; un objet en main active mains + segmentation. C'est le principal levier de fluidité et d'autonomie.
3. **Couleurs « préservant la texture »** : le noyau `rsRecolor` remplace la teinte mais garde l'ombrage relatif de chaque pixel (pores, mèches, plis), en lumière linéaire. Plus naturel qu'un simple filtre teinté.
4. **Hybride explicite plutôt que faux temps réel** : ce que l'iPhone ne sait pas faire en direct (genre, âge, coupe, vêtement remplacé, objet photoréaliste) est envoyé au Studio IA uniquement quand l'utilisateur l'active ; l'app le dit dans le chat et affiche un bandeau rouge pendant l'envoi.
5. **Aucun secret dans l'app** : code d'accès personnel (Keychain) → backend → jeton Decart de 2 min limité au modèle choisi et à 10 min de session.
6. **Lexique partagé + fixtures communes** : l'analyseur Swift est un portage ligne à ligne du Python ; les deux doivent passer les mêmes cas (`shared/fixtures/commands.json`). Un test vérifie que les copies Swift du lexique sont synchronisées.

## Flux d'une image en mode Direct

1. `CameraEngine` livre un `CVPixelBuffer` portrait sur la file `rsai.camera.video` (images en retard jetées).
2. `RenderPipeline` lit le plan courant → `DetectionNeeds`.
3. `DetectionEngine` exécute les requêtes Vision nécessaires en un seul `perform`, puis MediaPipe si besoin ; landmarks lissés (One Euro), masques lissés (EMA CPU sur 256²).
4. `LocalRenderer` compose le graphe Core Image (paresseux) ; `MetalPreviewView` le rend directement dans le drawable.
5. Si l'enregistrement est actif, `MediaRecorder` rend la même image + bandeau IA dans un buffer et l'écrit en H.264.
6. Sous contrainte thermique « serious », la détection tourne une image sur deux.
