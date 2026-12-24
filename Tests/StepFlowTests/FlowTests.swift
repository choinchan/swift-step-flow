import XCTest
@testable import StepFlow

final class FlowTests: XCTestCase {
    // MARK: 만들기

    func testSetupRules() {
        let exec = Scripted()
        XCTAssertThrowsError(try StepFlow(request: "  ", steps: steps(2), executor: exec)) { XCTAssertEqual($0 as? SetupError, .emptyRequest) }
        XCTAssertThrowsError(try StepFlow(request: "a", steps: [], executor: exec)) { XCTAssertEqual($0 as? SetupError, .stepCount(0)) }
        XCTAssertThrowsError(try StepFlow(request: "a", steps: steps(6) + [StepSpec("일곱째")], executor: exec)) { XCTAssertEqual($0 as? SetupError, .stepCount(7)) }
        XCTAssertThrowsError(try StepFlow(request: String(repeating: "가", count: 20_001), steps: steps(1), executor: exec)) { XCTAssertEqual($0 as? SetupError, .requestTooLong) }
        XCTAssertNoThrow(try StepFlow(request: "a", steps: steps(1), executor: exec))
        XCTAssertNoThrow(try StepFlow(request: "a", steps: steps(6), executor: exec))
    }

    func testNothingRunsBeforeStart() async throws {
        let (flow, exec) = try makeFlow()
        let snap = await flow.snapshot()
        XCTAssertEqual(snap.state, .ready)
        XCTAssertTrue(snap.steps.allSatisfy { $0.state == .waiting })
        XCTAssertTrue(exec.inputs.isEmpty)
        let early = await flow.next(expecting: 1)
        XCTAssertEqual(early, .rejected(.notAllowed(.ready)))
    }

    // MARK: 확인 모드와 자동 모드

    func testConfirmModeStopsAfterEveryStep() async throws {
        let (flow, exec) = try makeFlow(3)
        await flow.start()
        var snap = await flow.snapshot()
        XCTAssertEqual(snap.state, .paused)
        XCTAssertEqual(snap.nextIndex, 1)
        XCTAssertEqual(exec.inputs.count, 1)
        let second = await flow.next(expecting: 1)
        XCTAssertEqual(second, .accepted)
        snap = await flow.snapshot()
        XCTAssertEqual(snap.state, .paused)
        XCTAssertEqual(snap.nextIndex, 2)
        await flow.next(expecting: 2)
        snap = await flow.snapshot()
        XCTAssertEqual(snap.state, .finished)
        XCTAssertEqual(snap.steps.map { $0.result }, ["결과0", "결과1", "결과2"])
        XCTAssertEqual(exec.inputs.map { $0.previous }, [nil, "결과0", "결과1"])
        XCTAssertEqual(exec.inputs.map { $0.count }, [3, 3, 3])
    }

    func testAutoModeRunsToTheEndInOneCall() async throws {
        let (flow, exec) = try makeFlow(4, mode: .auto)
        await flow.start()
        let snap = await flow.snapshot()
        XCTAssertEqual(snap.state, .finished)
        XCTAssertEqual(exec.inputs.map { $0.index }, [0, 1, 2, 3])
    }

    func testAutoModeStopsAtAFailure() async throws {
        let exec = Scripted { $0.index == 1 ? .failed("연결이 끊겼어요") : .done("결과\($0.index)") }
        let (flow, _) = try makeFlow(3, mode: .auto, exec)
        await flow.start()
        let snap = await flow.snapshot()
        XCTAssertEqual(snap.state, .failed)
        XCTAssertEqual(snap.steps[1].state, .failed)
        XCTAssertEqual(snap.steps[1].reason, "연결이 끊겼어요")
        XCTAssertEqual(snap.steps[2].state, .waiting)
        XCTAssertEqual(exec.inputs.count, 2)
    }

    func testSwitchingToAutoMidwayTakesEffectForTheNextStep() async throws {
        let (flow, exec) = try await paused(4)
        await flow.setMode(.auto)
        await flow.next(expecting: 1)
        let snap = await flow.snapshot()
        XCTAssertEqual(snap.state, .finished)
        XCTAssertEqual(exec.inputs.count, 4)
    }

    // MARK: 고쳐 넘기기와 덧붙임

    func testEditedTextGoesToTheNextStepAndTheOriginalStays() async throws {
        let (flow, exec) = try await paused(3)
        await flow.next(expecting: 1, handoff: "내가 고친 글")
        let snap = await flow.snapshot()
        XCTAssertEqual(exec.inputs[1].previous, "내가 고친 글")
        XCTAssertTrue(exec.inputs[1].previousEdited)
        XCTAssertEqual(snap.steps[0].result, "결과0", "원래 결과는 남는다")
        XCTAssertEqual(snap.steps[0].handoff, "내가 고친 글")
        // 다음 단계는 안 고쳤으니 원래 결과를 그대로 받는다
        await flow.next(expecting: 2)
        XCTAssertEqual(exec.inputs[2].previous, "결과1")
        XCTAssertFalse(exec.inputs[2].previousEdited)
    }

    func testSendingTheOriginalUnchangedIsNotAnEdit() async throws {
        let (flow, exec) = try await paused(2)
        await flow.next(expecting: 1, handoff: "결과0")
        let snap = await flow.snapshot()
        XCTAssertNil(snap.steps[0].handoff)
        XCTAssertFalse(exec.inputs[1].previousEdited)
    }

    func testBlankOrHugeEditsAreRejectedWithoutChange() async throws {
        let (flow, exec) = try await paused(2)
        let before = await flow.snapshot()
        let blank = await flow.next(expecting: 1, handoff: "   \n")
        XCTAssertEqual(blank, .rejected(.emptyHandoff))
        let huge = await flow.next(expecting: 1, handoff: String(repeating: "가", count: 60_001))
        XCTAssertEqual(huge, .rejected(.tooLong))
        let longExtra = await flow.next(expecting: 1, extra: String(repeating: "가", count: 2_001))
        XCTAssertEqual(longExtra, .rejected(.tooLong))
        let after = await flow.snapshot()
        XCTAssertEqual(before, after)
        XCTAssertEqual(exec.inputs.count, 1)
    }

    func testExtraWordsReachOnlyTheNextStep() async throws {
        let (flow, exec) = try await paused(3)
        await flow.next(expecting: 1, extra: "  표로 써 줘  ")
        await flow.next(expecting: 2)
        XCTAssertNil(exec.inputs[0].extra)
        XCTAssertEqual(exec.inputs[1].extra, "표로 써 줘")
        XCTAssertNil(exec.inputs[2].extra)
        let snap = await flow.snapshot()
        XCTAssertEqual(snap.steps[1].extra, "표로 써 줘")
        XCTAssertNil(snap.steps[2].extra)
    }

    func testInstructionAndRequestAreHandedToTheExecutor() async throws {
        let exec = Scripted()
        let flow = try StepFlow(request: "보고서를 써 줘", steps: [StepSpec("설계", instruction: "나눠서 적어요"), StepSpec("실행")], executor: exec)
        await flow.start()
        XCTAssertEqual(exec.inputs[0].request, "보고서를 써 줘")
        XCTAssertEqual(exec.inputs[0].instruction, "나눠서 적어요")
        XCTAssertEqual(exec.inputs[0].title, "설계")
    }

    // MARK: 두 번 누르기

    func testHundredConcurrentNextPressesRunOneStep() async throws {
        for slow in [false, true] {
            let exec = Scripted { input in
                if slow { try? await Task.sleep(nanoseconds: 20_000_000) }
                return .done("결과\(input.index)")
            }
            let (flow, _) = try await paused(3, exec)
            let accepted = await withTaskGroup(of: Response.self, returning: Int.self) { group in
                for _ in 0..<100 { group.addTask { await flow.next(expecting: 1) } }
                var count = 0
                for await response in group where response == .accepted { count += 1 }
                return count
            }
            XCTAssertEqual(accepted, 1, "slow=\(slow)")
            XCTAssertEqual(exec.inputs.map { $0.index }, [0, 1], "slow=\(slow)")
            let snap = await flow.snapshot()
            XCTAssertEqual(snap.state, .paused)
            XCTAssertEqual(snap.nextIndex, 2)
        }
    }

    func testAStaleNumberIsRejected() async throws {
        let (flow, exec) = try await paused(3)
        await flow.next(expecting: 1)
        let again = await flow.next(expecting: 1)
        XCTAssertEqual(again, .rejected(.stale(expected: 1, actual: 2)))
        XCTAssertEqual(exec.inputs.count, 2)
    }

    // MARK: 이 단계부터 다시

    func testRedoClearsEverythingBehindButKeepsTheEarlierEdit() async throws {
        let (flow, exec) = try await paused(4)
        await flow.next(expecting: 1, handoff: "고친 0", extra: "덧 1")
        await flow.next(expecting: 2, handoff: "고친 1", extra: "덧 2")
        var snap = await flow.snapshot()
        XCTAssertEqual(snap.steps[2].result, "결과2")
        XCTAssertEqual(snap.nextIndex, 3)

        let redo = await flow.redo(from: 1, extra: "다시 덧")
        XCTAssertEqual(redo, .accepted)
        snap = await flow.snapshot()
        XCTAssertEqual(snap.state, .paused)
        XCTAssertEqual(snap.steps[0].handoff, "고친 0", "앞 단계의 고친 글은 남는다")
        XCTAssertEqual(snap.steps[0].result, "결과0")
        XCTAssertEqual(snap.steps[1].state, .done)
        XCTAssertNil(snap.steps[1].handoff, "이 단계의 고친 글은 지워진다")
        XCTAssertEqual(snap.steps[1].extra, "다시 덧")
        XCTAssertEqual(snap.steps[2].state, .waiting)
        XCTAssertNil(snap.steps[2].result)
        XCTAssertNil(snap.steps[2].handoff)
        XCTAssertNil(snap.steps[2].extra)
        XCTAssertEqual(snap.steps[3].state, .waiting)
        // 다시 돈 단계는 앞의 고친 글을 받았다
        let last = exec.inputs.last
        XCTAssertEqual(last?.index, 1)
        XCTAssertEqual(last?.previous, "고친 0")
        XCTAssertEqual(last?.extra, "다시 덧")
    }

    func testRedoFromTheFirstStepClearsAll() async throws {
        let (flow, _) = try await paused(3)
        await flow.next(expecting: 1, handoff: "고침")
        let redo = await flow.redo(from: 0)
        XCTAssertEqual(redo, .accepted)
        let snap = await flow.snapshot()
        XCTAssertEqual(snap.nextIndex, 1)
        XCTAssertNil(snap.steps[0].handoff)
        XCTAssertNil(snap.steps[1].result)
    }

    func testRedoAfterFinishedAndRejections() async throws {
        let (flow, _) = try makeFlow(2, mode: .auto)
        let early = await flow.redo(from: 0)
        XCTAssertEqual(early, .rejected(.notAllowed(.ready)))
        await flow.start()
        let tooFar = await flow.redo(from: 2)
        XCTAssertEqual(tooFar, .rejected(.badIndex))
        let negative = await flow.redo(from: -1)
        XCTAssertEqual(negative, .rejected(.badIndex))
        let ok = await flow.redo(from: 1, extra: "더 짧게")
        XCTAssertEqual(ok, .accepted)
        let snap = await flow.snapshot()
        XCTAssertEqual(snap.state, .finished)
    }

    func testRedoOfAStepThatNeverStartedIsRejected() async throws {
        let (flow, _) = try await paused(3)
        let before = await flow.snapshot()
        let response = await flow.redo(from: 1)
        XCTAssertEqual(response, .rejected(.badIndex))
        let after = await flow.snapshot()
        XCTAssertEqual(before, after)
    }

    func testRedoFromAFailedStepIsAllowed() async throws {
        let calls = Counter()
        let exec = Scripted { input in
            if input.index == 1, await calls.bump() == 1 { return .failed("끊김") }
            return .done("결과\(input.index)")
        }
        let (flow, _) = try makeFlow(2, mode: .auto, exec)
        await flow.start()
        var snap = await flow.snapshot()
        XCTAssertEqual(snap.state, .failed)
        let response = await flow.redo(from: 1, extra: "한 번 더")
        XCTAssertEqual(response, .accepted)
        snap = await flow.snapshot()
        XCTAssertEqual(snap.state, .finished)
        XCTAssertEqual(snap.steps[1].result, "결과1")
        XCTAssertNil(snap.steps[1].reason)
    }

    // MARK: 거절

    func testRefusalEndsEverything() async throws {
        let exec = Scripted { $0.index == 1 ? .refused("답하지 않아요") : .done("결과\($0.index)") }
        let (flow, _) = try await paused(3, exec)
        await flow.next(expecting: 1)
        let snap = await flow.snapshot()
        XCTAssertEqual(snap.state, .refused)
        XCTAssertEqual(snap.steps[1].state, .refused)
        XCTAssertEqual(snap.steps[1].reason, "답하지 않아요")

        let blocked: [Response] = [
            await flow.start(),
            await flow.next(expecting: 1),
            await flow.next(expecting: 2),
            await flow.resume(),
            await flow.redo(from: 0),
            await flow.redo(from: 1),
            await flow.stop(),
        ]
        for response in blocked { XCTAssertEqual(response, .rejected(.notAllowed(.refused))) }
        let after = await flow.snapshot()
        XCTAssertEqual(after, snap, "거절 뒤에는 아무것도 바뀌지 않는다")
        XCTAssertFalse(after.canRedo(at: 0))
        XCTAssertFalse(after.canResume)
        XCTAssertFalse(after.canStop)
    }

    // MARK: 멈추기와 이어 하기

    func testStopWhileRunningDiscardsTheLateResult() async throws {
        let gate = Gate()
        let calls = Counter()
        let exec = Scripted { input in
            if await calls.bump() == 1 { await gate.wait() }
            return .done("결과\(input.index)")
        }
        let (flow, _) = try makeFlow(3, exec)
        let running = Task { await flow.start() }
        let started = await waitUntil { exec.inputs.count == 1 }
        XCTAssertTrue(started)
        var snap = await flow.snapshot()
        XCTAssertEqual(snap.state, .running)

        let stopped = await flow.stop()
        XCTAssertEqual(stopped, .accepted)
        snap = await flow.snapshot()
        XCTAssertEqual(snap.state, .stopped)
        XCTAssertEqual(snap.steps[0].state, .stopped)

        await gate.open()
        _ = await running.value
        snap = await flow.snapshot()
        XCTAssertEqual(snap.state, .stopped, "늦게 돌아온 결과는 버려진다")
        XCTAssertNil(snap.steps[0].result)

        let again = await flow.resume()
        XCTAssertEqual(again, .accepted)
        snap = await flow.snapshot()
        XCTAssertEqual(snap.state, .paused)
        XCTAssertEqual(snap.steps[0].result, "결과0")
        XCTAssertEqual(exec.inputs.count, 2)
    }

    func testStopWhilePausedAndResumeContinuesFromTheOpenStep() async throws {
        let (flow, exec) = try await paused(3)
        let stop = await flow.stop()
        XCTAssertEqual(stop, .accepted)
        var snap = await flow.snapshot()
        XCTAssertEqual(snap.state, .stopped)
        let blocked = await flow.next(expecting: 1)
        XCTAssertEqual(blocked, .rejected(.notAllowed(.stopped)))
        let resume = await flow.resume()
        XCTAssertEqual(resume, .accepted)
        snap = await flow.snapshot()
        XCTAssertEqual(snap.nextIndex, 2)
        XCTAssertEqual(exec.inputs.map { $0.index }, [0, 1], "끝난 단계는 다시 하지 않는다")
    }

    func testStopAndResumeAreRejectedWhenNothingToStopOrResume() async throws {
        let (flow, _) = try makeFlow()
        let idleStop = await flow.stop()
        XCTAssertEqual(idleStop, .rejected(.notAllowed(.ready)))
        let idleResume = await flow.resume()
        XCTAssertEqual(idleResume, .rejected(.notAllowed(.ready)))
        let (done, _) = try makeFlow(1)
        await done.start()
        let finishedStop = await done.stop()
        XCTAssertEqual(finishedStop, .rejected(.notAllowed(.finished)))
    }

    func testFailureThenResumeRetriesOnlyThatStep() async throws {
        let calls = Counter()
        let exec = Scripted { input in
            if input.index == 1, await calls.bump() == 1 { return .failed(nil) }
            return .done("결과\(input.index)")
        }
        let (flow, _) = try await paused(3, exec)
        await flow.next(expecting: 1)
        var snap = await flow.snapshot()
        XCTAssertEqual(snap.state, .failed)
        let resume = await flow.resume()
        XCTAssertEqual(resume, .accepted)
        snap = await flow.snapshot()
        XCTAssertEqual(snap.state, .paused)
        XCTAssertEqual(snap.steps[1].result, "결과1")
        XCTAssertEqual(exec.inputs.map { $0.index }, [0, 1, 1])
    }

    // MARK: 알림

    /// 첫 누름으로 단계가 넘어가 다시 멈춘 뒤에야 두 번째 누름이 닿아도, 그때 보던 번호라서 거절된다
    func testALateSecondPressDoesNotSkipAStep() async throws {
        let executor = Scripted()
        let flow = try StepFlow(request: "부탁", steps: steps(3), executor: executor)
        await flow.start()
        let before = await flow.snapshot()
        let shown = try XCTUnwrap(before.nextIndex)
        let first = await flow.next(expecting: shown, handoff: "고친 글")
        let second = await flow.next(expecting: shown, handoff: "고친 글")
        XCTAssertEqual(first, .accepted)
        XCTAssertEqual(second, .rejected(.stale(expected: 1, actual: 2)))
        let snap = await flow.snapshot()
        XCTAssertEqual(snap.state, .paused)
        XCTAssertNil(snap.steps[1].handoff, "1단계용으로 고친 글이 2단계에 붙으면 안 된다")
        XCTAssertEqual(executor.inputs.count, 2)
    }

    func testListenersEndWhenTheFlowIsGone() async throws {
        var flow: StepFlow? = try StepFlow(request: "부탁", steps: steps(1), executor: Scripted())
        let stream = await flow!.updates()
        flow = nil
        let ended = expectation(description: "for await 가 끝난다")
        Task {
            for await _ in stream {}
            ended.fulfill()
        }
        await fulfillment(of: [ended], timeout: 5)
    }

    func testUpdatesReportEachStateChange() async throws {
        let (flow, _) = try makeFlow(2)
        let stream = await flow.updates()
        await flow.start()
        await flow.next(expecting: 1)
        var seen: [FlowState] = []
        for await snap in stream {
            seen.append(snap.state)
            if snap.state == .finished { break }
        }
        XCTAssertEqual(seen.first, .ready)
        XCTAssertTrue(seen.contains(.running))
        XCTAssertTrue(seen.contains(.paused))
        XCTAssertEqual(seen.last, .finished)
    }
}

/// 몇 번째 부름인지 세는 것
actor Counter {
    private var count = 0
    func bump() -> Int {
        count += 1
        return count
    }
}
