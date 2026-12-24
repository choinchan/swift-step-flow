import SwiftUI
import StepFlow

/// 화면이 부르는 일들. 클로저라서 StepFlow 없이도 화면만 따로 쓰고 시험할 수 있다
public struct StepFlowActions {
    public var start: () -> Void
    public var next: (_ handoff: String?, _ extra: String?) -> Void
    public var resume: () -> Void
    public var redo: (_ index: Int, _ extra: String?) -> Void
    public var stop: () -> Void
    public var setMode: (FlowMode) -> Void

    public init(start: @escaping () -> Void = {}, next: @escaping (String?, String?) -> Void = { _, _ in },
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
    public let flow: StepFlow

    public init(flow: StepFlow, initial: FlowSnapshot) {
        self.flow = flow
        self.snapshot = initial
        Task { [weak self] in
            let stream = await flow.updates()
            for await next in stream {
                guard let self else { return }
                self.snapshot = next
            }
        }
    }

    /// 화면의 단추를 StepFlow 에 잇는다. '다음'은 화면에 보이던 단계 번호를 함께 보낸다
    public var actions: StepFlowActions {
        let flow = self.flow
        let shown = { [weak self] in self?.snapshot.nextIndex }
        return StepFlowActions(
            start: { Task { await flow.start() } },
            next: { handoff, extra in
                guard let index = shown() else { return }
                Task { await flow.next(expecting: index, handoff: handoff, extra: extra) }
            },
            resume: { Task { await flow.resume() } },
            redo: { index, extra in Task { await flow.redo(from: index, extra: extra) } },
            stop: { Task { await flow.stop() } },
            setMode: { mode in Task { await flow.setMode(mode) } })
    }
}
