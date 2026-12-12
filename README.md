# Reality Shift AI

Studio de transformation visuelle pour iPhone : vous filmez, vous écrivez « Rends ma peau plus foncée, cheveux roux et lunettes de soleil » ou « Remplace le téléphone que je tiens par un verre de cola », et la vidéo se transforme.

## Comment ça marche, en deux modes

| | **Direct** (sur l'iPhone) | **Studio IA** (cloud, activé par vous) |
|---|---|---|
| Ce qui est transformé | carnation, couleur des cheveux et des vêtements, maquillage, traits du visage (léger), lunettes, objet tenu (recoloré, effacé, ou remplacé par une incrustation 2D) | tout ce qui demande de **générer** : genre, âge, coupe et texture des cheveux, barbe, silhouette, vêtements remplacés, objet remplacé de façon photoréaliste |
| Où | 100 % sur l'iPhone, hors-ligne | vidéo envoyée chiffrée à Decart (Lucy), rendue sur GPU serveur |
| Coût | gratuit | ≈ 1,20 $/min (fournisseur) |
| Confidentialité | aucune image ne sort | bandeau rouge visible pendant l'envoi, avertissement avant la 1re utilisation |

Le chat comprend le français et l'anglais (analyseur local + Apple Intelligence sur les iPhone compatibles), garde la mémoire de la session, sait annuler la dernière modification ou revenir à l'apparence initiale, et modifie un élément sans toucher aux autres. Toutes les captures portent la mention « Modifié par IA ».

## État

Voir **[STATUS.md](STATUS.md)** : ce qui est testé, ce qui est écrit mais pas encore compilé sur un Mac, ce qui reste à faire. Version 0.1.0, première session : le code iOS n'a pas encore été compilé (pas de Mac dans l'environnement de développement).

## Démarrer

- Compiler et installer sur iPhone : **[docs/BUILD_AND_DEPLOY.md](docs/BUILD_AND_DEPLOY.md)**
- Audit des technologies et sources : **[docs/TECH_AUDIT.md](docs/TECH_AUDIT.md)**
- Architecture : **[ARCHITECTURE.md](ARCHITECTURE.md)**
- Confidentialité : **[docs/PRIVACY.md](docs/PRIVACY.md)**
- Suite du travail : [ROADMAP.md](ROADMAP.md), [TODO.md](TODO.md), [KNOWN_ISSUES.md](KNOWN_ISSUES.md), [CHANGELOG.md](CHANGELOG.md)

## Arborescence

```
ios/                      app SwiftUI (XcodeGen : project.yml)
  Packages/RSCore/        noyau Swift testable (commandes, session, prompts, plan de rendu)
  RealityShift/           caméra, détection, rendu, génératif, chat, capture, UI
backend/                  FastAPI : jetons éphémères, analyse des commandes, client web
web/                      client Safari (discussion + Studio IA)
shared/                   lexique et cas de test communs Swift/Python
scripts/                  téléchargement des modèles, synchronisation du lexique
docs/                     audit, build/déploiement, confidentialité
```

## Usage responsable

L'app est conçue pour transformer **votre propre apparence**. Les sorties sont marquées « Modifié par IA ». Ne l'utilisez pas pour vous faire passer pour une autre personne réelle.
