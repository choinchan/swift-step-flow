import XCTest
@testable import StepFlow

final class TableTests: XCTestCase {
    /// 허용되는 옮김 전부. 이 표에 없는 (상태, 일) 짝은 모두 막혀야 한다
    private let allowed: [FlowState: [FlowEvent: FlowState]] = [
        .ready: [.begin: .running],
        .running: [.stop: .stopped, .doneMore: .paused, .doneAuto: .running, .doneLast: .finished, .fail: .failed, .refuse: .refused],
        .paused: [.proceed: .running, .redo: .running, .stop: .stopped],
        .stopped: [.resume: .running, .redo: .running],
        .failed: [.resume: .running, .redo: .running],
        .finished: [.redo: .running],
        .refused: [:],
    ]

    func testEveryPairMatchesTheTable() {
        var checked = 0
        for state in FlowState.allCases {
            for event in FlowEvent.allCases {
                let expected = allowed[state]?[event]
                XCTAssertEqual(FlowTable.target(from: state, on: event), expected, "\(state) + \(event)")
                checked += 1
            }
        }
        XCTAssertEqual(checked, 70)
        XCTAssertEqual(allowed.values.map { $0.count }.reduce(0, +), 15)
    }

    func testRefusedIsTheEnd() {
        for event in FlowEvent.allCases {
            XCTAssertNil(FlowTable.target(from: .refused, on: event), "\(event)")
        }
    }

    func testOnlyRunningCanReportAnOutcome() {
        let outcomes: [FlowEvent] = [.doneMore, .doneAuto, .doneLast, .fail, .refuse]
        for state in FlowState.allCases where state != .running {
            for event in outcomes { XCTAssertNil(FlowTable.target(from: state, on: event), "\(state) + \(event)") }
        }
    }

    func testRedoNeverStartsFromReadyRunningOrRefused() {
        for state in [FlowState.ready, .running, .refused] { XCTAssertNil(FlowTable.target(from: state, on: .redo)) }
    }

    func testSnapshotHelpersFollowTheTable() {
        var snap = FlowSnapshot(request: "x", state: .paused, steps: [
            StepRecord(index: 0, title: "a", state: .done, result: "r"),
            StepRecord(index: 1, title: "b"),
        ])
        XCTAssertEqual(snap.nextIndex, 1)
        XCTAssertTrue(snap.canStop)
        XCTAssertFalse(snap.canResume)
        XCTAssertTrue(snap.canRedo(at: 0))
        XCTAssertFalse(snap.canRedo(at: 1), "아직 시작하지 않은 단계")
        snap.state = .refused
        XCTAssertFalse(snap.canRedo(at: 0))
        XCTAssertFalse(snap.canStop)
    }
}
