import SwiftUI
import StepFlow

/// 아래 판. 상태에 맞는 단추만 보인다: 시작, 멈추기, 다음 단계로(고치기 칸 포함), 이어서 하기
struct ActionPanel: View {
    @Environment(\.stepFlowStyle) private var style
    @Environment(\.stepFlowLabels) private var labels
    let snapshot: FlowSnapshot
    let actions: StepFlowActions

    @State private var extra = ""
    @State private var editing = false
    @State private var edited: [Int: String] = [:]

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
            modeToggle
            main(labels.start) { actions.start() }
        case .running:
            Button(labels.stop) { actions.stop() }.foregroundStyle(style.accent)
        case .paused:
            if let index = snapshot.nextIndex { paused(index) }
        case .stopped, .failed:
            main(labels.resume) { actions.resume() }
        case .finished:
            Text(verbatim: labels.allDone).font(.callout).foregroundStyle(style.text)
        case .refused:
            Text(verbatim: labels.refused).font(.callout).foregroundStyle(style.danger)
        }
    }

    private var modeToggle: some View {
        Toggle(labels.pauseEachStep, isOn: Binding(
            get: { snapshot.mode == .confirm },
            set: { actions.setMode($0 ? .confirm : .auto) }))
            .font(.callout)
            .foregroundStyle(style.text)
    }

    private func main(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: title)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(Color.white)
                .background(style.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func paused(_ index: Int) -> some View {
        let before = index - 1
        let original = snapshot.steps[before].result ?? ""
        Text(verbatim: labels.upcoming(index + 1, snapshot.steps[index].title))
            .font(.headline)
            .foregroundStyle(style.text)
        TextField(labels.extraPlaceholder, text: $extra, axis: .vertical)
            .lineLimit(1...4)
            .padding(10)
            .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
        if editing {
            TextEditor(text: Binding(get: { edited[before] ?? original }, set: { edited[before] = $0 }))
                .frame(minHeight: 120)
                .padding(6)
                .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
        }
        HStack(spacing: 16) {
            Button(editing ? labels.close : labels.editPrevious) { editing.toggle() }
            if edited[before] != nil { Button(labels.undoEdit) { edited[before] = nil } }
            Spacer()
            Button(labels.endHere) { actions.stop() }
        }
        .font(.subheadline)
        .foregroundStyle(style.accent)
        modeToggle
        main(labels.next) {
            actions.next(edited[before], extra)
            extra = ""
            edited = [:]
            editing = false
        }
    }
}

/// 단계 목록과 아래 판을 하나로 묶은 화면
public struct StepFlowView: View {
    private let snapshot: FlowSnapshot
    private let actions: StepFlowActions

    /// 저장해 둔 값과 단추 동작만으로 그린다(StepFlow 없이도 쓸 수 있다)
    public init(snapshot: FlowSnapshot, actions: StepFlowActions = StepFlowActions()) {
        self.snapshot = snapshot
        self.actions = actions
    }

    public var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                StepListView(snapshot: snapshot, actions: actions).padding(16)
            }
            ActionPanel(snapshot: snapshot, actions: actions).padding(12)
        }
    }
}

/// StepFlowStore 와 이어 쓰는 화면. 바뀔 때마다 다시 그린다
@MainActor
public struct StepFlowLiveView: View {
    @ObservedObject private var store: StepFlowStore

    public init(store: StepFlowStore) { self.store = store }

    public var body: some View {
        StepFlowView(snapshot: store.snapshot, actions: store.actions)
    }
}
