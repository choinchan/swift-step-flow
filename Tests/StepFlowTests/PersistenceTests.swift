import XCTest
@testable import StepFlow

final class PersistenceTests: XCTestCase {
    func testRoundTripKeepsEverythingAndTheFlowContinues() async throws {
        let (flow, _) = try await paused(3)
        await flow.next(expecting: 1, handoff: "고친 글", extra: "덧붙임")
        let saved = await flow.snapshot()

        let data = try saved.encoded()
        let loaded = try FlowSnapshot.decoded(from: data)
        XCTAssertEqual(loaded, saved)
        XCTAssertEqual(loaded.steps[0].result, "결과0")
        XCTAssertEqual(loaded.steps[0].handoff, "고친 글")
        XCTAssertEqual(loaded.steps[1].extra, "덧붙임")

        // 앱이 꺼졌다 켜진 것처럼 새 흐름으로 되살려서 이어 간다
        let exec = Scripted()
        let revived = try StepFlow(restoring: loaded, executor: exec)
        let before = await revived.snapshot()
        XCTAssertEqual(before, saved)
        let response = await revived.next(expecting: 2)
        XCTAssertEqual(response, .accepted)
        let after = await revived.snapshot()
        XCTAssertEqual(after.state, .finished)
        XCTAssertEqual(exec.inputs.map { $0.index }, [2])
        XCTAssertEqual(exec.inputs[0].previous, "결과1")
    }

    func testRoundTripOfEveryState() async throws {
        let gate = Gate()
        var seen = Set<FlowState>()
        // ready
        let (idle, _) = try makeFlow(2)
        seen.insert(try await roundTrip(idle).state)
        // paused, finished
        let (mid, _) = try await paused(2)
        seen.insert(try await roundTrip(mid).state)
        await mid.next(expecting: 1)
        seen.insert(try await roundTrip(mid).state)
        // stopped
        let (stoppedFlow, _) = try await paused(2)
        await stoppedFlow.stop()
        seen.insert(try await roundTrip(stoppedFlow).state)
        // failed, refused
        let (bad, _) = try makeFlow(1, Scripted { _ in .failed("x") })
        await bad.start()
        seen.insert(try await roundTrip(bad).state)
        let (no, _) = try makeFlow(1, Scripted { _ in .refused("x") })
        await no.start()
        seen.insert(try await roundTrip(no).state)
        // running
        let exec = Scripted { _ in
            await gate.wait()
            return .done("끝")
        }
        let (busy, _) = try makeFlow(1, exec)
        let task = Task { await busy.start() }
        let started = await waitUntil { exec.inputs.count == 1 }
        XCTAssertTrue(started)
        seen.insert(try await roundTrip(busy).state)
        await busy.stop()
        await gate.open()
        _ = await task.value
        XCTAssertEqual(seen, Set(FlowState.allCases))
    }

    private func roundTrip(_ flow: StepFlow) async throws -> FlowSnapshot {
        let snap = await flow.snapshot()
        let back = try FlowSnapshot.decoded(from: snap.encoded())
        XCTAssertEqual(back, snap)
        return back
    }

    func testRestoringAFlowThatWasRunningMeansItStoppedThere() async throws {
        let snap = FlowSnapshot(request: "x", state: .running, steps: [
            StepRecord(index: 0, title: "a", state: .done, result: "r"),
            StepRecord(index: 1, title: "b", state: .running),
            StepRecord(index: 2, title: "c"),
        ])
        let exec = Scripted()
        let flow = try StepFlow(restoring: snap, executor: exec)
        var now = await flow.snapshot()
        XCTAssertEqual(now.state, .stopped)
        XCTAssertEqual(now.steps[1].state, .stopped)
        XCTAssertTrue(exec.inputs.isEmpty, "되살리기만으로는 아무것도 돌지 않는다")
        let resume = await flow.resume()
        XCTAssertEqual(resume, .accepted)
        now = await flow.snapshot()
        XCTAssertEqual(now.state, .paused)
        XCTAssertEqual(exec.inputs.map { $0.index }, [1])
    }

    func testRefusalSurvivesRestoreAndStaysEnded() async throws {
        let snap = FlowSnapshot(request: "x", state: .refused, steps: [
            StepRecord(index: 0, title: "a", state: .done, result: "r"),
            StepRecord(index: 1, title: "b", state: .refused, reason: "안 해요"),
        ])
        let flow = try StepFlow(restoring: snap, executor: Scripted())
        let redo = await flow.redo(from: 0)
        let resume = await flow.resume()
        XCTAssertEqual(redo, .rejected(.notAllowed(.refused)))
        XCTAssertEqual(resume, .rejected(.notAllowed(.refused)))
    }

    func testInconsistentOrUnknownSnapshotsAreNotRestored() throws {
        let done = StepRecord(index: 0, title: "a", state: .done, result: "r")
        let open = StepRecord(index: 1, title: "b")
        func restore(_ snap: FlowSnapshot) -> Error? {
            do { try snap.validate(); return nil } catch { return error }
        }
        XCTAssertEqual(restore(FlowSnapshot(version: 9, request: "x", steps: [open])) as? RestoreError, .unsupportedVersion(9))
        XCTAssertEqual(restore(FlowSnapshot(request: "x", steps: [])) as? RestoreError, .badShape)
        XCTAssertEqual(restore(FlowSnapshot(request: " ", steps: [open])) as? RestoreError, .badShape)
        XCTAssertEqual(restore(FlowSnapshot(request: "x", steps: [StepRecord(index: 3, title: "a")])) as? RestoreError, .badShape)
        // 멈춤인데 다음 단계가 비어 있지 않다
        XCTAssertEqual(restore(FlowSnapshot(request: "x", state: .paused, steps: [done, StepRecord(index: 1, title: "b", state: .done, result: "r")])) as? RestoreError, .inconsistent)
        // 끝났다면서 끝나지 않은 단계가 있다
        XCTAssertEqual(restore(FlowSnapshot(request: "x", state: .finished, steps: [done, open])) as? RestoreError, .inconsistent)
        // 첫 단계가 안 끝났는데 뒤 단계에 결과가 있다
        XCTAssertEqual(restore(FlowSnapshot(request: "x", state: .paused, steps: [StepRecord(index: 0, title: "a"), StepRecord(index: 1, title: "b", state: .done, result: "r")])) as? RestoreError, .inconsistent)
        // 거절 상태인데 거절한 단계가 없다
        XCTAssertEqual(restore(FlowSnapshot(request: "x", state: .refused, steps: [done, open])) as? RestoreError, .inconsistent)
        // 끝난 단계에 결과가 없다
        XCTAssertEqual(restore(FlowSnapshot(request: "x", state: .paused, steps: [StepRecord(index: 0, title: "a", state: .done), open])) as? RestoreError, .inconsistent)
        // 시작 전인데 단계가 끝나 있다
        XCTAssertEqual(restore(FlowSnapshot(request: "x", state: .ready, steps: [done, open])) as? RestoreError, .inconsistent)
        XCTAssertThrowsError(try StepFlow(restoring: FlowSnapshot(request: "x", state: .finished, steps: [done, open]), executor: Scripted()))
        XCTAssertThrowsError(try FlowSnapshot.decoded(from: Data("{\"nope\":1}".utf8)))
    }

    func testDecodingKeepsKoreanTextIntact() throws {
        let snap = FlowSnapshot(request: "한글 부탁 😀", state: .finished, steps: [
            StepRecord(index: 0, title: "설계", state: .done, result: "줄\n바꿈 \"따옴표\" \\ 역슬래시", handoff: "고침"),
        ])
        XCTAssertEqual(try FlowSnapshot.decoded(from: snap.encoded()), snap)
    }
}
