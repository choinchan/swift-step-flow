#if canImport(SwiftUI) && canImport(ImageIO)
import XCTest
import SwiftUI
import ImageIO
import StepFlow
@testable import StepFlowUI

/// 멈춤·실행 중·끝·거절 화면을 그림으로 만들어 검사하고 PNG 로 남긴다.
/// 맥의 ImageRenderer 는 입력 칸·스위치·돌아가는 표시를 못 그리고(노란 금지 표시), 글자 크기 설정도 무시한다.
/// 그래서 볼 그림과 큰 글자 검사는 아이폰 시뮬레이터에서 진짜 창에 올려 찍은 것을 쓴다.
@MainActor
final class RenderTests: XCTestCase {
    private func done(_ i: Int, _ text: String) -> StepRecord { StepRecord(index: i, title: ["설계", "실행", "검토"][i], state: .done, result: text) }

    private var pausedSnap: FlowSnapshot {
        FlowSnapshot(request: "보고서 초안을 써 줘", state: .paused, steps: [
            done(0, "1. 목차를 정한다\n2. 근거를 모은다"),
            StepRecord(index: 1, title: "실행"),
            StepRecord(index: 2, title: "검토"),
        ])
    }
    private var runningSnap: FlowSnapshot {
        FlowSnapshot(request: "보고서 초안을 써 줘", state: .running, steps: [
            done(0, "1. 목차를 정한다"), StepRecord(index: 1, title: "실행", state: .running), StepRecord(index: 2, title: "검토"),
        ])
    }
    private var finishedSnap: FlowSnapshot {
        FlowSnapshot(request: "보고서 초안을 써 줘", state: .finished, steps: [
            done(0, "목차"), done(1, "초안"), done(2, "빠진 곳을 고쳤다"),
        ])
    }
    private var refusedSnap: FlowSnapshot {
        FlowSnapshot(request: "보고서 초안을 써 줘", state: .refused, steps: [
            done(0, "목차"),
            StepRecord(index: 1, title: "실행", state: .refused, reason: "이 부탁은 하지 않아요"),
            StepRecord(index: 2, title: "검토"),
        ])
    }

    private func image(_ snap: FlowSnapshot, dark: Bool = false, large: Bool = false) throws -> CGImage {
        let page = VStack(spacing: 0) {
            StepListView(snapshot: snap, actions: StepFlowActions()).padding(16)
            ActionPanel(snapshot: snap, actions: StepFlowActions()).padding(12)
        }
        .frame(width: 390)
        .background(dark ? Color(white: 0.1) : Color.white)
        .environment(\.colorScheme, dark ? .dark : .light)
        .environment(\.dynamicTypeSize, large ? .accessibility2 : .large)
        #if os(iOS)
        let host = UIHostingController(rootView: page)
        host.overrideUserInterfaceStyle = dark ? .dark : .light
        if #available(iOS 16.4, *) { host.safeAreaRegions = [] }   // 창 위쪽 여백 때문에 아래가 잘려 찍히지 않게
        let size = host.sizeThatFits(in: CGSize(width: 390, height: 10_000))
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.rootViewController = host
        window.isHidden = false
        window.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        return try XCTUnwrap(UIGraphicsImageRenderer(size: size, format: format).image { window.layer.render(in: $0.cgContext) }.cgImage)
        #else
        let renderer = ImageRenderer(content: page)
        renderer.scale = 2
        return try XCTUnwrap(renderer.cgImage)
        #endif
    }

    private func pixels(_ image: CGImage) -> [UInt8] {
        var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
        data.withUnsafeMutableBytes { raw in
            let context = CGContext(data: raw.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                    bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return data
    }

    private func distinctColors(_ image: CGImage) -> Int {
        let data = pixels(image)
        var seen = Set<UInt32>()
        var i = 0
        while i + 3 < data.count {
            seen.insert(UInt32(data[i]) << 24 | UInt32(data[i + 1]) << 16 | UInt32(data[i + 2]) << 8 | UInt32(data[i + 3]))
            i += 4
        }
        return seen.count
    }

    private func save(_ image: CGImage, _ name: String) {
        let folder: URL
        if let env = ProcessInfo.processInfo.environment["STEPFLOW_IMAGE_DIR"] { folder = URL(fileURLWithPath: env) }
        else {
            folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("ci-images")
        }
        #if os(iOS)
        let name = "iphone-" + name
        #endif
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name + ".png")
        if let target = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) {
            CGImageDestinationAddImage(target, image, nil)
            CGImageDestinationFinalize(target)
        }
    }

    func testFourStatesRenderAndDiffer() throws {
        let named: [(String, FlowSnapshot)] = [("paused", pausedSnap), ("running", runningSnap), ("finished", finishedSnap), ("refused", refusedSnap)]
        var all: [[UInt8]] = []
        for (name, snap) in named {
            let picture = try image(snap)
            XCTAssertEqual(picture.width, 780, name)
            XCTAssertGreaterThan(picture.height, 300, name)
            XCTAssertGreaterThan(distinctColors(picture), 6, "\(name) 이 거의 빈 그림이다")
            save(picture, name)
            all.append(pixels(picture))
        }
        for a in 0..<all.count { for b in (a + 1)..<all.count { XCTAssertNotEqual(all[a], all[b], "\(named[a].0) 와 \(named[b].0) 이 같은 그림이다") } }
    }

    func testDarkAndLargeTextRenderDifferently() throws {
        let light = try image(pausedSnap)
        let dark = try image(pausedSnap, dark: true)
        let large = try image(pausedSnap, large: true)
        save(dark, "paused-dark")
        save(large, "paused-large-text")
        XCTAssertNotEqual(pixels(light), pixels(dark))
        XCTAssertGreaterThan(distinctColors(dark), 6)
        #if os(iOS)
        XCTAssertGreaterThan(large.height, light.height, "큰 글자에서는 더 길어진다")
        #endif
    }

    func testCustomStyleChangesTheColors() throws {
        var style = StepFlowStyle.standard
        style.success = .orange
        style.accent = .purple
        let page = StepListView(snapshot: finishedSnap, actions: StepFlowActions()).frame(width: 390)
            .background(Color.white).environment(\.colorScheme, .light)
        let plain = ImageRenderer(content: page)
        plain.scale = 1
        let styled = ImageRenderer(content: page.stepFlowStyle(style))
        styled.scale = 1
        XCTAssertNotEqual(pixels(try XCTUnwrap(plain.cgImage)), pixels(try XCTUnwrap(styled.cgImage)))
    }

    func testRejectionWordsShowOnlyWhenThePersonCanFixIt() throws {
        let labels = StepFlowLabels()
        XCTAssertNotNil(labels.rejected(.emptyHandoff))
        XCTAssertNotNil(labels.rejected(.tooLong))
        XCTAssertNil(labels.rejected(.stale(expected: 1, actual: 2)))
        XCTAssertNil(labels.rejected(.notAllowed(.running)))
    }

    /// '이 단계부터 다시' 단추를 막는 기준이 흐름이 거절하는 기준과 같아야, 쓴 글이 거절로 사라지지 않는다
    func testRedoNoteLimitMatchesTheFlow() async throws {
        let limit = FlowLimits.extraLimit
        let flow = try StepFlow(request: "부탁", steps: [StepSpec("설계"), StepSpec("실행")],
                                executor: ClosureExecutor { .done("결과\($0.index)") })
        await flow.start()
        for (words, tooLong) in [("", false), (String(repeating: "가", count: limit), false),
                                 (" \n" + String(repeating: "가", count: limit) + " ", false),
                                 (String(repeating: "가", count: limit + 1), true)] {
            XCTAssertEqual(extraIsTooLong(words), tooLong)
            let answer = await flow.redo(from: 0, extra: words)
            XCTAssertEqual(answer, tooLong ? .rejected(.tooLong) : .accepted)
        }
    }

    /// 화면의 '다음'은 그릴 때의 번호를 보낸다. 화면이 새로 그려지기 전에 두 번 눌러도 한 단계만 간다
    func testTwoQuickPressesThroughTheStoreMoveOneStep() async throws {
        let flow = try StepFlow(request: "부탁", steps: [StepSpec("설계"), StepSpec("실행"), StepSpec("검토")],
                                executor: ClosureExecutor { .done("결과\($0.index)") })
        await flow.start()
        let store = StepFlowStore(flow: flow, initial: await flow.snapshot())
        let shown = try XCTUnwrap(store.snapshot.nextIndex)
        store.actions.next(shown, "고친 글", nil)
        for _ in 0..<500 where store.snapshot.nextIndex != 2 { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(store.snapshot.nextIndex, 2)
        store.actions.next(shown, "고친 글", nil)
        for _ in 0..<500 where store.rejection == nil { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(store.rejection, .stale(expected: 1, actual: 2))
        XCTAssertEqual(store.snapshot.nextIndex, 2)
        XCTAssertNil(store.snapshot.steps[1].handoff)
    }

    func testPanelFollowsState() {
        // 단추 글은 상태마다 다르다: 읽기 쉬운 이름으로 확인한다
        XCTAssertEqual(pausedSnap.nextIndex, 1)
        XCTAssertNil(runningSnap.nextIndex)
        XCTAssertTrue(runningSnap.canStop)
        XCTAssertFalse(refusedSnap.canStop)
    }
}
#endif
