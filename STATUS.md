# Suivi des fonctionnalités (état réel)

Mis à jour : 12/12/2026 (session 1, après CI macOS).

**Important** : pas de Mac ni d'iPhone ici. Depuis le commit d67d403, l'app iOS **compile** sur la CI GitHub (macos-26, Xcode 26.6, sans signature) et ses tests passent sur simulateur (`** TEST SUCCEEDED **`, run 48983356775). RSCore : 8/8 tests Swift verts sur Linux (parité exacte avec Python). Rien n'a encore été **exécuté sur un iPhone** (caméra, rendu, performances). Tout ce qui est marqué « non testé sur appareil » doit être validé sur votre iPhone (procédure : `docs/BUILD_AND_DEPLOY.md`). Aucune performance temps réel n'est revendiquée : le HUD de l'app affiche les mesures réelles (ips, ms par étape, état thermique).

Légende : ✅ testé automatiquement (ici ou CI) · 🟠 compile, non testé sur appareil · 🔴 non implémenté · ☁️ nécessite le Studio IA (cloud)

## Moteur de commandes et session
| Fonction | État |
|---|---|
| Analyseur FR/EN (exemples du cahier des charges, 27 cas) | ✅ Python (50 tests verts) · ✅ Swift (tests CI Linux) |
| Mémoire de session par couches, annuler, retour à l'initial, annuler un retour à l'initial | ✅ Python · ✅ Swift (CI) |
| Composition du prompt génératif (anglais) | ✅ Python · ✅ Swift (égalité exacte vérifiée en CI) |
| Apple Foundation Models (génération guidée) | 🟠 iOS 26+, appareils Apple Intelligence |
| Persistance de session sur l'appareil, suppression des données | 🟠 |

## Mode Direct (local, sur l'iPhone)
| Fonction | Technique | État |
|---|---|---|
| Caméra avant/arrière 720p 30 ips, portrait, miroir | AVFoundation | 🟠 |
| Détection du visage (repères), mains (21 pts), masque personne | Vision | 🟠 |
| Segmentation cheveux / peau / vêtements / autres | MediaPipe multiclasse (modèle à télécharger) | 🟠 |
| Stabilisation : landmarks (One Euro), masques (EMA) | RSCore + CPU | 🟠 |
| Carnation (10 teintes Monk, relative ou absolue) | noyau Metal `rsRecolor` | 🟠 |
| Couleur des cheveux | idem | 🟠 |
| Couleur des vêtements portés (une seule classe « vêtements ») | idem | 🟠 |
| Maquillage (lèvres, blush, eye-liner) | polygones Vision + Core Graphics | 🟠 |
| Traits du visage (yeux, nez, lèvres, mâchoire, pommettes, largeur) | déformations radiales `CIBumpDistortion` (basique) | 🟠 |
| Lunettes / lunettes de soleil | dessin 2D ancré sur les pupilles, suit l'inclinaison | 🟠 |
| Objet tenu : recolorer | masque heuristique (personne − peau − cheveux − vêtements, près de la prise) | 🟠 |
| Objet tenu : supprimer | remplissage par convolution normalisée (qualité moyenne, pas un vrai inpainting) | 🟠 |
| Objet tenu : remplacer / ajouter | incrustation 2D (emoji) à la prise, doigts recomposés devant | 🟠 (rendu non photoréaliste, assumé) |
| Photo + vidéo des images rendues, mention « Modifié par IA » incrustée | Core Image + AVAssetWriter | 🟠 |
| Galerie locale, partage (ChatGPT, Claude, Messages…), enregistrement dans Photos | ShareLink, PhotoKit add-only | 🟠 |
| Mesures de performance (HUD) et dégradation thermique | `PerformanceMonitor` | 🟠 |
| Genre, âge, longueur/texture des cheveux, barbe, silhouette, vêtement remplacé, accessoires autres que lunettes | — | ☁️ (le chat le signale) |

## Mode Studio IA (cloud)
| Fonction | État |
|---|---|
| Jeton éphémère (backend, code d'accès, liste de modèles, limite de débit, durée de session max) | ✅ backend (tests avec faux fournisseur) · non testé contre l'API Decart réelle (pas de clé) |
| Connexion WebRTC Decart + mise à jour du prompt sans reconnexion | 🟠 (SDK Swift non compilé ici) |
| Bandeau « Vidéo envoyée au cloud », avertissement avant la 1re session | 🟠 |
| Capture photo du flux Studio | 🟠 (dépend d'une API LiveKit non vérifiée) |
| Enregistrement vidéo du flux Studio | 🔴 (TODO) |

## Client web (Safari)
| Fonction | État |
|---|---|
| Discussion (analyse côté serveur), annuler / initial | ✅ endpoint testé · 🟠 page non testée dans Safari |
| Studio IA via SDK JS Decart, jetons à chaque connexion | 🟠 |
| Capture avec mention IA + feuille de partage | 🟠 |
