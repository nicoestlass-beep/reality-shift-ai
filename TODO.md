# TODO (ordre de priorité)

## Bloquant
- [x] Premier build macOS (CI GitHub macos-26) : compile, tests simulateur verts.
- [x] `swift test` sur RSCore (8/8, CI Linux).
- [x] Vérifier les API tierces non compilées (corrigées, compilent) : MediaPipe (`ImageSegmenterOptions`, `Mask.uint8Data`, `BaseOptions.delegate`), Decart Swift (`Models.realtime`, `RealtimeModel.lucy2_5`, `RealtimeMediaStream`), LiveKit (`VideoView`, `VideoRenderer`, `VideoFrame.toCVPixelBuffer`).

## Mesures sur iPhone (à faire dès le premier build)
- [ ] Page web : mesurer « Local · N ms » sur iPhone ; si trop lent, garder le masque MediaPipe en texture WebGL.
- [ ] Installer l'app sur iPhone : compte Apple Developer + signature, ou Mac avec Xcode.
- [ ] ips et ms par étape pour : rien / lunettes / peau / cheveux / objet tenu / tout combiné.
- [ ] Coût de `CIAreaAverage` (lecture GPU toutes les 15 images) et du `MaskEMA`.
- [ ] Qualité du masque d'objet tenu (téléphone, verre, bouteille, canette) ; ajuster rayon et contraste.
- [ ] Latence et qualité réelles du Studio IA (Lucy 2.5 vs 2.6), consommation réseau.

## Fonctionnel
- [ ] Enregistrement vidéo du flux Studio IA.
- [ ] Bouton « Partager » directement après capture (aujourd'hui via la galerie).
- [ ] Gestion d'erreur de reconnexion WebRTC (état `reconnecting`).
- [ ] Workflow CI : signature + TestFlight (quand compte Apple Developer).
- [ ] Analyseur : enrichir le lexique à partir des phrases non comprises (journal local opt-in).

## Technique
- [ ] Remplacer `CIBumpDistortion` par un maillage Metal.
- [ ] Orientation : gérer l'iPhone tenu en paysage (aujourd'hui portrait verrouillé).
