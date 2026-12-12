# Audit technologique — Reality Shift AI

Date de l'audit : 12 décembre 2026. Sources consultées en ligne ce jour (liste en bas).
Les chiffres de performance cités viennent des éditeurs ou des articles ; **aucun n'a été mesuré par nous sur iPhone** (pas d'appareil dans l'environnement de développement). Les mesures réelles se font avec le HUD de l'app (voir STATUS.md).

## 1. Le constat qui structure tout le projet

Deux familles de transformations n'ont pas du tout le même coût :

| Famille | Exemples | Faisable en direct sur iPhone ? |
|---|---|---|
| **Édition guidée par la géométrie** | carnation, couleur des cheveux et des vêtements, maquillage, lunettes, légères déformations du visage, recoloration d'un objet tenu | **Oui** : segmentation + repères (visage, mains) + shaders GPU. Quelques ms par image. |
| **Génération photoréaliste** | changer de genre ou d'âge, cheveux longs bouclés sur quelqu'un aux cheveux courts, costume à la place d'un tee-shirt, verre de cola photoréaliste à la place d'un téléphone avec ombres et perspective | **Non en temps réel sur l'appareil en 2026.** Les meilleurs modèles mobiles publiés (Mobile-VTON, EdgeTAM…) tournent à quelques images/s ou font de l'image fixe. En direct, il faut un GPU serveur. |

D'où l'architecture **hybride** retenue : un moteur local temps réel (privé, gratuit, hors-ligne) + un « Studio IA » génératif dans le cloud, activé explicitement, signalé à l'écran.

## 2. Tableau comparatif

Légende temps réel : ✅ ≥ 25 ips sur iPhone récent (annoncé), 🟡 interactif (5–20 ips), ❌ non temps réel.

| Solution | Ce qu'elle fait vraiment | Perf / temps réel | iOS | Licence / coût | Limites | Décision |
|---|---|---|---|---|---|---|
| **AVFoundation** | Capture caméra, formats, rotation, enregistrement (AVAssetWriter) | ✅ | Natif | Gratuit | — | **Retenu** (moteur caméra) |
| **Apple Vision** (classique) | Repères du visage (~76 pts), squelette des mains 21 pts, pose du corps, **segmentation de personne** (masque unique) | ✅ (ANE) | Natif iOS 14+ | Gratuit | Pas de classes cheveux/peau/vêtements en vidéo ; masque personne seulement | **Retenu** (visage, mains, masque personne) |
| **Vision iOS 27 – tap-to-segment** (`GenerateIterativeSegmentationRequest`, WWDC26 #237) | Segmente un objet à partir d'un point, d'une boîte, d'un lasso | Non communiqué (probablement 🟡) | iOS 27 | Gratuit | Nouveau, coût inconnu, API non vérifiée par compilation | **Option** derrière le drapeau `RSAI_IOS27_SEGMENTATION` pour les objets tenus |
| **AVFoundation semantic mattes** (cheveux, peau, dents, lunettes) | Mattes très précis | ❌ (photo uniquement, pas le flux vidéo) | Natif | Gratuit | Capture photo seulement | Écarté pour le direct |
| **MediaPipe Tasks Vision** (Google) | Face Landmarker 478 pts + 52 blendshapes, Hand Landmarker, Holistic, **Image Segmenter « selfie multiclass »** : fond, cheveux, peau du corps, peau du visage, vêtements, autres | ✅ (modèle 256×256, GPU) | SwiftPM `MediaPipeTasksVision`, mode live/vidéo | Apache-2.0, gratuit | Masque basse résolution (256²) → bords à adoucir | **Retenu** (segmentation multiclasse : c'est ce qui rend possibles peau/cheveux/vêtements en local) |
| **ARKit Face Tracking / RealityKit** | Maillage 3D du visage (TrueDepth), ancrage d'objets 3D | ✅ | Natif, caméra avant TrueDepth | Gratuit | Prend la caméra en exclusivité (incompatible avec notre pipeline AVFoundation), pas de corps/vêtements | Reporté (accessoires 3D, phase ultérieure) |
| **Core ML / Core AI (iOS 27)** | Exécution de modèles sur CPU/GPU/ANE ; Core AI est le successeur annoncé de Core ML pour les réseaux neuronaux | dépend du modèle | Natif | Gratuit | Core AI réservé aux OS de dernière génération | Retenu comme cible pour les futurs modèles embarqués (inpainting, matting) |
| **Metal / Core Image** | Shaders GPU, composition, déformations | ✅ | Natif | Gratuit | — | **Retenu** (moteur de rendu, noyaux `RSKernels.ci.metal`) |
| **SAM 2 / EdgeSAM / EdgeTAM** | Segmentation et suivi d'objets « n'importe quoi » | EdgeTAM ≈ **16 ips sur iPhone 15 Pro Max** (article) 🟡 | Conversion Core ML nécessaire | Code Apache-2.0 (SAM 2) ; licence EdgeTAM à vérifier | Pas 30 ips ; conversion et mémoire à valider | Roadmap (suivi d'objet tenu plus robuste) |
| **Inpainting mobile** (MI-GAN, LaMa Core ML, RETHINED) | Effacer un objet et reconstruire le fond | MI-GAN conçu pour mobile 🟡 ; LaMa ❌ en direct | Modèles Core ML/MLX existants | MI-GAN MIT ; LaMa Apache-2.0 | Image par image, scintillement en vidéo | Roadmap ; en attendant, **remplissage par convolution normalisée** (shader, temps réel, qualité moyenne) |
| **Virtual try-on** (Mobile-VTON CVPR 2026, OOTDiffusion, IDM-VTON…) | Essayage photoréaliste d'un vêtement | Mobile-VTON : image fixe sur mobile, pas de chiffres de latence publiés ❌ | Recherche | Licences variables, souvent non commerciales | Pas de vidéo temps réel | Écarté pour le direct ; le Studio IA couvre le cas |
| **Face reenactment / face swap vidéo** (LivePortrait, modèles 2026) | Animer ou remplacer une identité | GPU serveur ; versions temps réel en recherche | Non | Souvent non commercial | Risques d'usurpation ; hors périmètre (on transforme **son propre** visage) | Écarté |
| **Decart Lucy (temps réel)** | Vidéo → vidéo en direct pilotée par texte (+ image de référence), WebRTC/LiveKit, 1280×720 à 30 ips côté serveur ; modèles `lucy-2.5`, `lucy-2.6`, `lucy-vton-3.6`, `lucy-restyle-2` | Latence annoncée < 100 ms (non mesurée par nous) ✅ côté serveur | **SDK Swift officiel** (MIT, iOS 17+), SDK JS (Safari) | **0,02 $/s ≈ 1,20 $/min** (Lucy 2.5/2.6/VTON), 0,60 $/min (Restyle 2) ; mode « fast » ×2 | Vidéo envoyée au cloud ; coût à la minute ; dépend du réseau ; qualité d'identité à évaluer sur vous | **Retenu** pour le Studio IA (seule offre trouvée qui fait du vidéo-à-vidéo photoréaliste *en direct* avec SDK iOS et jetons éphémères) |
| **Banuba / DeepAR / Snap Camera Kit** | SDK AR commerciaux : filtres, beauté, essayage d'accessoires 3D | ✅ | SDK iOS | Licences payantes sur devis (Banuba, DeepAR), Camera Kit lié à l'écosystème Snap | Effets prédéfinis/créés dans leurs outils : pas de transformation libre par texte | Écarté (ne répond pas au « pilotage par la discussion »), alternative si besoin d'accessoires 3D clés en main |
| **Apple Foundation Models** (iOS 26+) | LLM sur l'appareil, **génération guidée `@Generable`**, appel d'outils ; Private Cloud Compute en option | Rapide pour de courtes réponses | iOS 26+, appareils Apple Intelligence (iPhone 15 Pro et suivants) | Gratuit, sans clé | Pas sur les anciens iPhone ; contexte limité | **Retenu** (compréhension des phrases complexes), avec **analyseur à règles FR/EN** en secours |
| **Claude / ChatGPT (API)** | LLM serveur | — | HTTP | Payant au token, clé serveur | Réseau requis ; inutile pour des commandes courtes | Option future via le backend (pas nécessaire au MVP) |

## 3. Intégration avec Claude et ChatGPT sur iPhone

- **Accès caméra entre apps** : iOS interdit à une app d'utiliser la caméra d'une autre app ou en arrière-plan. Ni Claude ni ChatGPT ne peuvent piloter un flux caméra temps réel tiers. → **App autonome avec sa propre discussion** (c'est ce qui est développé).
- **ChatGPT Apps SDK** (widgets MCP) : en juillet–octobre 2026, des développeurs signalent que la caméra n'est pas déléguée aux iframes des widgets (« camera is not allowed in this document »), sans correctif annoncé. Inutilisable pour du direct.
- **Partage du résultat** : la feuille de partage iOS (ShareLink) envoie photo/vidéo à l'app ChatGPT ou Claude comme pièce jointe. **Implémenté** (galerie → Partager), avec la mention « Modifié par IA » incrustée.
- **Piloter depuis une conversation Claude** (piste) : un serveur MCP distant branché comme connecteur Claude pourrait relayer des instructions texte vers une session Reality Shift ouverte (backend → app par WebSocket). Faisable techniquement, non développé, à valider (support des connecteurs personnalisés sur l'app mobile Claude à vérifier).
- **Web mobile** : un client Safari (`web/`) donne la discussion + le Studio IA sans installer d'app (utile tant que l'app n'est pas signée). Le moteur local natif n'existe pas dans le navigateur.

## 4. Choix finaux

1. **Local temps réel** : AVFoundation → Vision (visage, mains, personne) + MediaPipe multiclasse → plan de rendu → Core Image + noyaux Metal → affichage Metal. Seuls les détecteurs utiles au plan en cours tournent.
2. **Studio IA** : Decart Lucy via SDK Swift (WebRTC), jeton éphémère délivré par notre backend (la clé permanente reste sur le serveur), prompt anglais composé à partir de l'état de session et mis à jour sans reconnexion.
3. **Discussion** : analyseur à règles FR/EN déterministe (lexique partagé, testé) + Apple Foundation Models en génération guidée quand disponible.
4. **Mémoire de session** : état par couches indépendantes + pile d'annulation, persisté sur l'appareil.

## Sources

- Apple, WWDC26 session 237 (tap-to-segment, `GenerateIterativeSegmentationRequest`) : https://developer.apple.com/videos/play/wwdc2026/237
- Apple, Foundation Models documentation : https://developer.apple.com/documentation/foundationmodels
- InfoQ, « Apple Core AI » (juin 2026) : https://infoq.com/news/2026/06/apple-core-ai-wwdc
- Google, MediaPipe Holistic Landmarker iOS : https://developers.google.com/edge/mediapipe/solutions/vision/holistic_landmarker/ios
- Google, MediaPipe Hand Landmarker iOS : https://developers.google.com/edge/mediapipe/solutions/vision/hand_landmarker/ios
- Google, MediaPipe Face Landmarker iOS : https://developers.google.com/edge/mediapipe/solutions/vision/face_landmarker/ios
- EdgeTAM (≈16 ips iPhone 15 Pro Max) : https://arxiv.org/html/2501.07256v1
- EdgeSAM : https://arxiv.org/pdf/2312.06660
- MI-GAN (ICCV 2023) : https://openaccess.thecvf.com/content/ICCV2023/papers/Sargsyan_MI-GAN_A_Simple_Baseline_for_Image_Inpainting_on_Mobile_Devices_ICCV_2023_paper.pdf
- LaMa Core ML : https://huggingface.co/mlboydaisuke/LaMa-CoreML
- RETHINED (inpainting temps réel embarqué) : https://arxiv.org/pdf/2503.14757
- Mobile-VTON (CVPR 2026) : https://zhenchenwan.github.io/Mobile-VTON/
- Face swap vidéo temps réel (recherche 2026) : https://arxiv.org/pdf/2610.26681
- Decart, Mirage / Lucy : https://decart.ai/mirage-lsd ; tarifs : https://docs.platform.decart.ai/getting-started/pricing ; jetons client : https://docs.platform.decart.ai/getting-started/client-tokens ; SDK Swift : https://docs.platform.decart.ai/sdks/swift-realtime ; dépôt : https://github.com/DecartAI/decart-ios
- Banuba, comparatifs et tarifs : https://www.banuba.com/blog/best-face-filters-sdks-comparison ; https://banuba.com/faq/banuba-sdk-pricing
- OpenAI community, caméra dans les widgets Apps SDK : https://community.openai.com/t/camera-never-delegated-to-widget-iframe-sandbox-permissions-only-lists-microphone-no-prompt-notallowederror-regression-worked-1-week-ago/1387733
- Échelle de carnation Monk (Google, CC BY 4.0) utilisée pour les teintes de peau : https://skintone.google/
