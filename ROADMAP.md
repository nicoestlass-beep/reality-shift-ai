# Roadmap

## v0.1 — Fondations (fait, session 1)
Audit, architecture hybride, moteur de commandes FR/EN + session, backend sécurisé, app iOS complète (caméra, détection, rendu local, Studio IA, chat, capture), client web, documentation.

## v0.2 — Premier build réel (prochaine étape, bloquée par un Mac ou un dépôt GitHub)
- Compiler sur macOS (CI GitHub Actions ou Mac), corriger les erreurs.
- Exécuter `swift test` (RSCore) et les tests de l'app.
- Premières mesures sur iPhone (HUD) : ips, ms par étape, échauffement après 5 min. Consigner dans `docs/PERF_LOG.md`.
- Valider la connexion Decart réelle avec une vraie clé (latence, qualité d'identité, coût).

## v0.3 — Qualité du rendu local
- Déformations du visage par maillage (Metal, 478 points MediaPipe Face Landmarker) au lieu des déformations radiales.
- Matting des bords (cheveux) : guided filter sur le masque multiclasse.
- Harmonisation cou/visage/mains de la carnation (mesure séparée par zone).
- Suivi d'objet tenu robuste : EdgeTAM ou SAM 2 converti Core ML / Core AI, ou Vision iOS 27.
- Inpainting neuronal de l'objet supprimé (MI-GAN Core ML) avec cohérence temporelle.

## v0.4 — Objets et accessoires 3D
- Objets de remplacement en 3D (USDZ) orientés par la pose de la main (RealityKit hors écran ou SceneKit → texture), ombres de contact.
- Lunettes / casquettes 3D ancrées sur le maillage du visage.

## v0.5 — Studio IA avancé
- Image de référence (Lucy 2.x) : « habille-moi comme sur cette photo ».
- Enregistrement vidéo du flux Studio, capture fiable.
- Mode hybride en direct : rendu local immédiat pendant la connexion cloud, bascule fluide.
- Piste : connecteur MCP pour piloter une session depuis Claude.

## v1.0 — Produit
- TestFlight, comptes utilisateurs (remplace le code d'accès), quotas, politique de confidentialité, App Store.
