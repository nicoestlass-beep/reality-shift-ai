# Compilation et installation sur iPhone

## Ce qu'il faut savoir d'abord

- **Une app iOS native ne peut être compilée que sur un Mac avec Xcode** (règle d'Apple). Depuis un PC Windows, il y a trois options, de la plus simple à la plus économique :
  1. **Emprunter ou louer un Mac** (Mac mini d'occasion, ou Mac dans le cloud type MacinCloud / AWS EC2 Mac) et suivre la procédure A.
  2. **Compiler dans le cloud et installer via TestFlight** (procédure B) : nécessite un compte Apple Developer (99 $/an) et un dépôt GitHub. Aucun Mac physique.
  3. **Utiliser tout de suite le client web** dans Safari sur l'iPhone (procédure C) : discussion + Studio IA, sans le moteur local.
- Sans compte développeur payant, Xcode peut quand même installer l'app sur **votre** iPhone avec un Apple ID gratuit, mais elle expire au bout de 7 jours.
- Le code de cette version n'a jamais été compilé (voir STATUS.md). Attendez-vous à quelques erreurs de compilation à corriger au premier build ; elles seront traitées dans la session suivante si vous transmettez le journal d'erreurs.

## Prérequis

| Élément | Version |
|---|---|
| Mac | Apple Silicon recommandé |
| Xcode | 16 minimum (iOS 18 SDK) ; 17+ pour Apple Foundation Models (iOS 26) ; 18+ pour l'option Vision iOS 27 |
| iPhone | iOS 17 minimum ; iPhone 12 ou plus récent conseillé ; Apple Intelligence (iPhone 15 Pro et suivants) pour la compréhension avancée des phrases |
| Outils | Homebrew, `brew install xcodegen` |

## A. Build local sur Mac

```bash
git clone <votre dépôt> reality-shift-ai   # ou copiez le dossier du projet
cd reality-shift-ai
./scripts/download_models.sh             # modèle MediaPipe (16 Mo) → ios/RealityShift/Resources/Models
cd ios
xcodegen generate                        # crée RealityShift.xcodeproj à partir de project.yml
open RealityShift.xcodeproj
```

Dans Xcode :
1. Cible **RealityShift** → *Signing & Capabilities* → choisissez votre *Team* (Apple ID). Changez le *Bundle Identifier* si Xcode le demande (ex. `com.votrenom.realityshift`).
2. Branchez l'iPhone en USB, acceptez « Faire confiance », activez le **Mode développeur** sur l'iPhone (Réglages → Confidentialité et sécurité → Mode développeur).
3. Sélectionnez l'iPhone comme destination, puis **Product → Run** (⌘R).
4. Au premier lancement : Réglages iPhone → Général → VPN et gestion de l'appareil → faites confiance au certificat développeur.

Tests :
```bash
cd ios/Packages/RSCore && swift test                   # noyau (aussi possible sous Linux)
xcodebuild test -project ios/RealityShift.xcodeproj -scheme RealityShift -destination 'platform=iOS Simulator,name=iPhone 16'
```

Si la résolution SwiftPM de MediaPipe échoue : retirez le paquet `MediaPipeTasksVision` de `project.yml`, régénérez. L'app compile et fonctionne en mode Vision seul (pas de recoloration peau/cheveux/vêtements). Même principe pour `DecartSDK`/`LiveKit` (le Studio IA affiche alors « SDK non intégré »).

Option iOS 27 : ajoutez `RSAI_IOS27_SEGMENTATION` à `SWIFT_ACTIVE_COMPILATION_CONDITIONS` dans `project.yml` pour la segmentation d'objet par Vision.

## B. Sans Mac : build cloud + TestFlight

1. Créez un dépôt GitHub privé et poussez ce dossier (ou connectez GitHub à Claude pour que je le fasse : https://claude.ai/connect-github).
2. Le workflow `.github/workflows/ci.yml` compile déjà le projet sur un runner macOS (sans signature) et lance les tests : c'est la première vérification de compilation réelle.
3. Pour installer sur l'iPhone : compte Apple Developer, puis un service de build signé (Xcode Cloud, Codemagic ou fastlane sur GitHub Actions) qui publie sur **TestFlight**. Vous installez ensuite l'app TestFlight sur l'iPhone. Les étapes de signature (certificat, profil, clé API App Store Connect) seront ajoutées au workflow dès que vous aurez le compte.

## C. Client web (immédiat, depuis l'iPhone)

Le client web a besoin du backend en **HTTPS** (Safari n'ouvre la caméra qu'en HTTPS).

## Déployer le backend

Variables (voir `backend/.env.example`) : `DECART_API_KEY` (clé créée sur platform.decart.ai, **jamais dans l'app**), `RSAI_ACCESS_CODE` (une phrase longue que vous saisirez dans l'app et la page web).

Option 1, Docker sur n'importe quel hébergeur HTTPS (Render, Fly.io, Railway, Cloud Run…) :
```bash
docker build -f backend/Dockerfile -t rsai-backend .
docker run -p 8080:8080 -e DECART_API_KEY=dct_... -e RSAI_ACCESS_CODE='...' rsai-backend
```
Option 2, sur votre PC Windows pour essayer (Python 3.11+) :
```powershell
cd backend
py -m venv .venv; .venv\Scripts\activate
pip install -r requirements.txt
$env:DECART_API_KEY="dct_..."; $env:RSAI_ACCESS_CODE="votre phrase"
uvicorn rsai_backend.app:app --host 0.0.0.0 --port 8080
```
puis exposez-le en HTTPS avec un tunnel (ex. `cloudflared tunnel --url http://localhost:8080`) et ouvrez l'URL https affichée dans Safari sur l'iPhone. « Ajouter à l'écran d'accueil » donne une icône comme une app.

Dans l'app iOS : Paramètres → adresse du serveur (https://…) + code d'accès → menu « Direct » en haut → **Studio IA**.

Vérification : `GET /health` doit répondre `decartConfigured: true` et `accessCodeConfigured: true`.

## Coûts à prévoir

- Mode Direct : gratuit.
- Studio IA : facturé par Decart à la seconde (≈ 1,20 $/min avec Lucy 2.5 en décembre 2026). Le backend limite chaque session à 10 minutes (`RSAI_MAX_SESSION_S`).
