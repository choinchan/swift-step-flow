import SwiftUI
import StepFlow

/// 화면이 부르는 일들. 클로저라서 StepFlow 없이도 화면만 따로 쓰고 시험할 수 있다
public struct StepFlowActions {
    public var start: () -> Void
    /// index 는 단추를 그릴 때 화면에 보이던 '다음 단계'의 번호(0부터)
    public var next: (_ index: Int, _ handoff: String?, _ extra: String?) -> Void
    public var resume: () -> Void
    public var redo: (_ index: Int, _ extra: String?) -> Void
    public var stop: () -> Void
    public var setMode: (FlowMode) -> Void

    public init(start: @escaping () -> Void = {}, next: @escaping (Int, String?, String?) -> Void = { _, _, _ in },
                resume: @escaping () -> Void = {}, redo: @escaping (Int, String?) -> Void = { _, _ in },
                stop: @escaping () -> Void = {}, setMode: @escaping (FlowMode) -> Void = { _ in }) {
        self.start = start
        self.next = next
        self.resume = resume
        self.redo = redo
        self.stop = stop
        self.setMode = setMode
    }
}

/// StepFlow 를 화면에 잇는다. 바뀔 때마다 snapshot 이 갱신된다
@MainActor
public final class StepFlowStore: ObservableObject {
    @Published public private(set) var snapshot: FlowSnapshot
    /// 마지막 누름이 거절된 까닭. 흐름이 다음에 바뀌면 지워진다
    @Published public private(set) var rejection: Rejection?
    public let flow: StepFlow
    private var listening: Task<Void, Never>?

    public init(flow: StepFlow, initial: FlowSnapshot) {
        self.flow = flow
        self.snapshot = initial
        listening = Task { [weak self] in
            let stream = await flow.updates()
            for await next in stream {
                guard let self else { return }
                self.snapshot = next
                self.rejection = nil
            }
        }
    }

    deinit { listening?.cancel() }

    /// 화면의 단추를 StepFlow 에 잇는다. '다음'의 번호는 여기서 새로 읽지 않는다.
    /// 여기서 읽으면 그 사이 넘어간 단계의 번호가 되어, 두 번째 누름이 한 단계를 더 넘긴다
    public var actions: StepFlowActions {
        StepFlowActions(
            start: { [weak self] in self?.send { await $0.start() } },
            next: { [weak self] index, handoff, extra in
                self?.send { await $0.next(expecting: index, handoff: handoff, extra: extra) }
            },
            resume: { [weak self] in self?.send { await $0.resume() } },
            redo: { [weak self] index, extra in self?.send { await $0.redo(from: index, extra: extra) } },
            stop: { [weak self] in self?.send { await $0.stop() } },
            setMode: { [flow] mode in Task { await flow.setMode(mode) } })
    }

    private func send(_ press: @escaping @Sendable (StepFlow) async -> Response) {
        Task { [weak self, flow] in
            let response = await press(flow)
            if case .rejected(let why) = response { self?.rejection = why }
        }
    }
}
