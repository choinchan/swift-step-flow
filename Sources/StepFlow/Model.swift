import Foundation

/// 흐름 전체의 상태
public enum FlowState: String, Codable, Sendable, CaseIterable {
    /// 아직 시작 전
    case ready
    /// 어떤 단계가 돌고 있다
    case running
    /// 한 단계가 끝나 사람의 확인을 기다린다(확인 모드)
    case paused
    /// 사람이 멈췄거나, 앱이 꺼졌다 켜졌다
    case stopped
    /// 모든 단계가 끝났다
    case finished
    /// 어떤 단계가 실패했다(다시 할 수 있다)
    case failed
    /// 어떤 단계가 거절했다(여기서 끝, 되돌릴 길 없음)
    case refused
}

/// 단계 하나의 상태
public enum StepState: String, Codable, Sendable, CaseIterable {
    case waiting, running, done, failed, refused, stopped
}

/// 단계가 끝난 뒤 어떻게 할지
public enum FlowMode: String, Codable, Sendable {
    /// 한 단계가 끝날 때마다 멈춘다. 보고, 고쳐서 넘긴다
    case confirm
    /// 끝까지 저절로 이어 간다. 실패·거절이 나오면 거기서 멈춘다
    case auto
}

/// 만들 때 정하는 단계 하나
public struct StepSpec: Codable, Equatable, Sendable {
    public var title: String
    /// 이 단계의 실행자에게 줄 지시(없어도 된다)
    public var instruction: String?

    public init(_ title: String, instruction: String? = nil) {
        self.title = title
        self.instruction = instruction
    }
}

public enum FlowLimits {
    public static let steps = 1...6
    public static let requestLimit = 20_000
    public static let extraLimit = 2_000
    public static let handoffLimit = 60_000
}

/// 단계 하나의 기록. 원래 결과(result)는 고친 글(handoff)이 있어도 그대로 남는다
public struct StepRecord: Codable, Equatable, Sendable, Identifiable {
    public var index: Int
    public var title: String
    public var instruction: String?
    public var state: StepState
    /// 실행자가 낸 원래 결과
    public var result: String?
    /// 사람이 고쳐서 다음 단계에 넘긴 글. 있으면 다음 단계는 result 대신 이것을 받는다
    public var handoff: String?
    /// 이 단계에만 덧붙인 말
    public var extra: String?
    /// 실패·거절의 까닭
    public var reason: String?

    public var id: Int { index }

    public init(index: Int, title: String, instruction: String? = nil, state: StepState = .waiting,
                result: String? = nil, handoff: String? = nil, extra: String? = nil, reason: String? = nil) {
        self.index = index
        self.title = title
        self.instruction = instruction
        self.state = state
        self.result = result
        self.handoff = handoff
        self.extra = extra
        self.reason = reason
    }

    /// 다음 단계가 받는 글: 고친 글이 있으면 그것, 없으면 원래 결과
    public var passedOn: String? { handoff ?? result }
}

/// 저장하고 되살릴 수 있는 흐름의 전부
public struct FlowSnapshot: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    public var request: String
    public var mode: FlowMode
    public var state: FlowState
    public var steps: [StepRecord]

    public init(version: Int = FlowSnapshot.currentVersion, request: String, mode: FlowMode = .confirm,
                state: FlowState = .ready, steps: [StepRecord]) {
        self.version = version
        self.request = request
        self.mode = mode
        self.state = state
        self.steps = steps
    }

    /// 아직 끝나지 않은 첫 단계
    public var firstOpenIndex: Int? { steps.firstIndex { $0.state != .done } }

    /// 확인을 기다리는 중이면, 사람이 '다음'을 눌렀을 때 돌 단계의 번호
    public var nextIndex: Int? { state == .paused ? firstOpenIndex : nil }

    /// 마지막으로 끝난 단계
    public var latestDone: StepRecord? { steps.last { $0.state == .done } }

    public var canStop: Bool { FlowTable.target(from: state, on: .stop) != nil }
    public var canResume: Bool { FlowTable.target(from: state, on: .resume) != nil }

    /// 이 단계부터 다시 할 수 있나: 거절·실행 중·시작 전이 아니고, 이 단계가 이미 시작됐고, 앞이 모두 끝났을 때
    public func canRedo(at index: Int) -> Bool {
        guard FlowTable.target(from: state, on: .redo) != nil, steps.indices.contains(index) else { return false }
        guard steps[index].state != .waiting else { return false }
        return steps[..<index].allSatisfy { $0.state == .done }
    }

    /// 저장된 값이 앞뒤가 맞는지 본다. 맞지 않으면 되살리지 않는다
    public func validate() throws {
        guard version == FlowSnapshot.currentVersion else { throw RestoreError.unsupportedVersion(version) }
        guard FlowLimits.steps.contains(steps.count),
              !request.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              steps.enumerated().allSatisfy({ $0.offset == $0.element.index }) else { throw RestoreError.badShape }
        let open = firstOpenIndex
        if let open {
            // 열린 단계 뒤는 모두 비어 있어야 한다
            for later in steps[(open + 1)...] where later.state != .waiting || later.result != nil || later.handoff != nil { throw RestoreError.inconsistent }
        }
        guard steps.allSatisfy({ $0.state != .done || $0.result != nil }) else { throw RestoreError.inconsistent }
        switch state {
        case .ready:
            guard steps.allSatisfy({ $0.state == .waiting }) else { throw RestoreError.inconsistent }
        case .running:
            guard let open, steps[open].state == .running else { throw RestoreError.inconsistent }
        case .paused:
            guard let open, open > 0, steps[open].state == .waiting else { throw RestoreError.inconsistent }
        case .stopped:
            guard let open, steps[open].state == .stopped || (open > 0 && steps[open].state == .waiting) else { throw RestoreError.inconsistent }
        case .failed:
            guard let open, steps[open].state == .failed else { throw RestoreError.inconsistent }
        case .refused:
            guard let open, steps[open].state == .refused else { throw RestoreError.inconsistent }
        case .finished:
            guard open == nil else { throw RestoreError.inconsistent }
        }
    }

    /// JSON 으로 저장
    public func encoded() throws -> Data {
        let coder = JSONEncoder()
        coder.outputFormatting = [.sortedKeys]
        return try coder.encode(self)
    }

    /// JSON 에서 읽는다. 앞뒤가 맞는지도 본다
    public static func decoded(from data: Data) throws -> FlowSnapshot {
        let snapshot = try JSONDecoder().decode(FlowSnapshot.self, from: data)
        try snapshot.validate()
        return snapshot
    }
}

public enum SetupError: Error, Equatable {
    case emptyRequest
    case requestTooLong
    case stepCount(Int)
}

public enum RestoreError: Error, Equatable {
    case unsupportedVersion(Int)
    case badShape
    case inconsistent
}

/// 호출 결과: 해냈거나, 까닭과 함께 거절됐다. 거절은 아무것도 바꾸지 않는다
public enum Response: Equatable, Sendable {
    case accepted
    case rejected(Rejection)
}

public enum Rejection: Equatable, Sendable {
    /// 이 상태에서는 할 수 없다
    case notAllowed(FlowState)
    /// 사람이 본 단계 번호와 지금 단계 번호가 다르다(이미 넘어갔다)
    case stale(expected: Int, actual: Int)
    /// 그 단계부터 다시 할 수 없다
    case badIndex
    /// 고친 글이 비었다
    case emptyHandoff
    /// 글이 너무 길다
    case tooLong
}
