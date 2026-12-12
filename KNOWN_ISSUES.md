# Problèmes connus

1. **Code iOS jamais compilé** : erreurs de compilation probables au premier build (API tierces non vérifiées, détails Swift). Voir TODO « Bloquant ».
2. **Objet remplacé en mode Direct = incrustation 2D (emoji)** : pas de perspective ni d'ombre ; le rendu photoréaliste passe par le Studio IA. Assumé, affiché dans l'interface.
3. **Suppression d'objet en mode Direct** : remplissage par diffusion des couleurs voisines, flou visible sur fond texturé.
4. **Masque d'objet tenu heuristique** : peut inclure une partie de la manche ou du fond, ou rater un objet de couleur peau. Amélioration prévue (EdgeTAM / Vision iOS 27).
5. **Une seule couleur de vêtement en local** : le modèle MediaPipe n'a qu'une classe « vêtements » (haut et bas confondus).
6. **Déformations du visage basiques** : radiales, peuvent onduler les zones voisines à forte intensité.
7. **Capture du flux Studio IA** : dépend d'une conversion de trame LiveKit non vérifiée ; enregistrement vidéo Studio non implémenté.
8. **Analyseur à règles** : vocabulaire fini ; les qualificatifs non traduits (ex. « uniforme de pompier ») partent en français dans le prompt génératif. Apple Intelligence corrige cela sur les iPhone compatibles.
9. **Teintes Monk mesurées en lumière linéaire** : l'estimation de la carnation actuelle (mode relatif) dépend de l'exposition ; à calibrer sur appareil.

## Page web (effets locaux)
- Jamais testée sur iPhone / Safari réel. Vérifiée seulement dans Chrome headless sans GPU avec une caméra factice (le pipeline tourne et recolore, mais le temps mesuré là, ~400–1000 ms/image en rendu logiciel, ne dit rien de l'iPhone).
- Lecture du masque GPU → CPU à chaque image (`getAsUint8Array`) : coût de synchronisation possible sur Safari. Piste : garder le masque en texture WebGL.
- Une seule classe « vêtements » : la couleur demandée pour le haut s'applique à tous les vêtements visibles.
- Le teint s'applique aussi au visage et au corps ensemble (classes 2 et 3 fusionnées).
