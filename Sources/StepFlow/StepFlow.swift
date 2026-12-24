import Foundation

/// 여러 단계로 이어지는 일을 단계마다 멈춰, 사람이 보고 고친 뒤 다음으로 넘기는 상태 기계.
/// 모든 호출은 actor 안에서 차례로 처리된다. 상태를 바꾸는 일은 첫 await 앞에서 끝내므로,
/// 같은 단추를 동시에 여러 번 눌러도 한 번만 받아들여진다.
public actor StepFlow {
    private var snap: FlowSnapshot
    private let executor: any StepExecutor
    /// 멈추거나 다시 시작할 때마다 올린다. 옛 번호로 돌아온 결과는 버린다
    private var epoch = 0
    private var current: Task<StepOutcome, Never>?
    private var listeners: [UUID: AsyncStream<FlowSnapshot>.Continuation] = [:]

    public init(request: String, steps: [StepSpec], mode: FlowMode = .confirm, executor: any StepExecutor) throws {
        let trimmed = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw SetupError.emptyRequest }
        guard request.count <= FlowLimits.requestLimit else { throw SetupError.requestTooLong }
        guard FlowLimits.steps.contains(steps.count) else { throw SetupError.stepCount(steps.count) }
        self.snap = FlowSnapshot(request: request, mode: mode, state: .ready, steps: steps.enumerated().map {
            StepRecord(index: $0.offset, title: $0.element.title, instruction: $0.element.instruction)
        })
        self.executor = executor
    }

    /// 저장해 둔 것에서 되살린다. 돌던 중에 꺼졌다면 그 단계에서 멈춘 것으로 본다
    public init(restoring saved: FlowSnapshot, executor: any StepExecutor) throws {
        try saved.validate()
        var restored = saved
        if restored.state == .running, let open = restored.firstOpenIndex {
            restored.steps[open].state = .stopped
            restored.state = FlowTable.target(from: .running, on: .stop) ?? .stopped
        }
        self.snap = restored
        self.executor = executor
    }

    /// 흐름이 사라지면 듣고 있던 쪽의 for await 도 끝난다
    deinit {
        for continuation in listeners.values { continuation.finish() }
    }

    // MARK: 읽기

    public func snapshot() -> FlowSnapshot { snap }

    /// 바뀔 때마다 지금 모습을 받는다(처음에 한 번 바로 온다)
    public func updates() -> AsyncStream<FlowSnapshot> {
        let id = UUID()
        var made: AsyncStream<FlowSnapshot>.Continuation?
        let stream = AsyncStream<FlowSnapshot>(bufferingPolicy: .bufferingNewest(64)) { made = $0 }
        guard let continuation = made else { return stream }
        continuation.onTermination = { [weak self] _ in
            Task { await self?.dropListener(id) }
        }
        listeners[id] = continuation
        continuation.yield(snap)
        return stream
    }

    private func dropListener(_ id: UUID) { listeners[id] = nil }

    private func publish() {
        for continuation in listeners.values { continuation.yield(snap) }
    }

    // MARK: 하는 일

    /// 처음 단계를 시작한다. 확인 모드면 첫 단계가 끝나는 곳에서, 자동 모드면 끝까지 가서 돌아온다
    @discardableResult
    public func start() async -> Response {
        guard FlowTable.target(from: snap.state, on: .begin) != nil else { return .rejected(.notAllowed(snap.state)) }
        apply(.begin)
        epoch += 1
        begin(0)
        publish()
        await drive(from: 0, epoch: epoch)
        return .accepted
    }

    /// 다음 단계로 넘긴다.
    /// - Parameters:
    ///   - index: 사람이 눈으로 본 '다음 단계'의 번호(0부터). 그 사이 바뀌었으면 거절한다.
    ///   - handoff: 앞 단계 결과를 고친 글. 원래 결과는 그대로 남는다.
    ///   - extra: 다음 단계에만 덧붙일 말
    @discardableResult
    public func next(expecting index: Int, handoff: String? = nil, extra: String? = nil) async -> Response {
        guard snap.state == .paused, let open = snap.firstOpenIndex else { return .rejected(.notAllowed(snap.state)) }
        guard index == open else { return .rejected(.stale(expected: index, actual: open)) }
        var edited: String?
        if let handoff {
            guard !handoff.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .rejected(.emptyHandoff) }
            guard handoff.count <= FlowLimits.handoffLimit else { return .rejected(.tooLong) }
            edited = handoff == snap.steps[open - 1].result ? nil : handoff
        }
        guard tooLong(extra) == false else { return .rejected(.tooLong) }
        if let edited { snap.steps[open - 1].handoff = edited }
        snap.steps[open].extra = clean(extra)
        apply(.proceed)
        epoch += 1
        begin(open)
        publish()
        await drive(from: open, epoch: epoch)
        return .accepted
    }

    /// 멈췄거나 실패한 곳에서 이어 한다(끝난 단계는 다시 하지 않는다)
    @discardableResult
    public func resume() async -> Response {
        guard FlowTable.target(from: snap.state, on: .resume) != nil, let open = snap.firstOpenIndex else {
            return .rejected(.notAllowed(snap.state))
        }
        apply(.resume)
        epoch += 1
        begin(open)
        publish()
        await drive(from: open, epoch: epoch)
        return .accepted
    }

    /// 이 단계부터 다시 한다. 이 단계와 뒤 단계의 결과·고친 글·덧붙인 말은 지워지고, 이 단계에는 새 덧붙임만 남는다.
    /// 앞 단계가 넘긴 글(고친 글 포함)은 그대로 쓴다.
    @discardableResult
    public func redo(from index: Int, extra: String? = nil) async -> Response {
        guard FlowTable.target(from: snap.state, on: .redo) != nil else { return .rejected(.notAllowed(snap.state)) }
        guard snap.canRedo(at: index) else { return .rejected(.badIndex) }
        guard tooLong(extra) == false else { return .rejected(.tooLong) }
        let words = clean(extra)
        for i in index..<snap.steps.count {
            snap.steps[i].state = .waiting
            snap.steps[i].result = nil
            snap.steps[i].handoff = nil
            snap.steps[i].reason = nil
            snap.steps[i].extra = i == index ? words : nil
        }
        apply(.redo)
        epoch += 1
        begin(index)
        publish()
        await drive(from: index, epoch: epoch)
        return .accepted
    }

    /// 멈춘다. 돌고 있던 단계는 취소하고, 늦게 돌아오는 결과는 버린다
    @discardableResult
    public func stop() -> Response {
        guard FlowTable.target(from: snap.state, on: .stop) != nil else { return .rejected(.notAllowed(snap.state)) }
        if snap.state == .running {
            epoch += 1
            current?.cancel()
            current = nil
            if let open = snap.firstOpenIndex, snap.steps[open].state == .running {
                snap.steps[open].state = .stopped
                snap.steps[open].result = nil
            }
        }
        apply(.stop)
        publish()
        return .accepted
    }

    /// 단계가 끝난 뒤 멈출지 이어 갈지. 지금 도는 단계가 끝날 때부터 적용된다
    public func setMode(_ mode: FlowMode) {
        guard snap.mode != mode else { return }
        snap.mode = mode
        publish()
    }

    // MARK: 안쪽

    private func apply(_ event: FlowEvent) {
        if let to = FlowTable.target(from: snap.state, on: event) { snap.state = to }
    }

    private func begin(_ index: Int) {
        snap.steps[index].state = .running
        snap.steps[index].result = nil
        snap.steps[index].reason = nil
    }

    private func tooLong(_ extra: String?) -> Bool {
        (extra?.trimmingCharacters(in: .whitespacesAndNewlines).count ?? 0) > FlowLimits.extraLimit
    }

    /// 앞뒤 공백을 걷고, 비었으면 없는 것으로 본다
    private func clean(_ extra: String?) -> String? {
        guard let trimmed = extra?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    private func input(for index: Int) -> StepInput {
        let step = snap.steps[index]
        let before = index > 0 ? snap.steps[index - 1] : nil
        return StepInput(request: snap.request, index: index, count: snap.steps.count, title: step.title,
                         instruction: step.instruction, previous: before?.passedOn,
                         previousEdited: before?.handoff != nil, extra: step.extra)
    }

    private func drive(from first: Int, epoch mine: Int) async {
        var index = first
        while true {
            let job = input(for: index)
            let executor = self.executor
            let task = Task { await executor.run(job) }
            current = task
            let outcome = await task.value
            // 그 사이 멈췄거나 다시 시작했으면 이 결과는 버린다
            guard epoch == mine else { return }
            current = nil
            switch outcome {
            case .done(let text):
                snap.steps[index].state = .done
                snap.steps[index].result = text
                if index == snap.steps.count - 1 {
                    apply(.doneLast)
                    publish()
                    return
                }
                if snap.mode == .auto {
                    apply(.doneAuto)
                    index += 1
                    begin(index)
                    publish()
                    continue
                }
                apply(.doneMore)
                publish()
                return
            case .failed(let why):
                snap.steps[index].state = .failed
                snap.steps[index].reason = why
                apply(.fail)
                publish()
                return
            case .refused(let why):
                snap.steps[index].state = .refused
                snap.steps[index].reason = why
                apply(.refuse)
                publish()
                return
            }
        }
    }
}
