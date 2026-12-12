# Utiliser Reality Shift depuis Safari sur l'iPhone, en accès privé

La page web est **privée** : sans votre code d'accès, on ne voit qu'un écran de connexion (rien d'autre n'est servi, même les fichiers de l'app). Après connexion, votre iPhone garde une session de 30 jours (cookie sécurisé, HttpOnly, SameSite=Strict). Changer le code déconnecte tous les appareils. 5 essais de code par minute au maximum. Page non indexée par les moteurs de recherche.

## Ce qu'il vous faut
1. Une clé Decart : créez un compte sur https://platform.decart.ai, puis une clé API (`dct_...`). Elle reste sur le serveur, jamais dans la page.
2. Un compte Render (gratuit) : https://render.com, connecté à votre GitHub.
3. Une phrase secrète longue pour `RSAI_ACCESS_CODE` (ex. 5 mots au hasard).

## Déploiement (une fois, environ 10 minutes, depuis le PC ou l'iPhone)
1. Sur Render : **New → Blueprint**, choisissez le dépôt `reality-shift-ai`. Render lit `render.yaml`.
2. Il demande les deux secrets : collez `DECART_API_KEY` et `RSAI_ACCESS_CODE`. Validez.
3. Attendez « Live ». Render donne une adresse `https://reality-shift-xxxx.onrender.com`.
4. Vérifiez `https://…/health` : `decartConfigured` et `accessCodeConfigured` doivent valoir `true`.

## Sur l'iPhone
1. Ouvrez l'adresse dans **Safari**, entrez votre code.
2. Partager → **Sur l'écran d'accueil** : l'icône s'ouvre comme une app.
3. « Activer la caméra » → autorisez → décrivez une transformation → « Démarrer le Studio IA ».

## À savoir
- Offre gratuite Render : le serveur s'endort après 15 min d'inactivité, le premier chargement prend alors ~1 min.
- Coût Decart ≈ 1,20 $/min de Studio IA ; chaque session est coupée au bout de 10 min (`RSAI_MAX_SESSION_S`).
- Le mode « Direct » (transformations sur l'iPhone sans cloud) n'existe que dans l'app native.
