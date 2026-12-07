import XCTest
@testable import PurrCoreCore

final class ServicesCollectionGateTests: XCTestCase {
    func testOpeningPopoverOrOtherSectionNeedsNoServicesScan() {
        var gate = ServicesCollectionGate()
        XCTAssertEqual(gate.refresh(), .none)
        XCTAssertEqual(gate.update(visible: true, selected: false), .none)
        XCTAssertEqual(gate.refresh(), .none)
        XCTAssertEqual(gate.update(visible: false, selected: true), .none)
        XCTAssertEqual(gate.update(visible: true), .collect(1))
        XCTAssertEqual(gate.update(visible: true, selected: true), .none)
        XCTAssertTrue(gate.finish(1))
        XCTAssertEqual(gate.update(visible: false), .none)
        XCTAssertEqual(gate.update(visible: true), .none)
        XCTAssertEqual(gate.refresh(), .collect(2))
    }

    func testIntermediatePublicationsNeverFinishOrReviveSupersededGeneration() {
        var gate = ServicesCollectionGate()
        XCTAssertEqual(gate.update(visible: true, selected: true), .collect(1))
        XCTAssertTrue(gate.accepts(1))
        XCTAssertEqual(gate.update(visible: true), .none)
        XCTAssertEqual(gate.refresh(), .collect(2))
        XCTAssertFalse(gate.accepts(1))
        XCTAssertFalse(gate.finish(1))
        XCTAssertTrue(gate.accepts(2))
        XCTAssertEqual(gate.update(visible: false), .cancel)
        XCTAssertFalse(gate.accepts(2))
        XCTAssertFalse(gate.finish(2))
        XCTAssertEqual(gate.update(visible: true), .collect(4))
        XCTAssertTrue(gate.accepts(4))
        XCTAssertTrue(gate.finish(4))
        XCTAssertFalse(gate.accepts(4))
    }

    func testMinimizeCloseAndReplacementInvalidateLateResults() {
        var gate = ServicesCollectionGate()
        XCTAssertEqual(gate.update(visible: true, selected: true), .collect(1))
        XCTAssertEqual(gate.refresh(), .collect(2))
        XCTAssertFalse(gate.finish(1))
        XCTAssertEqual(gate.update(visible: false), .cancel)
        XCTAssertFalse(gate.finish(2))
        XCTAssertEqual(gate.update(visible: true), .collect(4))
        XCTAssertEqual(gate.update(selected: false), .cancel)
        XCTAssertFalse(gate.finish(4))
        XCTAssertEqual(gate.update(selected: true), .collect(6))
        XCTAssertEqual(gate.update(visible: false, selected: false), .cancel)
        XCTAssertFalse(gate.finish(6))
        XCTAssertEqual(gate.update(visible: true), .none)
    }
}
