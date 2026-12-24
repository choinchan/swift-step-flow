import SwiftUI
import StepFlow

/// 아래 판. 상태에 맞는 단추만 보인다: 시작, 멈추기, 다음 단계로(고치기 칸 포함), 이어서 하기
struct ActionPanel: View {
    @Environment(\.stepFlowStyle) private var style
    @Environment(\.stepFlowLabels) private var labels
    let snapshot: FlowSnapshot
    let actions: StepFlowActions
    var rejection: Rejection? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(style.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    @ViewBuilder
    private var content: some View {
        switch snapshot.state {
        case .ready:
            ModeToggle(snapshot: snapshot, actions: actions)
            MainButton(labels.start) { actions.start() }
        case .running:
            Button(labels.stop) { actions.stop() }.foregroundStyle(style.accent)
        case .paused:
            if let index = snapshot.nextIndex {
                PausedPanel(snapshot: snapshot, index: index, actions: actions, rejection: rejection).id(index)
            }
        case .stopped, .failed:
            MainButton(labels.resume) { actions.resume() }
        case .finished:
            Text(verbatim: labels.allDone).font(.callout).foregroundStyle(style.text)
        case .refused:
            Text(verbatim: labels.refused).font(.callout).foregroundStyle(style.danger)
        }
    }
}

struct ModeToggle: View {
    @Environment(\.stepFlowStyle) private var style
    @Environment(\.stepFlowLabels) private var labels
    let snapshot: FlowSnapshot
    let actions: StepFlowActions

    var body: some View {
        Toggle(labels.pauseEachStep, isOn: Binding(
            get: { snapshot.mode == .confirm },
            set: { actions.setMode($0 ? .confirm : .auto) }))
            .font(.callout)
            .foregroundStyle(style.text)
    }
}

struct MainButton: View {
    @Environment(\.stepFlowStyle) private var style
    let title: String
    let action: () -> Void

    init(_ title: String, _ action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(verbatim: title)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(Color.white)
                .background(style.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// 확인을 기다릴 때의 판. 쓰던 글은 이 화면이 가지고 있어서, 거절되면 그대로 남고 단계가 넘어가면 함께 사라진다
struct PausedPanel: View {
    @Environment(\.stepFlowStyle) private var style
    @Environment(\.stepFlowLabels) private var labels
    let snapshot: FlowSnapshot
    let index: Int
    let actions: StepFlowActions
    let rejection: Rejection?

    @State private var extra = ""
    @State private var editing = false
    @State private var edited: String?

    var body: some View {
        let original = snapshot.steps[index - 1].result ?? ""
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: labels.upcoming(index + 1, snapshot.steps[index].title))
                .font(.headline)
                .foregroundStyle(style.text)
            TextField(labels.extraPlaceholder, text: $extra, axis: .vertical)
                .lineLimit(1...4)
                .padding(10)
                .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
            if editing {
                TextEditor(text: Binding(get: { edited ?? original }, set: { edited = $0 }))
                    .frame(minHeight: 120)
                    .padding(6)
                    .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
            }
            // 큰 글자에서는 글이 잘리지 않게 세로로 쌓는다
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) {
                    editButtons
                    Spacer()
                    endButton
                }
                VStack(alignment: .leading, spacing: 12) {
                    editButtons
                    endButton
                }
            }
            .font(.subheadline)
            .foregroundStyle(style.accent)
            ModeToggle(snapshot: snapshot, actions: actions)
            if let rejection, let words = labels.rejected(rejection) {
                Text(verbatim: words).font(.footnote).foregroundStyle(style.danger)
            }
            MainButton(labels.next) { actions.next(index, edited, extra) }
        }
    }

    @ViewBuilder
    private var editButtons: some View {
        Button(editing ? labels.close : labels.editPrevious) { editing.toggle() }
        if edited != nil { Button(labels.undoEdit) { edited = nil } }
    }

    private var endButton: some View {
        Button(labels.endHere) { actions.stop() }
    }
}

/// 단계 목록과 아래 판을 하나로 묶은 화면
public struct StepFlowView: View {
    private let snapshot: FlowSnapshot
    private let actions: StepFlowActions
    private let rejection: Rejection?

    /// 저장해 둔 값과 단추 동작만으로 그린다(StepFlow 없이도 쓸 수 있다)
    public init(snapshot: FlowSnapshot, actions: StepFlowActions = StepFlowActions(), rejection: Rejection? = nil) {
        self.snapshot = snapshot
        self.actions = actions
        self.rejection = rejection
    }

    public var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                StepListView(snapshot: snapshot, actions: actions).padding(16)
            }
            ActionPanel(snapshot: snapshot, actions: actions, rejection: rejection).padding(12)
        }
    }
}

/// StepFlowStore 와 이어 쓰는 화면. 바뀔 때마다 다시 그린다
@MainActor
public struct StepFlowLiveView: View {
    @ObservedObject private var store: StepFlowStore

    public init(store: StepFlowStore) { self.store = store }

    public var body: some View {
        StepFlowView(snapshot: store.snapshot, actions: store.actions, rejection: store.rejection)
    }
}
