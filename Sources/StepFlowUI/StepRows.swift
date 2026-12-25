import SwiftUI
import StepFlow

/// 왼쪽에 이어지는 줄과 점
struct Strand: View {
    @Environment(\.stepFlowStyle) private var style
    let state: StepState
    let isLast: Bool

    private var tint: Color {
        switch state {
        case .waiting: return style.line
        case .running: return style.accent
        case .done: return style.success
        case .failed, .refused: return style.danger
        case .stopped: return style.secondary
        }
    }

    var body: some View {
        VStack(spacing: 4) {
            Circle().fill(tint).frame(width: 12, height: 12)
            if !isLast {
                Capsule().fill(state == .done ? tint.opacity(0.6) : style.line).frame(width: 3).frame(maxHeight: .infinity)
            }
        }
        .frame(width: 12)
        .accessibilityHidden(true)
    }
}

func peekText(_ text: String) -> String {
    String(text.prefix(300)).split(whereSeparator: \.isNewline)
        .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
}

/// 덧붙일 말이 길이 제한을 넘었나. StepFlow 가 거절하는 기준(앞뒤 공백을 뺀 글자 수)과 같다
func extraIsTooLong(_ words: String) -> Bool {
    words.trimmingCharacters(in: .whitespacesAndNewlines).count > FlowLimits.extraLimit
}

/// 단계 목록. 접기·펴기와 '이 단계부터 다시'를 가졌다
struct StepListView: View {
    @Environment(\.stepFlowStyle) private var style
    @Environment(\.stepFlowLabels) private var labels
    let snapshot: FlowSnapshot
    let actions: StepFlowActions

    @State private var opened: [Int: Bool] = [:]
    @State private var redoing: Int?
    @State private var redoWords = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: snapshot.request)
                .font(.title3)
                .foregroundStyle(style.text)
                .padding(.bottom, 16)
                .accessibilityAddTraits(.isHeader)
            ForEach(snapshot.steps) { step in row(step) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func stateText(_ step: StepRecord) -> String? {
        switch step.state {
        case .waiting: return labels.waiting
        case .running: return labels.running
        case .stopped: return labels.stopped
        case .failed: return labels.failed
        case .refused: return labels.refused
        case .done: return nil
        }
    }

    private func row(_ step: StepRecord) -> some View {
        let isLast = step.index == snapshot.steps.count - 1
        let open = opened[step.index] ?? (step.index == snapshot.latestDone?.index)
        return HStack(alignment: .top, spacing: 12) {
            Strand(state: step.state, isLast: isLast)
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: labels.stepName(step.index + 1, step.title))
                    .font(.headline)
                    .foregroundStyle(step.state == .waiting ? style.secondary : style.text)
                    .accessibilityAddTraits(.isHeader)
                if let note = step.instruction, !note.isEmpty {
                    Text(verbatim: note).font(.footnote).foregroundStyle(style.secondary)
                }
                if let words = step.extra, !words.isEmpty {
                    Text(verbatim: labels.extraPrefix + words).font(.footnote).foregroundStyle(style.secondary)
                }
                detail(step, open: open)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, isLast ? 0 : 20)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func detail(_ step: StepRecord, open: Bool) -> some View {
        switch step.state {
        case .done:
            let text = step.result ?? ""
            if open {
                Text(verbatim: text).font(.body).foregroundStyle(style.text).textSelection(.enabled)
            } else {
                Text(verbatim: peekText(text)).font(.callout).foregroundStyle(style.secondary).lineLimit(2)
            }
            if step.handoff != nil { Text(verbatim: labels.edited).font(.footnote).foregroundStyle(style.secondary) }
            buttons(step, open: open)
            if redoing == step.index, snapshot.canRedo(at: step.index) { redoBox(step) }
        case .running:
            HStack(spacing: 8) {
                ProgressView()
                Text(verbatim: labels.running).font(.callout).foregroundStyle(style.secondary)
            }
        case .failed:
            Text(verbatim: labels.failed).font(.callout).foregroundStyle(style.danger)
            if let why = step.reason, !why.isEmpty { Text(verbatim: why).font(.footnote).foregroundStyle(style.secondary) }
        case .refused:
            Text(verbatim: labels.refused).font(.callout).foregroundStyle(style.danger)
            if let why = step.reason, !why.isEmpty { Text(verbatim: why).font(.footnote).foregroundStyle(style.secondary) }
        case .stopped:
            Text(verbatim: labels.stopped).font(.callout).foregroundStyle(style.secondary)
        case .waiting:
            Text(verbatim: labels.waiting).font(.callout).foregroundStyle(style.secondary)
        }
    }

    /// 큰 글자에서는 단추가 다음 줄로 넘어간다
    private func buttons(_ step: StepRecord, open: Bool) -> some View {
        let toggle = Button(open ? labels.close : labels.open) { opened[step.index] = !open }
        let redo = Button(labels.redo) { redoWords = ""; redoing = step.index }
        let canRedo = snapshot.canRedo(at: step.index)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { toggle; if canRedo { redo } }
            VStack(alignment: .leading, spacing: 8) { toggle; if canRedo { redo } }
        }
        .font(.subheadline)
        .foregroundStyle(style.accent)
    }

    /// 너무 긴 글은 누르기 전에 막는다. 누르면 칸이 닫혀서, 거절된 뒤에는 쓴 글을 돌려줄 수 없다
    private func redoBox(_ step: StepRecord) -> some View {
        let tooLong = extraIsTooLong(redoWords)
        return VStack(alignment: .leading, spacing: 8) {
            TextField(labels.extraPlaceholder, text: $redoWords, axis: .vertical)
                .lineLimit(1...4)
                .padding(10)
                .background(style.surface, in: RoundedRectangle(cornerRadius: 10))
            if tooLong { Text(verbatim: labels.tooLong).font(.footnote).foregroundStyle(style.danger) }
            HStack(spacing: 16) {
                Button(labels.redoNow) {
                    actions.redo(step.index, redoWords)
                    redoing = nil
                    opened = [:]
                }
                .fontWeight(.medium)
                .foregroundStyle(tooLong ? style.secondary : style.accent)
                .disabled(tooLong)
                Button(labels.cancel) { redoing = nil }
            }
            .font(.subheadline)
            .foregroundStyle(style.accent)
        }
    }
}
