import XCTest
@testable import RSCore

final class FixtureTests: XCTestCase {
    struct Case: Decodable { let input: String; let commands: [EditCommand] }

    func testSharedFixtures() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "commands", withExtension: "json"))
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: url))
        XCTAssertGreaterThan(cases.count, 20)
        let parser = RuleBasedParser()
        for c in cases {
            XCTAssertEqual(parser.parse(c.input).commands, c.commands, "input: \(c.input)")
        }
    }

    func testNormalize() {
        XCTAssertEqual(TextMatching.normalize("D’environ 30 ans, Œil ÉCLATANT!"), "d environ 30 ans oeil eclatant")
    }

    func testCommandJSONRoundTrip() throws {
        let cmds: [EditCommand] = [
            .setHandObject(action: .replace, source: "smartphone", target: "glass of cola", color: nil),
            .setClothing(slot: "top", item: "sweater", color: "white", mode: "replace"), .undo,
        ]
        let data = try JSONEncoder().encode(cmds)
        XCTAssertEqual(try JSONDecoder().decode([EditCommand].self, from: data), cmds)
    }
}

final class SessionTests: XCTestCase {
    func send(_ s: TransformationSession, _ text: String) {
        s.apply(RuleBasedParser().parse(text).commands, label: text)
    }

    func testUndoResetKeepsOtherLayers() {
        let s = TransformationSession()
        send(s, "Transforme-moi en femme noire d'environ 30 ans, avec de longs cheveux bouclés")
        send(s, "un pull blanc")
        XCTAssertEqual(s.state.clothing["top"]?.color, "white")
        send(s, "Rends ma peau plus foncée")
        XCTAssertEqual(s.state.skin, .init(tone: 10, shift: 0))
        XCTAssertEqual(s.state.hair.texture, "curly")
        send(s, "annule")
        XCTAssertEqual(s.state.skin?.tone, 9)
        send(s, "reviens à mon apparence initiale")
        XCTAssertTrue(s.state.isInitial)
        send(s, "annule")
        XCTAssertEqual(s.state.gender, "feminine")
    }

    func testOutfitReplacesTop() {
        let s = TransformationSession()
        send(s, "un tee-shirt rouge")
        send(s, "Remplace mes vêtements par un costume noir")
        XCTAssertEqual(Set(s.state.clothing.keys), ["outfit"])
    }

    func testRelativeAgeThenAbsolute() {
        let s = TransformationSession()
        send(s, "plus âgé")
        XCTAssertEqual(s.state.age, .init(mode: .relative, years: 15))
        send(s, "30 ans")
        send(s, "plus jeune")
        XCTAssertEqual(s.state.age, .init(mode: .absolute, years: 20))
    }
}

final class PromptAndPlanTests: XCTestCase {
    func testPromptMatchesPythonReference() {
        let s = TransformationSession()
        s.apply(RuleBasedParser().parse("Transforme-moi en femme noire d’environ 30 ans, avec de longs cheveux bouclés, un maquillage discret et un pull blanc.").commands)
        s.apply(RuleBasedParser().parse("Remplace le téléphone que je tiens par un verre de Coca-Cola.").commands)
        s.apply(RuleBasedParser().parse("ajoute des lunettes de soleil").commands)
        XCTAssertEqual(PromptComposer.prompt(for: s.state),
            "Transform the person into a woman around 30 years old with deep dark brown skin, long curly hair and subtle natural makeup. They are wearing a white sweater and sunglasses. The smartphone in their hand is replaced by a glass of cola, held naturally with the same grip. Keep the same pose, motion, background, lighting and framing. Photorealistic.")
    }

    func testLocalPlan() {
        var st = AppearanceState()
        st = st.applying(.setSkinTone(tone: 9)).applying(.setHairColor("auburn red"))
            .applying(.setClothing(slot: "top", item: "t-shirt", color: "red", mode: "recolor"))
            .applying(.addAccessory(kind: "glasses"))
            .applying(.setHandObject(action: .replace, source: "smartphone", target: "glass of cola", color: nil))
        let plan = LocalRenderPlan.make(from: st)
        guard case .absolute(let level, _) = plan.skin else { return XCTFail("skin") }
        XCTAssertEqual(level, 9)
        XCTAssertNotNil(plan.hairColor)
        XCTAssertEqual(plan.clothesColor, RGB(hex: "#C62828"))
        XCTAssertEqual(plan.eyewear, "glasses")
        XCTAssertEqual(plan.handObject?.emoji, "🥤")
        XCTAssertEqual(plan.requiresGenerative, ["hand object"])
    }
}
