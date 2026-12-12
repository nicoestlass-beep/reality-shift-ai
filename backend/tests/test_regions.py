from rsai_backend.engine import RuleBasedParser, apply_command, edit_regions, initial_state


def plan(text):
    p = RuleBasedParser()
    s = initial_state()
    for c in p.parse(text).commands:
        s = apply_command(s, c)
    return s


def test_red_hair_only_touches_hair():
    assert edit_regions(plan("cheveux rouges")) == ["hair"]


def test_initial_state_is_unrestricted():
    assert edit_regions(initial_state()) == ["all"]


def test_beard_touches_face_and_hair_keeps_hair():
    r = edit_regions(plan("cheveux rouges et une barbe"))
    assert "hair" in r and "face" in r and "all" not in r
