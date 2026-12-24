# swift-step-flow

여러 단계로 이어지는 일을 단계마다 멈춰, 사람이 보고 고친 뒤 다음으로 넘기는 Swift 패키지입니다. 상태 기계(`StepFlow`, Foundation만 씀, 리눅스에서도 테스트)와 SwiftUI 화면 부품(`StepFlowUI`)으로 나뉩니다. 네트워크 코드는 없고, 단계를 실제로 하는 쪽(AI든 사람이든 배치든)은 프로토콜로 밖에서 넣습니다. AI 코딩 도구(Claude, Codex)와 함께 만들었습니다.

## 어떤 문제를 푸나

"설계 → 실행 → 검토"처럼 앞 단계 결과가 뒤 단계의 입력이 되는 일을 자동으로 끝까지 돌리면, 첫 단계가 엇나간 채로 뒤 단계가 모두 그 위에 쌓입니다. 그렇다고 매번 사람이 손으로 복사해 붙이면 번거롭습니다. 이 패키지는 그 사이를 맡습니다.

- 한 단계가 끝나면 멈춰서 사람이 결과를 봅니다(자동 진행 모드로 바꿀 수도 있습니다).
- 앞 결과를 고쳐서 다음 단계에 넘길 수 있고, 원래 결과는 그대로 남습니다.
- 다음 단계에만 한마디 덧붙일 수 있습니다.
- "이 단계부터 다시" 하면 그 뒤 단계의 결과·고친 글·덧붙인 말이 지워집니다.
- 단추를 두 번 눌러도 한 단계만 갑니다.
- 상태를 JSON으로 저장했다가 앱이 꺼졌다 켜진 뒤 이어 갈 수 있습니다.

(서버에서 "승인된 요청을 한 번만 실행"하는 문제는 approval-flow가, 이 저장소는 화면에서 "단계 사이 결과를 보고 고쳐 넘기기"를 다룹니다.)

## 쓰는 법

```swift
import StepFlow

// 실행자: 단계를 실제로 하는 쪽. 여기서는 글을 이어 붙이는 흉내만 냅니다.
let executor = ClosureExecutor { input in
    let before = input.previous ?? input.request
    return .done("\(input.title): \(before) → 다듬음")
}

let flow = try StepFlow(
    request: "회의록을 정리해 줘",
    steps: [StepSpec("설계"), StepSpec("실행"), StepSpec("검토", instruction: "빠진 곳을 찾아요")],
    mode: .confirm,
    executor: executor)

await flow.start()                                    // 1단계가 끝나면 멈춘다
await flow.next(expecting: 1, handoff: "내가 고친 글", extra: "표로 써 줘")
await flow.redo(from: 1, extra: "더 짧게")            // 1단계부터 다시. 2단계 이후는 지워진다
await flow.stop()                                     // 돌고 있으면 취소하고, 늦게 오는 결과는 버린다
await flow.resume()                                   // 멈춘 곳에서 이어 한다

let saved = try await flow.snapshot().encoded()        // Data(JSON)
let again = try StepFlow(restoring: try .decoded(from: saved), executor: executor)
```

모든 호출은 `Response`를 돌려줍니다. 받아들여졌으면 `.accepted`, 아니면 까닭과 함께 `.rejected(...)`이고 아무것도 바뀌지 않습니다.

화면(`StepFlowUI`, SwiftUI):

```swift
import StepFlowUI

let store = StepFlowStore(flow: flow, initial: await flow.snapshot())
StepFlowLiveView(store: store)
    .stepFlowStyle(.standard)      // 색은 밖에서 바꿀 수 있다
    .stepFlowLabels(.english)      // 글도 바꿀 수 있다(기본은 한국어)
```

`StepFlowView(snapshot:actions:)`는 StepFlow 없이 저장된 값과 단추 동작(클로저)만으로 그립니다. 단계 목록(왼쪽에 이어지는 줄, 접기/펴기, 단계별 다시 하기)과 아래 판(덧붙일 말, 앞 결과 고치기, 다음 단계로)이 들어 있습니다. 다크 모드, 큰 글자(단추가 다음 줄로 넘어감), VoiceOver용 제목 표시를 넣었습니다.

## 상태가 옮겨 가는 그림

```mermaid
stateDiagram-v2
    direction LR
    [*] --> ready
    ready --> running: begin
    running --> paused: 단계 끝(확인 모드)
    running --> running: 단계 끝(자동 모드)
    running --> finished: 마지막 단계 끝
    running --> failed: 실패
    running --> refused: 거절
    running --> stopped: stop
    paused --> running: next
    paused --> stopped: stop
    stopped --> running: resume
    failed --> running: resume
    paused --> running: redo
    stopped --> running: redo
    failed --> running: redo
    finished --> running: redo
```

이 표는 `Table.swift` 한 곳에만 있고, 여기 없는 이동은 모두 막힙니다. `refused`에서 나가는 길은 하나도 없습니다.

## 이렇게 정한 이유

- **actor로 막기.** 두 번 누르기는 화면의 단추를 잠가서는 못 막습니다. 잠기기 전에 두 번째 누름이 이미 도착합니다. 그래서 상태를 바꾸는 일을 첫 `await` 앞에서 끝내는 actor 안에 두었습니다. 락과 DispatchQueue도 가능했지만, 단계를 실행하는 동안 기다려야 해서 `async` 호출과 섞기 어려웠습니다.
- **'다음'에 단계 번호를 같이 보냄.** 사람이 본 화면의 "다음은 2단계"가 그 사이 바뀌었는지(이미 넘어갔는지) 알려면 번호가 필요합니다. 요청 ID와 저장소를 쓰는 방식도 있지만, 한 프로세스 안의 화면 흐름에는 과합니다. 번호가 다르면 `.stale`로 거절합니다.
- **고친 글을 따로 저장.** 결과를 덮어쓰면 원래 결과로 돌아갈 수도, 어디를 고쳤는지 볼 수도 없습니다. `result`와 `handoff`를 나눴고 다음 단계는 `handoff ?? result`를 받습니다.
- **멈춤은 취소 요청과 결과 버리기.** Swift에는 실행 중인 일을 강제로 끊는 방법이 없습니다. 그래서 `Task.cancel()`만 보내고, 멈추거나 다시 시작할 때마다 올리는 번호(epoch)로 "그 사이 늦게 돌아온 결과"를 버립니다. 실행자가 취소를 무시하면 일은 뒤에서 끝까지 갑니다. 결과만 버려집니다.
- **실패와 거절을 나눔.** 실패(`failed`)는 다시 할 수 있고, 거절(`refused`)은 거기서 끝입니다. 거절한 곳을 다시 돌리는 일이 열려 있으면, 거절을 우회하는 반복 호출이 생깁니다.
- **되살릴 때 저절로 다시 돌지 않음.** 돌던 중에 저장된 값은 그 단계에서 "멈춤"으로 되살립니다. 앱이 켜지자마자 실행자를 다시 부르면, 이미 한 일을 두 번 할 수 있습니다. 이어 하기는 사람이 `resume()`으로 합니다. 저장된 값은 앞뒤가 맞는지(`validate()`) 보고, 맞지 않으면 되살리지 않습니다.
- **상태 옮김표를 한 곳에.** 허용되는 이동 15개를 표 하나에 두고, 테스트가 70개 짝(상태 7 × 일 10) 전부를 독립적으로 쓴 기대표와 맞춰 봅니다.

## 못 하는 것, 약한 곳

- **맥에서 컴파일하지 않았습니다.** 상태 기계는 리눅스(swift:6.0 도커, 네트워크 없음)에서 테스트했지만, SwiftUI 화면 코드는 맥이 없는 곳에서 만들어 아직 한 번도 컴파일하지 못했습니다. `.github/workflows/ci.yml`이 맥에서 돌리도록 해 두었고, 그 결과를 보기 전에는 화면이 맞게 그려지는지 모릅니다. 실제 아이폰·VoiceOver에서의 동작도 확인하지 않았습니다.
- 단계는 1~6개, 한 줄로만 이어집니다. 갈라지거나 합쳐지는 흐름, 단계 병렬 실행은 없습니다.
- 한 프로세스 안에서만 안전합니다. 여러 기기·프로세스가 같은 흐름을 동시에 만지는 것은 막지 못합니다.
- 저장은 호출하는 쪽이 `snapshot().encoded()`로 직접 합니다. 자동 저장·감사 기록은 없습니다.
- 실행자가 취소를 무시하면 비용이 드는 일(예: 유료 호출)은 멈춘 뒤에도 끝까지 갈 수 있습니다.
- 입력 길이 제한은 부탁 20,000자, 덧붙임 2,000자, 고친 글 60,000자뿐이고 결과 길이는 제한하지 않습니다.
- 화면은 SwiftUI만 지원합니다(iOS 16, macOS 13 이상).

## 테스트

```
swift test
```

리눅스에서는 `StepFlow`의 XCTest 35개를 돌립니다(`StepFlowUI`는 리눅스에서 빠집니다). 도커(swift:6.0, `--network none`)에서 연속 3번 통과했습니다. 동시 처리 테스트가 있어 한 번이 아니라 여러 번 돌렸습니다.

테스트가 다루는 것:

- 상태 옮김표 70개 짝 전부(허용 15, 막힘 55), 거절에서 나가는 길 없음
- 같은 '다음'을 동시에 100번 눌러도 실행은 1번(실행이 빠를 때와 느릴 때 둘 다)
- 앞 단계부터 다시 할 때 뒤가 지워지는지, 앞 단계의 고친 글은 남는지
- 고친 글이 다음 단계 입력으로 들어가고 원래 결과는 남는지, 덧붙임은 다음 단계에만 가는지
- 거절 뒤 시작·다음·이어 하기·다시 하기·멈추기가 모두 막히고 상태가 그대로인지
- JSON 저장·복원 왕복, 모든 상태의 왕복, 돌던 중 저장된 것의 복원, 앞뒤가 안 맞는 저장값 거부
- 실행 도중 멈추기: 늦게 돌아온 결과가 버려지고, 이어 하기가 그 단계부터 다시 하는지

맥에서는 `StepFlowUI`의 그림 테스트 4개가 더해집니다. 멈춤·실행 중·끝·거절 화면을 `ImageRenderer`로 그려 빈 그림이 아닌지, 상태끼리 서로 다른지, 다크 모드·큰 글자에서 달라지는지 확인하고 PNG를 `ci-images/`에 남깁니다(CI가 올립니다). 이 테스트는 아직 한 번도 돌려 보지 않았습니다.

## 라이선스

MIT. 자세한 내용은 [LICENSE](LICENSE).
