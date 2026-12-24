/// 한 단계가 받는 것
public struct StepInput: Equatable, Sendable {
    /// 처음 부탁
    public var request: String
    /// 0부터 센 단계 번호
    public var index: Int
    public var count: Int
    public var title: String
    public var instruction: String?
    /// 앞 단계가 넘긴 글. 사람이 고쳤으면 고친 글
    public var previous: String?
    /// previous 가 사람이 고친 글인가
    public var previousEdited: Bool
    /// 이 단계에만 덧붙인 말
    public var extra: String?

    public init(request: String, index: Int, count: Int, title: String, instruction: String? = nil,
                previous: String? = nil, previousEdited: Bool = false, extra: String? = nil) {
        self.request = request
        self.index = index
        self.count = count
        self.title = title
        self.instruction = instruction
        self.previous = previous
        self.previousEdited = previousEdited
        self.extra = extra
    }
}

/// 실행자가 돌려주는 것
public enum StepOutcome: Equatable, Sendable {
    case done(String)
    /// 실패. 다시 할 수 있다
    case failed(String?)
    /// 거절. 여기서 끝이다
    case refused(String?)
}

/// 단계를 실제로 하는 쪽. AI 든 사람이든 배치든 밖에서 넣는다.
/// 멈추면 실행 중인 일에 취소(Task.cancel)가 가고, 그 뒤에 돌아온 결과는 버려진다.
public protocol StepExecutor: Sendable {
    func run(_ input: StepInput) async -> StepOutcome
}

/// 클로저 하나로 만드는 실행자
public struct ClosureExecutor: StepExecutor {
    private let body: @Sendable (StepInput) async -> StepOutcome

    public init(_ body: @escaping @Sendable (StepInput) async -> StepOutcome) {
        self.body = body
    }

    public func run(_ input: StepInput) async -> StepOutcome { await body(input) }
}
