import Foundation

/// Short French descriptions used by the chat ("J'applique : ...") and the history list.
public enum CommandDescriber {
    public static func describe(_ c: EditCommand) -> String {
        switch c {
        case .setGender(let g): return "Apparence " + (["feminine": "féminine", "masculine": "masculine", "androgynous": "androgyne"][g] ?? g)
        case .setAge(let y): return "Âge apparent ≈ \(y) ans"
        case .shiftAge(let y): return y > 0 ? "Plus âgé (+\(y) ans)" : "Plus jeune (\(y) ans)"
        case .setSkinTone(let t): return "Carnation \(t)/10"
        case .shiftSkinTone(let s): return s > 0 ? "Peau plus foncée" : "Peau plus claire"
        case .setHairColor(let c): return "Cheveux : couleur \(c)"
        case .setHairLength(let l): return "Cheveux : " + (["buzz": "très courts", "short": "courts", "medium": "mi-longs", "long": "longs"][l] ?? l)
        case .setHairTexture(let t): return "Cheveux : " + (["curly": "bouclés", "coily": "crépus", "wavy": "ondulés", "straight": "lisses"][t] ?? t)
        case .setBald(let b): return b ? "Crâne rasé" : "Cheveux rétablis"
        case .setFacialHair(let f): return f == "none" ? "Rasé de près" : "Pilosité : \(f)"
        case .setMakeup(let m): return ["none": "Sans maquillage", "subtle": "Maquillage discret", "glam": "Maquillage prononcé"][m] ?? m
        case .adjustFace(let f, let d): return "\(faceName(f)) \(d > 0 ? "accentué" : "affiné")"
        case .adjustBody(let f, let d): return "\(bodyName(f)) \(d > 0 ? "+" : "−")"
        case .setClothing(let slot, let item, let color, let mode):
            return mode == "recolor" ? "\(slotName(slot)) recoloré\(color.map { " (\($0))" } ?? "")"
                                     : "\(slotName(slot)) : \([color, item].compactMap { $0 }.joined(separator: " "))"
        case .removeClothing(let slot): return slot == "all" ? "Vêtements retirés" : "\(slotName(slot)) retiré"
        case .addAccessory(let k): return "Ajout : \(k)"
        case .removeAccessory(let k): return "Retrait : \(k)"
        case .setHandObject(let a, let src, let tgt, let col):
            switch a {
            case .replace: return "Objet en main : \(src ?? "objet") → \(tgt ?? "?")"
            case .add: return "Objet ajouté en main : \(tgt ?? "?")"
            case .remove: return "Objet en main supprimé"
            case .recolor: return "Objet en main recoloré (\(col ?? "?"))"
            }
        case .clearHandObject: return "Objet en main restauré"
        case .undo: return "Annulation"
        case .reset: return "Retour à l'apparence initiale"
        }
    }

    static func faceName(_ f: String) -> String {
        ["nose": "Nez", "lips": "Lèvres", "eyes": "Yeux", "brows": "Sourcils", "jaw": "Mâchoire",
         "cheekbones": "Pommettes", "faceWidth": "Visage"][f] ?? f
    }
    static func bodyName(_ f: String) -> String {
        ["shoulders": "Épaules", "weight": "Corpulence", "muscle": "Musculature"][f] ?? f
    }
    public static func slotName(_ s: String) -> String {
        ["top": "Haut", "bottom": "Bas", "outerwear": "Veste", "outfit": "Tenue", "shoes": "Chaussures", "headwear": "Couvre-chef"][s] ?? s
    }
}
