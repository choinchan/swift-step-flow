/// 상태를 옮기는 일. 사람이 하는 것(begin, proceed, resume, redo, stop)과 실행자가 돌려준 결과(done…, fail, refuse)
public enum FlowEvent: String, Sendable, CaseIterable {
    case begin
    case proceed
    case resume
    case redo
    case stop
    /// 단계가 끝났고 뒤에 단계가 남았고 확인 모드
    case doneMore
    /// 단계가 끝났고 뒤에 단계가 남았고 자동 모드
    case doneAuto
    /// 마지막 단계가 끝났다
    case doneLast
    case fail
    case refuse
}

/// 허용되는 상태 옮김은 이 표 한 곳에만 있다. 여기에 없으면 막힌다
public enum FlowTable {
    public static func target(from state: FlowState, on event: FlowEvent) -> FlowState? {
        switch (state, event) {
        case (.ready, .begin): return .running
        case (.paused, .proceed): return .running
        case (.stopped, .resume), (.failed, .resume): return .running
        case (.paused, .redo), (.finished, .redo), (.stopped, .redo), (.failed, .redo): return .running
        case (.running, .stop), (.paused, .stop): return .stopped
        case (.running, .doneMore): return .paused
        case (.running, .doneAuto): return .running
        case (.running, .doneLast): return .finished
        case (.running, .fail): return .failed
        case (.running, .refuse): return .refused
        default: return nil
        }
    }
}
