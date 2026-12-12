# Audit du moteur de transformation (12/12/2026)

Écrit après le test du propriétaire sur iPhone (capture : cheveux recouverts d'un bleu uniforme, halo autour de la tête, rendu non photoréaliste). Cet audit ne défend pas l'existant. Il dit ce qui marche, ce qui est simulé, et ce qu'il faut pour un rendu professionnel.

## 1. Ce qui fonctionne réellement (vérifié)
| Élément | Preuve |
|---|---|
| Compréhension des commandes FR/EN (« cheveux bleus », « remplace le téléphone par un verre de Coca »…) | 27 cas partagés, 50 tests Python + 8 tests Swift identiques (CI) |
| Mémoire de session, annuler, retour à l'initial | tests automatiques |
| Traduction de l'état en consigne (prompt) pour un moteur génératif | test d'égalité Python = Swift |
| Page web privée (code, cookie signé, HTTPS) | tests + déployée par le propriétaire sur Render |
| Segmentation cheveux / peau / vêtements dans Safari iPhone | **mesurée sur l'iPhone du propriétaire : 57 ms par image** (capture du 12/12 15:24) |
| App iOS | compile et passe ses tests sur simulateur (CI macos-26) ; jamais lancée sur iPhone |

## 2. Ce qui est simplement simulé ou n'est qu'un effet graphique
Tout le « mode local » (web et iOS) est du **traitement d'image classique**, pas de l'IA générative :
- **Couleur des cheveux / teint / couleur du haut** : on colorie une zone détourée par un masque de segmentation 256×256, en gardant la luminosité. Résultat : aplat de couleur, contours grossiers (masque basse résolution agrandi + flou), halo quand la tête bouge (lissage temporel), aucun reflet ni mèche réaliste. **C'est un filtre, il ne doit pas être présenté comme une transformation IA.**
- **Maquillage** : polygone des lèvres teinté. Effet graphique.
- **Traits du visage** (iOS) : déformations radiales (`CIBumpDistortion`). Effet graphique, déforme aussi le fond.
- **Lunettes** (iOS) : dessin 2D posé sur les yeux. Effet graphique.
- **Objet tenu** (iOS) : masque heuristique ; « remplacer » = un emoji collé dans la main ; « supprimer » = flou de remplissage. Simulation grossière, sans doigts, perspective, ni ombres.
- **Genre, âge, coupe, barbe, silhouette, vêtement remplacé** : impossibles en local, le code le dit.

## 3. Limites structurelles du moteur actuel
1. Un masque + une couleur ne peut pas créer de **géométrie** (cheveux longs, bouclés), de **matière** (tissu d'un pull), ni d'**éclairage** cohérent. Aucun réglage ne corrigera ça.
2. La qualité « photoréaliste qui suit les mouvements » demande un **modèle génératif vidéo temps réel** (diffusion vidéo causale) qui redessine chaque image en restant cohérent d'une image à l'autre. Ces modèles font 10 à 130 milliards de paramètres : **ils ne tournent pas sur un iPhone** en 2026. Ils tournent sur un GPU de serveur (RTX 5090, RTX PRO 6000, B200).
3. Le seul moteur génératif branché (Decart Lucy) est **en train de disparaître** : inscriptions fermées le 12/12 (constat du propriétaire), achats de crédits suspendus depuis fin novembre (accord Amazon/Decart du 23/11), et fal.ai retire Lucy 2.5/2.6 le 27/12/2026.
4. Le « Studio IA » était un écran séparé : contraire à l'exigence « visible directement dans la caméra ».

## 4. Technologies nécessaires pour un résultat professionnel (état de l'art déc. 2026)
| Moteur | Ce qu'il fait | Matériel | Licence / accès | Verdict |
|---|---|---|---|---|
| **JoyAI-Video-Edit** (JD, 16 B) | Édition vidéo temps réel d'un flux caméra par instruction texte ou image de référence : vêtements, cheveux, ajout/suppression/remplacement d'objets, accessoires | 1× RTX 5090 : 840×480 à 24 i/s ; RTX PRO 6000 : 720p à 16 i/s | Apache 2.0, poids publics, serveur WebSocket fourni, démo publique | **Retenu** : seul moteur ouvert, utilisable maintenant, sur un seul GPU louable |
| Vidu S3 Editing (Shengshu) | Édition de flux en 1080p, texte + référence | plusieurs GPU (125 B MoE / 12,8 B mini) | licence communautaire restrictive (autorisation écrite requise aux États-Unis) | trop lourd et licence incertaine ; à surveiller |
| SANA-Streaming (NVIDIA) | Édition vidéo en flux 1280×704, 24 i/s sur RTX 5090, entraîné sur tenues, coiffures, accessoires | 1× RTX 5090 | poids/licence non confirmés | à surveiller |
| Decart Lucy (API) | Édition temps réel par prompt | cloud Decart | fermé aux nouveaux comptes, retiré de fal le 27/12 | abandonné |
| Filtres locaux (actuels) | Recoloration par masque | iPhone | — | rétrogradés en « filtre couleur », plus jamais appelés IA |

Coût de location d'un RTX 5090 (RunPod, déc. 2026) : 0,69 $/h (Community Cloud) à 1,39 $/h (Secure Cloud), facturé tant que la machine est allumée. Pour comparaison, Decart coûtait environ 72 $/h de flux.

## 5. Nouvelle architecture décidée
```
iPhone (Safari / app)                     Serveur GPU loué (RTX 5090)
caméra ──JPEG 24 i/s──► passerelle sécurisée ──► JoyAI-Video-Edit (flux causal)
  ▲                       (jeton court signé            │
  └──── image transformée ◄─── par notre backend) ◄──────┘
chat ──► /v1/plan (Render) ──► consigne anglaise (compose_prompt) ──► session JoyAI
```
- L'image transformée **remplace directement l'aperçu caméra** (plus d'écran séparé).
- Le chat garde sa mémoire ; chaque changement relance la consigne du moteur.
- Le serveur GPU n'est jamais ouvert au public : passerelle avec jeton HMAC éphémère émis par notre backend (même principe que les jetons Decart).
- Le filtre couleur local reste seulement comme repli hors-ligne, étiqueté « filtre couleur (pas d'IA) ».

## 6. Ce qui reste à prouver (rien n'est déclaré terminé)
- Qualité réelle sur le visage du propriétaire (cheveux, peau, vêtements, objet tenu avec doigts et ombres) : **à tester d'abord sur la démo publique**, puis sur notre serveur.
- Latence bout en bout iPhone → GPU → iPhone en 5G/Wi-Fi : à mesurer (la page affichera la latence mesurée).
- Stabilité (scintillement, dérive d'identité) sur plusieurs minutes.

## Sources
- JoyAI-Video-Edit : https://github.com/jd-opensource/JoyAI-Video-Edit · https://huggingface.co/jdopensource/JoyAI-Video-Edit · démo : https://huggingface.co/spaces/wxDai/joyai-video-edit
- Vidu S3 : https://arxiv.org/html/2612.05429v1 · https://explainx.ai/blog/vidu-s3-open-weights-real-time-avatar-editing-1080p-vllm-omni-december-2026 · https://cryptobriefing.com/vidu-s3-video-models-usage-restrictions/
- SANA-Streaming : https://arxiv.org/pdf/2605.30409
- StreamDiffusionV2 (contexte) : https://arxiv.org/abs/2511.07399
- Decart / fal : https://fal.ai/changelog · https://ikawn.com/blog/decart-credit-purchases-paused-live-try-on-alternative/ · https://fal.ai/lucy-2.5
- Prix GPU : https://www.runpod.io/gpu/5090
