# Confidentialité et sécurité

| Exigence | Mise en œuvre |
|---|---|
| Autorisations | Caméra demandée au premier lancement (texte explicatif dans Info.plist). Photos en « ajout seulement », demandée uniquement quand vous appuyez sur « Photos ». Micro non utilisé. |
| Pas d'enregistrement sans action | Les images ne sont écrites que sur appui Capture/Enregistrer. Galerie dans le bac à sable de l'app. |
| Pas de transmission inutile | Mode Direct : aucune image ne quitte l'iPhone. Le backend ne reçoit jamais d'image (seulement du texte de commande pour le client web). |
| Traitement distant signalé | Écran d'avertissement avant la 1re session Studio IA + bandeau rouge « Vidéo envoyée au cloud » tant que le flux est actif. Caméra et flux coupés quand l'app passe en arrière-plan. |
| Chiffrement | HTTPS (ATS par défaut d'iOS) vers le backend ; WebRTC chiffré (DTLS-SRTP) vers le fournisseur. Session sauvegardée avec `completeFileProtection`. |
| Clés secrètes | Aucune dans l'app ni dans la page web. La clé Decart reste sur le serveur ; l'app obtient un jeton de 120 s limité à un modèle et à 10 min de session. Code d'accès personnel stocké dans le Keychain (`ThisDeviceOnly`). |
| Sécurisation de l'API | Code d'accès comparé en temps constant, limite de 6 jetons/min par IP, liste blanche de modèles, erreurs du fournisseur jamais renvoyées telles quelles. |
| Suppression des données | Paramètres → « Supprimer toutes mes données » : galerie, historique, réglages, code d'accès. |
| Transparence des sorties | Mention « Modifié par IA · Reality Shift » incrustée dans chaque photo et vidéo, et texte joint au partage. |

À faire avant une diffusion publique : politique de confidentialité, déclaration « App Privacy » sur l'App Store (données vidéo transmises à un sous-traitant en mode Studio IA), vérification des conditions d'utilisation de Decart, authentification par compte plutôt que code partagé.
