# Utiliser Reality Shift depuis Safari sur l'iPhone, en accès privé

La page web est **privée** : sans votre code d'accès, on ne voit qu'un écran de connexion (rien d'autre n'est servi, même les fichiers de l'app). Après connexion, votre iPhone garde une session de 30 jours (cookie sécurisé, HttpOnly, SameSite=Strict). Changer le code déconnecte tous les appareils. 5 essais de code par minute au maximum. Page non indexée par les moteurs de recherche.

## Ce qu'il vous faut
1. (Optionnel) Une clé Decart pour le Studio IA : https://platform.decart.ai (inscriptions parfois fermées). Sans clé, la page fonctionne en effets locaux. La clé reste sur le serveur, jamais dans la page.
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
3. « Activer la caméra », autorisez, puis décrivez une transformation. Cheveux (couleur), teint, couleur du haut et maquillage des lèvres s'appliquent **sur l'iPhone** (effets locaux, rien n'est envoyé). Le premier chargement télécharge ~35 Mo (moteur + modèles), ensuite c'est en cache.
4. Genre, âge, coupe, objets en main… demandent « Démarrer le Studio IA » (clé Decart nécessaire).

## À savoir
- Offre gratuite Render : le serveur s'endort après 15 min d'inactivité, le premier chargement prend alors ~1 min.
- Coût Decart ≈ 1,20 $/min de Studio IA ; chaque session est coupée au bout de 10 min (`RSAI_MAX_SESSION_S`).
- Effets locaux web = sous-ensemble du mode Direct de l'app native (pas encore : objet tenu, traits du visage, lunettes, blush). Le temps de calcul par image s'affiche en haut (« Local · N ms ») : c'est une mesure sur votre appareil, pas une promesse. **Jamais testé sur un vrai iPhone à ce jour** ; testé seulement dans Chrome sans GPU (caméra factice).
