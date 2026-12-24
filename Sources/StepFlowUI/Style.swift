import SwiftUI
import StepFlow

/// 색. 모두 밖에서 바꿀 수 있고, 기본값은 라이트·다크에 맞춰 바뀌는 시스템 색이다
public struct StepFlowStyle {
    public var accent: Color
    public var text: Color
    public var secondary: Color
    public var line: Color
    public var surface: Color
    public var success: Color
    public var danger: Color

    public init(accent: Color, text: Color, secondary: Color, line: Color, surface: Color, success: Color, danger: Color) {
        self.accent = accent
        self.text = text
        self.secondary = secondary
        self.line = line
        self.surface = surface
        self.success = success
        self.danger = danger
    }

    public static let standard = StepFlowStyle(
        accent: .accentColor, text: .primary, secondary: .secondary,
        line: Color.secondary.opacity(0.4), surface: Color.secondary.opacity(0.12),
        success: .green, danger: .red)
}

/// 화면에 나오는 글. 기본은 한국어이고 모두 바꿀 수 있다
public struct StepFlowLabels {
    public var waiting = "차례를 기다려요"
    public var running = "답을 준비하고 있어요"
    public var stopped = "여기서 멈췄어요"
    public var failed = "이 단계에서 끊겼어요"
    public var refused = "답하지 않았어요. 여기서 끝이에요"
    public var edited = "고친 글을 다음 단계로 넘겼어요"
    public var extraPrefix = "덧붙인 말: "
    public var open = "펴기"
    public var close = "접기"
    public var redo = "다시"
    public var redoNow = "이 단계부터 다시"
    public var cancel = "취소"
    public var start = "시작"
    public var next = "다음 단계로"
    public var resume = "이어서 하기"
    public var stop = "멈추기"
    public var endHere = "여기서 끝내기"
    public var editPrevious = "앞 결과 고치기"
    public var undoEdit = "원래대로"
    public var extraPlaceholder = "덧붙일 말 (안 써도 돼요)"
    public var pauseEachStep = "단계마다 멈추기"
    public var allDone = "모든 단계가 끝났어요"
    public var emptyEdit = "고친 글이 비었어요. 지우려면 원래대로를 누르세요"
    public var tooLong = "글이 너무 길어요. 줄여서 다시 눌러 주세요"
    public var upcoming: (_ number: Int, _ title: String) -> String = { "다음은 \($0)단계 \($1)" }
    public var stepName: (_ number: Int, _ title: String) -> String = { "\($0). \($1)" }

    public init() {}

    /// 거절된 까닭 가운데 사람이 고칠 수 있는 것만 글로 알린다. 이미 넘어간 단계를 한 번 더 누른 것은 화면이 곧 바뀌므로 말하지 않는다
    func rejected(_ why: Rejection) -> String? {
        switch why {
        case .emptyHandoff: return emptyEdit
        case .tooLong: return tooLong
        case .notAllowed, .stale, .badIndex: return nil
        }
    }

    public static var english: StepFlowLabels {
        var l = StepFlowLabels()
        l.waiting = "Waiting for its turn"
        l.running = "Working on it"
        l.stopped = "Stopped here"
        l.failed = "This step failed"
        l.refused = "Declined. The flow ends here"
        l.edited = "Your edit was passed to the next step"
        l.extraPrefix = "Added note: "
        l.open = "Expand"
        l.close = "Collapse"
        l.redo = "Redo"
        l.redoNow = "Redo from this step"
        l.cancel = "Cancel"
        l.start = "Start"
        l.next = "Next step"
        l.resume = "Resume"
        l.stop = "Stop"
        l.endHere = "End here"
        l.editPrevious = "Edit previous result"
        l.undoEdit = "Undo edit"
        l.extraPlaceholder = "Add a note (optional)"
        l.pauseEachStep = "Pause after each step"
        l.allDone = "All steps are done"
        l.emptyEdit = "Your edit is empty. Use Undo edit to go back"
        l.tooLong = "This text is too long. Shorten it and try again"
        l.upcoming = { "Next: step \($0), \($1)" }
        l.stepName = { "\($0). \($1)" }
        return l
    }
}

private struct StyleKey: EnvironmentKey { static let defaultValue = StepFlowStyle.standard }
private struct LabelsKey: EnvironmentKey { static let defaultValue = StepFlowLabels() }

extension EnvironmentValues {
    var stepFlowStyle: StepFlowStyle {
        get { self[StyleKey.self] }
        set { self[StyleKey.self] = newValue }
    }
    var stepFlowLabels: StepFlowLabels {
        get { self[LabelsKey.self] }
        set { self[LabelsKey.self] = newValue }
    }
}

public extension View {
    func stepFlowStyle(_ style: StepFlowStyle) -> some View { environment(\.stepFlowStyle, style) }
    func stepFlowLabels(_ labels: StepFlowLabels) -> some View { environment(\.stepFlowLabels, labels) }
}
