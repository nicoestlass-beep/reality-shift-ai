import json
from pathlib import Path

import pytest

from rsai_backend.engine import (
    RuleBasedParser, TransformationSession, apply_command, compose_prompt, initial_state, needs_generative,
    normalize,
)

FIXTURES = json.loads((Path(__file__).resolve().parents[2] / "shared" / "fixtures" / "commands.json").read_text("utf-8"))
PARSER = RuleBasedParser()


@pytest.mark.parametrize("case", FIXTURES, ids=[c["input"][:40] for c in FIXTURES])
def test_fixture(case):
    assert PARSER.parse(case["input"]).commands == case["commands"]


def test_normalize():
    assert normalize("D’environ 30 ans, Œil ÉCLATANT!") == "d environ 30 ans oeil eclatant"


def test_session_undo_reset_keeps_other_layers():
    s = TransformationSession()
    s.send("Transforme-moi en femme noire d'environ 30 ans, avec de longs cheveux bouclés")
    s.send("un pull blanc")
    assert s.state["clothing"]["top"]["color"] == "white"
    s.send("Rends ma peau plus foncée")
    assert s.state["skin"] == {"tone": 10, "shift": 0}
    assert s.state["hair"]["texture"] == "curly"       # untouched layer kept
    s.send("annule")
    assert s.state["skin"]["tone"] == 9
    s.send("reviens à mon apparence initiale")
    assert s.state == initial_state()
    s.send("annule")                                   # undo the reset
    assert s.state["gender"] == "feminine"


def test_outfit_replaces_top():
    s = TransformationSession()
    s.send("un tee-shirt rouge")
    s.send("Remplace mes vêtements par un costume noir")
    assert set(s.state["clothing"]) == {"outfit"}


def test_relative_age_then_absolute():
    s = TransformationSession()
    s.send("plus âgé")
    assert s.state["age"] == {"mode": "relative", "years": 15}
    s.send("30 ans")
    s.send("plus jeune")
    assert s.state["age"] == {"mode": "absolute", "years": 20}


def test_recolor_keeps_item():
    s = TransformationSession()
    s.send("une chemise blanche")
    s.send("change la couleur de ma chemise en bleu")
    assert s.state["clothing"]["top"] == {"item": "shirt", "color": "blue", "mode": "replace"}


def test_prompt_and_tiers():
    s = TransformationSession()
    s.send("Transforme-moi en femme noire d’environ 30 ans, avec de longs cheveux bouclés, un maquillage discret et un pull blanc.")
    s.send("Remplace le téléphone que je tiens par un verre de Coca-Cola.")
    p = compose_prompt(s.state)
    assert "a woman around 30 years old" in p
    assert "deep dark brown skin" in p
    assert "long curly hair" in p
    assert "white sweater" in p
    assert "glass of cola" in p
    tiers = needs_generative(s.state)
    assert "gender" in tiers and "hand object" in tiers


def test_local_only_edits():
    s = TransformationSession()
    s.send("rends ma peau plus foncée")
    s.send("cheveux roux")
    s.send("ajoute des lunettes")
    assert needs_generative(s.state) == []


def test_unparsed_reported():
    r = PARSER.parse("fais un truc incompréhensible")
    assert r.commands == [] and r.unparsed


def test_swift_copies_in_sync():
    root = Path(__file__).resolve().parents[2]
    pairs = [
        (root / "shared/lexicon.json", root / "ios/Packages/RSCore/Sources/RSCore/Resources/lexicon.json"),
        (root / "shared/fixtures/commands.json", root / "ios/Packages/RSCore/Tests/RSCoreTests/Resources/commands.json"),
    ]
    for a, b in pairs:
        assert a.read_bytes() == b.read_bytes(), f"{b} out of sync: run scripts/sync_shared.sh"


def test_local_render_plan_matches_spec_example():
    from rsai_backend.engine import local_render_plan
    p = RuleBasedParser()
    s = initial_state()
    for c in p.parse("Transforme-moi en femme noire d’environ 30 ans, avec un maquillage discret et un pull blanc.").commands:
        s = apply_command(s, c)
    plan = local_render_plan(s)
    assert plan["skin"] == {"mode": "absolute", "level": 9, "color": "#3A312A"}
    assert plan["clothesColor"] == "#F2F2F2"
    assert plan["makeup"]["lipColor"] == "#B5555F"
    assert plan["hairColor"] is None
    assert "gender" in plan["requiresGenerative"] and "age" in plan["requiresGenerative"]


def test_local_render_plan_hair_and_relative_skin():
    from rsai_backend.engine import local_render_plan
    p = RuleBasedParser()
    s = initial_state()
    for c in p.parse("cheveux blonds").commands:
        s = apply_command(s, c)
    assert local_render_plan(s)["hairColor"] == "#D9B26A"
