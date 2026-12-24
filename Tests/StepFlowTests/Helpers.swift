import Foundation
import XCTest
@testable import StepFlow

/// 받은 입력을 적어 두고, 정해 둔 대로 답하는 실행자
final class Scripted: StepExecutor, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [StepInput] = []
    private let behavior: @Sendable (StepInput) async -> StepOutcome

    init(_ behavior: @escaping @Sendable (StepInput) async -> StepOutcome = { .done("결과\($0.index)") }) {
        self.behavior = behavior
    }

    private func record(_ input: StepInput) {
        lock.lock()
        log.append(input)
        lock.unlock()
    }

    var inputs: [StepInput] {
        lock.lock()
        defer { lock.unlock() }
        return log
    }

    func run(_ input: StepInput) async -> StepOutcome {
        record(input)
        return await behavior(input)
    }
}

/// 열기 전까지 기다리게 하는 문
actor Gate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        let all = waiters
        waiters = []
        for waiter in all { waiter.resume() }
    }
}

func steps(_ count: Int) -> [StepSpec] {
    let names = ["설계", "실행", "검토", "정리", "배포", "회고"]
    return (0..<count).map { StepSpec(names[$0]) }
}

func waitUntil(timeout: Double = 5, _ condition: @escaping () async -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(timeout)
    while Date() < end {
        if await condition() { return true }
        try? await Task.sleep(nanoseconds: 5_000_000)
    }
    return await condition()
}

func makeFlow(_ count: Int = 3, mode: FlowMode = .confirm, _ executor: Scripted = Scripted()) throws -> (StepFlow, Scripted) {
    (try StepFlow(request: "부탁 하나", steps: steps(count), mode: mode, executor: executor), executor)
}

/// 확인 모드에서 첫 단계를 돌려 '멈춤' 상태로 만든다
func paused(_ count: Int = 3, _ executor: Scripted = Scripted()) async throws -> (StepFlow, Scripted) {
    let made = try makeFlow(count, executor)
    await made.0.start()
    return made
}
