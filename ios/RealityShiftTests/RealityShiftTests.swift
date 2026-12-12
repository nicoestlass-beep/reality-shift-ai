import XCTest
import RSCore
@testable import RealityShift

final class PipelineNeedsTests: XCTestCase {
    func testOnlyRequiredDetectorsRun() {
        XCTAssertTrue(RenderPipeline.needs(for: LocalRenderPlan()).isEmpty)

        var st = AppearanceState().applying(.addAccessory(kind: "glasses"))
        var n = RenderPipeline.needs(for: .make(from: st))
        XCTAssertTrue(n.face); XCTAssertFalse(n.multiclass); XCTAssertFalse(n.hands)

        st = AppearanceState().applying(.setHairColor("blonde"))
        n = RenderPipeline.needs(for: .make(from: st))
        XCTAssertTrue(n.multiclass); XCTAssertFalse(n.face)

        st = AppearanceState().applying(.setHandObject(action: .replace, source: nil, target: "bottle", color: nil))
        n = RenderPipeline.needs(for: .make(from: st))
        XCTAssertTrue(n.hands); XCTAssertTrue(n.heldObject)
    }

    func testAINoticeText() {
        XCTAssertTrue(AINotice.text.contains("IA"))
    }
}
