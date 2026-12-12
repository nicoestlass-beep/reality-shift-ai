"""Reality Shift AI - transformation command engine (Python reference implementation).

This module mirrors `ios/Packages/RSCore` (Swift). Both read `shared/lexicon.json` and are
checked against the same fixtures (`shared/fixtures/commands.json`), so the web client
(which uses this module through the backend) and the iOS app parse commands identically.

Pipeline:  text --normalize--> sentences --> replace-pattern / clauses --> commands
           commands --TransformationSession.apply--> AppearanceState (+ undo history)
           AppearanceState --compose_prompt--> English prompt for the generative tier
"""
from __future__ import annotations

import copy
import json
import re
import unicodedata
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

LEXICON_PATH = Path(__file__).resolve().parent.parent.parent / "shared" / "lexicon.json"


def load_lexicon(path: Path | None = None) -> dict[str, Any]:
    with open(path or LEXICON_PATH, encoding="utf-8") as f:
        return json.load(f)


# ---------------------------------------------------------------------------
# Normalization & matching helpers
# ---------------------------------------------------------------------------

def normalize(text: str) -> str:
    """lowercase, strip accents, every non-alphanumeric char -> space, collapse spaces."""
    text = text.replace("œ", "oe").replace("Œ", "oe").replace("æ", "ae")
    decomposed = unicodedata.normalize("NFD", text.lower())
    out = []
    for ch in decomposed:
        if unicodedata.category(ch) == "Mn":
            continue
        out.append(ch if ch.isalnum() else " ")
    return " ".join("".join(out).split())


def contains(text: str, phrase: str) -> bool:
    return f" {phrase} " in f" {text} "


def find_any(text: str, phrases: list[str]) -> str | None:
    """Longest phrase of `phrases` present in `text` (word-boundary), or None."""
    for p in sorted(phrases, key=len, reverse=True):
        if contains(text, p):
            return p
    return None


def consume(text: str, phrase: str) -> str:
    """Remove the first word-boundary occurrence of phrase."""
    padded = f" {text} "
    return " ".join(padded.replace(f" {phrase} ", " ", 1).split())


def items(d: dict) -> list:
    """Deterministic dict iteration (sorted by key) so Swift and Python agree on ties."""
    return sorted(d.items())


def items_longest_first(d: dict) -> list:
    """Entries whose longest phrase is longest come first; ties broken by key."""
    return sorted(d.items(), key=lambda kv: (-max(len(w) for w in kv[1]), kv[0]))


def strip_determiners(text: str, lex: dict) -> str:
    words = text.split()
    dets = set(lex["determiners"])
    while words and words[0] in dets:
        words.pop(0)
    return " ".join(words)


# ---------------------------------------------------------------------------
# Parser
# ---------------------------------------------------------------------------

@dataclass
class ParseResult:
    commands: list[dict] = field(default_factory=list)
    unparsed: list[str] = field(default_factory=list)


class RuleBasedParser:
    def __init__(self, lexicon: dict | None = None):
        self.lex = lexicon or load_lexicon()

    # -- lookups -----------------------------------------------------------
    def _color(self, text: str) -> tuple[str, str] | None:
        """(canonical english color, matched phrase), longest match first."""
        best = None
        for name, spec in items(self.lex["colors"]):
            m = find_any(text, spec["words"])
            if m and (best is None or len(m) > len(best[1])):
                best = (name, m)
        return best

    def _object(self, text: str) -> tuple[str, str] | None:
        best = None
        for name, spec in items(self.lex["objects"]):
            m = find_any(text, spec["words"])
            if m and (best is None or len(m) > len(best[1])):
                best = (name, m)
        return best

    def _clothing_slot(self, text: str) -> tuple[str, str] | None:
        best = None
        for slot, words in items(self.lex["clothing"]["slots"]):
            m = find_any(text, words)
            if m and (best is None or len(m) > len(best[1])):
                best = (slot, m)
        return best

    # -- public ------------------------------------------------------------
    def parse(self, raw: str) -> ParseResult:
        lex = self.lex
        text = normalize(raw)
        result = ParseResult()
        if not text:
            return result

        if find_any(text, lex["reset"]):
            result.commands.append({"op": "reset"})
            return result
        if find_any(text, lex["undo"]):
            result.commands.append({"op": "undo"})
            return result

        sentences = [text]
        for sep in lex["sentenceSeparators"]:
            sentences = [part for s in sentences for part in f" {s} ".split(sep)]
        for sentence in (s.strip() for s in sentences):
            if sentence:
                self._parse_sentence(sentence, result)
        return result

    def _parse_sentence(self, sentence: str, result: ParseResult) -> None:
        lex = self.lex
        remainder = self._parse_replace(sentence, result)
        if remainder is None:
            return
        clauses = [remainder]
        for sep in lex["clauseSeparators"]:
            clauses = [part for c in clauses for part in f" {c} ".split(sep)]
        topic: str | None = None
        for clause in (c.strip() for c in clauses):
            if not clause:
                continue
            before = len(result.commands)
            topic = self._parse_clause(clause, topic, result)
            if len(result.commands) == before and not self._is_filler(clause):
                result.unparsed.append(clause)

    def _is_filler(self, clause: str) -> bool:
        rest = clause
        for f in sorted(self.lex["fillers"] + self.lex["determiners"], key=len, reverse=True):
            while contains(rest, f):
                rest = consume(rest, f)
        return rest == ""

    # -- "remplace X par Y" --------------------------------------------------
    def _parse_replace(self, sentence: str, result: ParseResult) -> str | None:
        """Handles replace patterns. Returns the remaining text to parse as clauses."""
        lex = self.lex
        verb = None
        verb_pos = -1
        for v in sorted(lex["replaceVerbs"], key=len, reverse=True):
            idx = f" {sentence} ".find(f" {v} ")
            if idx != -1 and (verb_pos == -1 or idx < verb_pos):
                verb, verb_pos = v, idx
        if verb is None:
            return sentence
        after_verb = f" {sentence} "[verb_pos + len(verb) + 2:]
        for sep in lex["replaceSeparators"]:
            idx = f" {after_verb} ".find(sep)
            if idx == -1:
                continue
            source = f" {after_verb} "[:idx].strip()
            target = f" {after_verb} "[idx + len(sep):].strip()
            if not source or not target:
                continue
            head = f" {sentence} "[:verb_pos].strip()
            # Clothing replacement: "remplace mes vetements / mon tee shirt par ..."
            all_clothes = find_any(source, lex["clothing"]["allClothes"])
            src_slot = self._clothing_slot(source)
            if all_clothes or src_slot:
                if not self._clothing_slot(target):
                    continue
                if all_clothes and not src_slot:
                    result.commands.append({"op": "removeClothing", "slot": "all"})
                elif src_slot and self._clothing_slot(target)[0] != src_slot[0]:
                    result.commands.append({"op": "removeClothing", "slot": src_slot[0]})
                return " ".join(p for p in (head, target) if p)
            # Hand object replacement
            obj_src = self._object(source)
            cue = find_any(source, lex["handCues"])
            if obj_src or cue:
                if sep == " en " and self._color(target) and not self._object(target):
                    # "change le telephone en rouge" -> recolor
                    color = self._color(target)[0]
                    result.commands.append({"op": "setHandObject", "action": "recolor",
                                            "source": obj_src[0] if obj_src else None,
                                            "target": None, "color": color})
                    return head
                obj_tgt = self._object(target)
                target_text = strip_determiners(target, lex)
                result.commands.append({
                    "op": "setHandObject", "action": "replace",
                    "source": obj_src[0] if obj_src else None,
                    "target": obj_tgt[0] if obj_tgt else target_text,
                    "color": None,
                })
                return head
        return sentence

    # -- clauses -------------------------------------------------------------
    def _parse_clause(self, clause: str, topic: str | None, result: ParseResult) -> str | None:
        lex = self.lex
        cmds = result.commands
        text = clause
        removing = find_any(text, lex["removal"]) is not None

        # Hand object add / remove / recolor (explicit hand cue or known object)
        cue = find_any(text, lex["handCues"])
        obj = self._object(text)
        if cue or (obj and not self._clothing_slot(text)):
            if cue and find_any(text, lex["addVerbs"]) and obj and not removing:
                cmds.append({"op": "setHandObject", "action": "add", "source": None,
                             "target": obj[0], "color": None})
                return "hand"
            if removing and (cue or obj):
                cmds.append({"op": "setHandObject", "action": "remove",
                             "source": obj[0] if obj else None, "target": None, "color": None})
                return "hand"
            color = self._color(text)
            if color and (find_any(text, lex["recolorVerbs"]) or find_any(text, lex["clothing"]["recolor"])) and (cue or obj):
                cmds.append({"op": "setHandObject", "action": "recolor",
                             "source": obj[0] if obj else None, "target": None, "color": color[0]})
                return "hand"

        # Accessories (consumed first: "boucles d oreilles" must not be read as curly hair)
        for kind, words in items_longest_first(lex["accessories"]):
            m = find_any(text, words)
            if m:
                cmds.append({"op": "removeAccessory" if removing else "addAccessory", "kind": kind})
                text = consume(text, m)
                topic = "accessory"

        # Facial hair
        for style, words in items_longest_first(lex["facialHair"]):
            m = find_any(text, words)
            if m:
                cmds.append({"op": "setFacialHair", "value": "none" if removing else style})
                text = consume(text, m)
                topic = "facialHair"
                break

        # Clothing
        slot = self._clothing_slot(text)
        if slot and find_any(text, lex["hair"]["nouns"]) and any(
                slot[1] in words for words in lex["hair"]["length"].values()):
            slot = None  # "short hair" is a hair length, not shorts
        if slot:
            slot_name, noun = slot
            if removing:
                cmds.append({"op": "removeClothing", "slot": slot_name})
            else:
                color = self._color(consume(text, noun))
                mode = "recolor" if find_any(text, lex["clothing"]["recolor"]) else "replace"
                item = lex["clothing"]["translations"].get(noun, noun)
                cmds.append({"op": "setClothing", "slot": slot_name, "item": item,
                             "color": color[0] if color else None, "mode": mode})
                if color:
                    text = consume(text, color[1])
            text = consume(text, noun)
            topic = f"clothing:{slot_name}"
        elif topic and topic.startswith("clothing:") and not removing:
            color = self._color(text)
            if color and not find_any(text, lex["hair"]["nouns"]):
                for c in reversed(cmds):
                    if c["op"] == "setClothing" and c["slot"] == topic.split(":")[1]:
                        c["color"] = color[0]
                        break
                text = consume(text, color[1])

        # Hair
        hair = lex["hair"]
        hair_noun = find_any(text, hair["nouns"])
        bald = find_any(text, hair["bald"])
        if bald:
            cmds.append({"op": "setBald", "value": not removing})
            text = consume(text, bald)
            topic = "hair"
        if hair_noun or topic == "hair":
            found = False
            for length, words in items_longest_first(hair["length"]):
                m = find_any(text, words)
                if m:
                    cmds.append({"op": "setHairLength", "value": length})
                    text = consume(text, m)
                    found = True
                    break
            for texture, words in items(hair["texture"]):
                m = find_any(text, words)
                if m:
                    cmds.append({"op": "setHairTexture", "value": texture})
                    text = consume(text, m)
                    found = True
                    break
            hair_color = None
            for name, words in items(hair["colors"]):
                m = find_any(text, words)
                if m and (hair_color is None or len(m) > len(hair_color[1])):
                    hair_color = (name, m)
            if hair_color is None:
                c = self._color(text)
                if c:
                    hair_color = c
            if hair_color:
                cmds.append({"op": "setHairColor", "value": hair_color[0]})
                text = consume(text, hair_color[1])
                found = True
            if hair_noun and removing and not found:
                cmds.append({"op": "setBald", "value": True})
            if hair_noun:
                text = consume(text, hair_noun)
                topic = "hair"
            elif found:
                topic = "hair"

        # Makeup
        mk = lex["makeup"]
        mk_noun = find_any(text, mk["nouns"])
        if mk_noun or topic == "makeup":
            style = None
            for s, words in items(mk["styles"]):
                if find_any(text, words):
                    style = s
                    break
            if mk_noun or style:
                value = "none" if removing else (style or mk["default"])
                cmds.append({"op": "setMakeup", "value": value})
                topic = "makeup"
            if mk_noun:
                text = consume(text, mk_noun)

        # Face features
        face = lex["face"]
        face_hit = False
        for feature, words in items(face["features"]):
            m = find_any(text, words)
            if not m:
                continue
            inc = find_any(text, face["increase"])
            dec = find_any(text, face["decrease"])
            if inc or dec:
                delta = face["step"] if (inc and (not dec or len(inc) >= len(dec))) else -face["step"]
                cmds.append({"op": "adjustFace", "feature": feature, "delta": delta})
                text = consume(text, m)
                face_hit = True
                topic = "face"

        # Body
        if not face_hit:
            body = lex["body"]
            for key, phrases in items_longest_first(body["phrases"]):
                m = find_any(text, phrases)
                if m:
                    feature, sign = key.split(":")
                    cmds.append({"op": "adjustBody", "feature": feature,
                                 "delta": body["step"] if sign == "+" else -body["step"]})
                    text = consume(text, m)
                    topic = "body"

        # Skin tone (before gender: "femme noire")
        skin = lex["skin"]
        darker = find_any(text, skin["darker"])
        lighter = find_any(text, skin["lighter"])
        skin_noun = find_any(text, skin["nouns"])
        if skin_noun and (darker or lighter):
            steps = skin["step"] if darker else -skin["step"]
            cmds.append({"op": "shiftSkinTone", "steps": steps})
            text = consume(text, darker or lighter)
            topic = "skin"
        else:
            tone = self._skin_tone(text, skin_noun is not None)
            if tone is not None:
                cmds.append({"op": "setSkinTone", "tone": tone[0]})
                text = consume(text, tone[1])
                topic = "skin"

        # Gender
        for g, words in items(lex["gender"]):
            if find_any(text, words):
                cmds.append({"op": "setGender", "value": g})
                topic = "identity"
                break

        # Age
        age = self._age(text)
        if age:
            cmds.append(age)
            topic = "identity"
        return topic

    def _skin_tone(self, text: str, has_skin_noun: bool) -> tuple[int, str] | None:
        skin = self.lex["skin"]
        tones = sorted(skin["tones"].items(), key=lambda kv: (-len(kv[0]), kv[0]))
        if has_skin_noun:
            for phrase, level in tones:
                if contains(text, phrase):
                    return level, phrase
            return None
        # "femme noire" (FR: noun then adjective) / "black woman" (EN: adjective then noun)
        for phrase, level in tones:
            for noun in skin["personNouns"]:
                if contains(text, f"{noun} {phrase}") or contains(text, f"{phrase} {noun}"):
                    return level, phrase
        return None

    def _age(self, text: str) -> dict | None:
        age = self.lex["age"]
        units = "|".join(age["unitWords"])
        m = re.search(rf"\b(\d{{1,3}})\s+(?:{units})\b", text)
        if m:
            years = int(m.group(1))
            if 1 <= years <= 110:
                return {"op": "setAge", "years": years}
        for word, years in items(age["decades"]):
            if contains(text, word):
                return {"op": "setAge", "years": years}
        best = None
        for rule in age["relative"]:
            hit = find_any(text, rule["words"])
            if hit and (best is None or len(hit) > len(best[0])):
                best = (hit, rule["years"])
        if best:
            return {"op": "shiftAge", "years": best[1]}
        return None


# ---------------------------------------------------------------------------
# State & session
# ---------------------------------------------------------------------------

def initial_state() -> dict:
    return {
        "gender": None,
        "age": None,             # {"mode": "absolute"|"relative", "years": int}
        "skin": None,            # {"tone": int|None (1..10), "shift": int}
        "hair": {"color": None, "length": None, "texture": None, "bald": False},
        "facialHair": None,
        "makeup": None,
        "face": {},
        "body": {},
        "clothing": {},          # slot -> {"item", "color", "mode"}
        "accessories": [],
        "handObject": None,      # {"action", "source", "target", "color"}
    }


def _clamp(v: float, lo: float, hi: float) -> float:
    return max(lo, min(hi, v))


def apply_command(state: dict, cmd: dict) -> dict:
    """Pure function: returns a new state. undo/reset are handled by the session."""
    s = copy.deepcopy(state)
    op = cmd["op"]
    if op == "setGender":
        s["gender"] = cmd["value"]
    elif op == "setAge":
        s["age"] = {"mode": "absolute", "years": cmd["years"]}
    elif op == "shiftAge":
        cur = s["age"]
        if cur and cur["mode"] == "absolute":
            s["age"] = {"mode": "absolute", "years": int(_clamp(cur["years"] + cmd["years"], 3, 100))}
        else:
            prev = cur["years"] if cur else 0
            s["age"] = {"mode": "relative", "years": int(_clamp(prev + cmd["years"], -60, 60))}
    elif op == "setSkinTone":
        s["skin"] = {"tone": int(_clamp(cmd["tone"], 1, 10)), "shift": 0}
    elif op == "shiftSkinTone":
        cur = s["skin"] or {"tone": None, "shift": 0}
        if cur["tone"] is not None:
            s["skin"] = {"tone": int(_clamp(cur["tone"] + cmd["steps"], 1, 10)), "shift": 0}
        else:
            s["skin"] = {"tone": None, "shift": int(_clamp(cur["shift"] + cmd["steps"], -9, 9))}
    elif op == "setHairColor":
        s["hair"]["color"] = cmd["value"]
        s["hair"]["bald"] = False
    elif op == "setHairLength":
        s["hair"]["length"] = cmd["value"]
        s["hair"]["bald"] = False
    elif op == "setHairTexture":
        s["hair"]["texture"] = cmd["value"]
        s["hair"]["bald"] = False
    elif op == "setBald":
        s["hair"]["bald"] = bool(cmd["value"])
        if cmd["value"]:
            s["hair"].update({"color": None, "length": None, "texture": None})
    elif op == "setFacialHair":
        s["facialHair"] = cmd["value"]
    elif op == "setMakeup":
        s["makeup"] = cmd["value"]
    elif op == "adjustFace":
        v = round(_clamp(s["face"].get(cmd["feature"], 0.0) + cmd["delta"], -1.0, 1.0), 3)
        if v == 0:
            s["face"].pop(cmd["feature"], None)
        else:
            s["face"][cmd["feature"]] = v
    elif op == "adjustBody":
        v = round(_clamp(s["body"].get(cmd["feature"], 0.0) + cmd["delta"], -1.0, 1.0), 3)
        if v == 0:
            s["body"].pop(cmd["feature"], None)
        else:
            s["body"][cmd["feature"]] = v
    elif op == "setClothing":
        slot = cmd["slot"]
        if cmd.get("mode") == "recolor" and slot in s["clothing"]:
            s["clothing"][slot]["color"] = cmd.get("color")
        else:
            if slot == "outfit":
                for sub in ("top", "bottom", "outerwear"):
                    s["clothing"].pop(sub, None)
            elif slot in ("top", "bottom"):
                s["clothing"].pop("outfit", None)
            s["clothing"][slot] = {"item": cmd["item"], "color": cmd.get("color"),
                                   "mode": cmd.get("mode", "replace")}
    elif op == "removeClothing":
        if cmd["slot"] == "all":
            s["clothing"] = {}
        else:
            s["clothing"].pop(cmd["slot"], None)
    elif op == "addAccessory":
        if cmd["kind"] not in s["accessories"]:
            s["accessories"] = sorted(s["accessories"] + [cmd["kind"]])
    elif op == "removeAccessory":
        s["accessories"] = [a for a in s["accessories"] if a != cmd["kind"]]
    elif op == "setHandObject":
        s["handObject"] = {k: cmd.get(k) for k in ("action", "source", "target", "color")}
    elif op == "clearHandObject":
        s["handObject"] = None
    else:
        raise ValueError(f"unknown op {op}")
    return s


class TransformationSession:
    """Session memory: current state + undo stack. Each user message = one undo step."""

    def __init__(self, parser: RuleBasedParser | None = None):
        self.parser = parser or RuleBasedParser()
        self.state = initial_state()
        self.history: list[tuple[str, dict]] = []   # (label, previous state)

    def apply(self, commands: list[dict], label: str = "") -> dict:
        new_state = self.state
        for cmd in commands:
            if cmd["op"] == "undo":
                if self.history:
                    _, new_state = self.history.pop()
                    self.state = new_state
                continue
            if cmd["op"] == "reset":
                if new_state != initial_state():
                    self.history.append((label or "reset", self.state))
                new_state = initial_state()
                self.state = new_state
                continue
            new_state = apply_command(new_state, cmd)
        if new_state != self.state:
            self.history.append((label, self.state))
            self.state = new_state
        return self.state

    def send(self, text: str) -> tuple[dict, ParseResult]:
        parsed = self.parser.parse(text)
        self.apply(parsed.commands, label=text)
        return self.state, parsed


# ---------------------------------------------------------------------------
# Prompt composition for the generative tier
# ---------------------------------------------------------------------------

SKIN_WORDS = {1: "very fair porcelain", 2: "fair", 3: "light", 4: "light-medium", 5: "olive",
              6: "medium tan", 7: "medium brown", 8: "dark brown", 9: "deep dark brown", 10: "very deep ebony"}
FEATURE_WORDS = {
    "nose": ("a larger nose", "a smaller, finer nose"),
    "lips": ("fuller lips", "thinner lips"),
    "eyes": ("larger eyes", "smaller eyes"),
    "brows": ("thicker eyebrows", "thinner eyebrows"),
    "jaw": ("a strong, defined jawline", "a softer, slimmer jawline"),
    "cheekbones": ("high, prominent cheekbones", "softer cheekbones"),
    "faceWidth": ("a wider face", "a slimmer face"),
}
BODY_WORDS = {
    "shoulders": ("broad shoulders", "narrow shoulders"),
    "weight": ("a heavier, curvier build", "a slimmer build"),
    "muscle": ("a muscular, athletic build", "a less muscular build"),
}


def needs_generative(state: dict) -> list[str]:
    """Which active edits cannot be rendered by the on-device (local) tier."""
    out = []
    if state["gender"]:
        out.append("gender")
    if state["age"]:
        out.append("age")
    h = state["hair"]
    if h["length"] or h["texture"] or h["bald"]:
        out.append("hair shape")
    if state["facialHair"] and state["facialHair"] != "none":
        out.append("facial hair")
    for slot, c in state["clothing"].items():
        if c["mode"] != "recolor":
            out.append(f"clothing:{slot}")
    if any(abs(v) > 0 for v in state["body"].values()):
        out.append("body shape")
    ho = state["handObject"]
    if ho and ho["action"] in ("replace", "add", "remove"):
        out.append("hand object")
    for a in state["accessories"]:
        if a not in ("glasses", "sunglasses"):
            out.append(f"accessory:{a}")
    return out


FACE_ACCESSORIES = {"sunglasses", "glasses", "earrings"}
HEAD_ACCESSORIES = {"headphones"}
BODY_ACCESSORIES = {"watch", "bracelet", "ring"}


def edit_regions(state: dict) -> list[str]:
    """Which body parts an edit may redraw. Everything else stays the real camera pixels
    (so "cheveux rouges" never touches the face). "all" = no restriction (hand objects, body shape)."""
    r: set[str] = set()
    h = state["hair"]
    if h["bald"] or h["length"] or h["texture"] or h["color"]:
        r.add("hair")
    if state["gender"] or state["age"]:
        r |= {"hair", "face"}
    skin = state["skin"]
    if skin and (skin["tone"] is not None or skin["shift"]):
        r |= {"face", "body"}
    if state["facialHair"] or state["makeup"] or state["face"]:
        r.add("face")
    if state["body"] or state["handObject"]:
        r.add("all")
    if any(state["clothing"].get(k) for k in ("outfit", "outerwear", "top", "bottom", "shoes")):
        r.add("clothes")
    if state["clothing"].get("headwear"):
        r.add("hair")
    for a in state["accessories"]:
        r.add("face" if a in FACE_ACCESSORIES else "hair" if a in HEAD_ACCESSORIES
              else "body" if a in BODY_ACCESSORIES else "clothes")
    return ["all"] if ("all" in r or not r) else sorted(r)


def compose_prompt(state: dict) -> str:
    parts: list[str] = []
    who = {"feminine": "a woman", "masculine": "a man", "androgynous": "an androgynous person"}.get(state["gender"] or "", "the person")
    age = state["age"]
    if age and age["mode"] == "absolute":
        who += f" around {age['years']} years old"
    elif age and age["years"] > 0:
        who += f" who looks about {age['years']} years older"
    elif age and age["years"] < 0:
        who += f" who looks about {-age['years']} years younger"
    details: list[str] = []
    skin = state["skin"]
    if skin and skin["tone"] is not None:
        details.append(f"{SKIN_WORDS[skin['tone']]} skin")
    elif skin and skin["shift"]:
        details.append("noticeably darker skin" if skin["shift"] > 0 else "noticeably lighter skin")
    h = state["hair"]
    if h["bald"]:
        details.append("a shaved bald head")
    elif h["length"] or h["texture"] or h["color"]:
        words = [w for w in (
            {"buzz": "very short buzz-cut", "short": "short", "medium": "shoulder-length", "long": "long"}.get(h["length"] or ""),
            h["texture"], h["color"]) if w]
        details.append(" ".join(words) + " hair")
    if state["facialHair"] == "none":
        details.append("a clean-shaven face")
    elif state["facialHair"]:
        details.append(f"a {state['facialHair']}")
    if state["makeup"] == "subtle":
        details.append("subtle natural makeup")
    elif state["makeup"] == "glam":
        details.append("bold glamorous makeup")
    elif state["makeup"] == "none":
        details.append("no makeup")
    for f, v in sorted(state["face"].items()):
        details.append(FEATURE_WORDS[f][0 if v > 0 else 1])
    for f, v in sorted(state["body"].items()):
        details.append(BODY_WORDS[f][0 if v > 0 else 1])
    sentence = f"Transform {('the person into ' + who) if who != 'the person' else 'the person'}"
    if details:
        sentence += " with " + _join(details)
    parts.append(sentence + ".")

    wearing = []
    for slot in ("outfit", "outerwear", "top", "bottom", "shoes", "headwear"):
        c = state["clothing"].get(slot)
        if c:
            wearing.append(" ".join(w for w in (c["color"], c["item"]) if w))
    acc = [{"sunglasses": "sunglasses", "glasses": "glasses", "earrings": "earrings", "necklace": "a necklace",
            "watch": "a wristwatch", "bracelet": "a bracelet", "ring": "a ring", "scarf": "a scarf",
            "tie": "a tie", "headphones": "headphones"}.get(a, a) for a in state["accessories"]]
    if wearing or acc:
        parts.append("They are wearing " + _join([("a " + w) if not w.endswith("s") else w for w in wearing] + acc) + ".")

    ho = state["handObject"]
    if ho:
        src = ho["source"] or "object"
        if ho["action"] == "replace":
            parts.append(f"The {src} in their hand is replaced by a {ho['target']}, held naturally with the same grip.")
        elif ho["action"] == "add":
            parts.append(f"They are holding a {ho['target']} in their hand.")
        elif ho["action"] == "remove":
            parts.append(f"Their hand is empty: the {src} they were holding is gone.")
        elif ho["action"] == "recolor":
            parts.append(f"The {src} in their hand is {ho['color']}.")
    parts.append("Keep the same pose, motion, background, lighting and framing. Photorealistic.")
    return " ".join(parts)


def _join(items: list[str]) -> str:
    if len(items) <= 1:
        return "".join(items)
    return ", ".join(items[:-1]) + " and " + items[-1]


# ---------------------------------------------------------------------------
# Local (on-device) render plan: mirrors RSCore.LocalRenderPlan for the web client
# ---------------------------------------------------------------------------

MONK_SCALE = [
    "#F6EDE4", "#F3E7DB", "#F7EAD0", "#EADABA", "#D7BD96",
    "#A07E56", "#825C43", "#604134", "#3A312A", "#292420",
]
HAIR_HEX = {
    "blonde": "#D9B26A", "platinum blonde": "#E8E2D0", "auburn red": "#A0442A",
    "chestnut brown": "#6B4A2F", "dark brown": "#3B2A20", "silver grey": "#B9B9B9", "black": "#141414",
}
MAKEUP_PLAN = {
    "subtle": {"lipColor": "#B5555F", "lipOpacity": 0.28, "blushOpacity": 0.12, "eyelinerOpacity": 0.15},
    "glam": {"lipColor": "#9E1B32", "lipOpacity": 0.6, "blushOpacity": 0.22, "eyelinerOpacity": 0.55},
}


def _color_hex(name: str | None, lex: dict) -> str | None:
    if not name:
        return None
    entry = lex["colors"].get(name)
    return entry.get("hex") if entry else None


def local_render_plan(state: dict, lex: dict | None = None) -> dict:
    """What a device can draw itself (no cloud): hair / skin / clothes recolor and lip tint.

    Same rules as RSCore.LocalRenderPlan.make(from:). Everything else is in `requiresGenerative`.
    """
    lex = lex or load_lexicon()
    plan: dict[str, Any] = {"skin": None, "hairColor": None, "clothesColor": None, "makeup": None}
    skin = state.get("skin")
    if skin:
        if skin.get("tone"):
            level = int(_clamp(skin["tone"], 1, 10))
            plan["skin"] = {"mode": "absolute", "level": level, "color": MONK_SCALE[level - 1]}
        elif skin.get("shift"):
            plan["skin"] = {"mode": "relative", "steps": skin["shift"]}
    hair = state["hair"]
    if hair.get("color") and not hair.get("bald"):
        plan["hairColor"] = HAIR_HEX.get(hair["color"]) or _color_hex(hair["color"], lex)
    clothing = state["clothing"]
    garment = clothing.get("outfit") or clothing.get("top") or clothing.get("outerwear")
    if garment:
        plan["clothesColor"] = _color_hex(garment.get("color"), lex)
    if state.get("makeup") in MAKEUP_PLAN:
        plan["makeup"] = dict(MAKEUP_PLAN[state["makeup"]])
    plan["requiresGenerative"] = needs_generative(state)
    return plan
