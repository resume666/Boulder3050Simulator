//
//  Boulder3050SimulatorUITests.swift
//  Boulder3050SimulatorUITests
//
//  Created by 施昶澤 on 2026/12/7.
//







import XCTest
import UIKit
import Foundation
import CoreGraphics

final class Boulder3050SimulatorUITests: XCTestCase {

    private var currentApp: XCUIApplication?

    // MARK: - 測試初始化與清理

    override func setUpWithError() throws {

        continueAfterFailure = false

        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDownWithError() throws {

        if let app = currentApp {

            if (testRun?.failureCount ?? 0) > 0 {

                saveDiagnostics(
                    app,
                    message: "UI Test Failed"
                )
            }

            app.terminate()
        }

        currentApp = nil

        XCUIDevice.shared.orientation = .portrait
    }

    // MARK: - 穩定狀態輪詢機制

    private func waitUntil(
        timeout: TimeInterval = 30,
        condition: () -> Bool
    ) -> Bool {

        let deadline =
            ProcessInfo.processInfo.systemUptime + timeout

        repeat {

            if condition() {
                return true
            }

            let remaining = deadline -
                ProcessInfo.processInfo.systemUptime

            if remaining <= 0 {
                break
            }

            RunLoop.current.run(
                until: Date().addingTimeInterval(
                    min(0.25, remaining)
                )
            )

        } while ProcessInfo.processInfo.systemUptime < deadline

        // 最後重新確認一次實際狀態

        return condition()
    }

    // MARK: - 測試失敗截圖與診斷

    private func saveDiagnostics(
        _ app: XCUIApplication,
        message: String
    ) {

        let screenshot = XCTAttachment(
            screenshot: XCUIScreen.main.screenshot()
        )

        screenshot.name = "V6.3 Failure Screenshot"
        screenshot.lifetime = .keepAlways

        add(screenshot)

        let details = XCTAttachment(
            string: """
            Message: \(message)
            Orientation:
            \(XCUIDevice.shared.orientation.rawValue)
            App Frame:
            \(app.frame)
            Accessibility Hierarchy:
            \(app.debugDescription)
            """
        )

        details.name = "V6.3 Failure Diagnostics"
        details.lifetime = .keepAlways

        add(details)
    }

    // MARK: - 集中測試錯誤處理

    private func failure(
        _ message: String,
        app: XCUIApplication
    ) -> NSError {

        saveDiagnostics(app, message: message)

        return NSError(
            domain: "Boulder3050SimulatorUITests",
            code: 1,
            userInfo: [
                NSLocalizedDescriptionKey: message
            ]
        )
    }

    // MARK: - 有效視窗座標

    private func validFrame(_ frame: CGRect) -> Bool {

        !frame.isNull &&
        !frame.isEmpty &&
        frame.origin.x.isFinite &&
        frame.origin.y.isFinite &&
        frame.width.isFinite &&
        frame.height.isFinite &&
        frame.width > 0 &&
        frame.height > 0
    }

    private func windowFrame(
        _ app: XCUIApplication
    ) -> CGRect {

        let window = app.windows.firstMatch

        if window.exists {

            let frame = window.frame

            if validFrame(frame) {
                return frame
            }
        }

        return app.frame
    }

    // MARK: - 直向與橫向切換

    private func isLandscape(
        _ app: XCUIApplication
    ) -> Bool {

        let frame = windowFrame(app)

        return frame.width > frame.height
    }

    private func rotate(
        _ app: XCUIApplication,
        to orientation: UIDeviceOrientation
    ) throws {

        XCUIDevice.shared.orientation = orientation

        let success = waitUntil(timeout: 30) {

            let frame = self.windowFrame(app)

            guard self.validFrame(frame) else {
                return false
            }

            return orientation == .portrait
                ? frame.height > frame.width
                : frame.width > frame.height
        }

        guard success else {
            throw failure(
                "畫面方向切換失敗",
                app: app
            )
        }
    }

    // MARK: - App 啟動及前景驗證

    private func launchApp(
        arguments: [String] = ["--uitest-tone"]
    ) throws -> XCUIApplication {

        XCUIDevice.shared.orientation = .portrait

        let app = XCUIApplication()

        currentApp = app

        app.launchArguments += arguments

        app.launch()

        guard app.wait(
            for: .runningForeground,
            timeout: 60
        ) else {

            throw failure(
                "App 未正常進入前景",
                app: app
            )
        }

        try rotate(app, to: .portrait)

        return app
    }

    // MARK: - 音訊狀態讀取

    private func currentStatus(
        _ app: XCUIApplication
    ) -> String? {

        let status = app.staticTexts["audio.status"]

        guard status.exists else {
            return nil
        }

        return status.label.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
    }

    // MARK: - 音訊狀態驗證及最終重新確認

    private func waitStatus(
        _ app: XCUIApplication,
        _ expected: String,
        timeout: TimeInterval = 60
    ) throws {

        let success = waitUntil(timeout: timeout) {

            self.currentStatus(app) == expected
        }

        if success {
            return
        }

        // 避免 XCTest 查詢逾時後狀態已經正確

        let actual = currentStatus(app)

        if actual == expected {
            return
        }

        throw failure(
            """
            音訊狀態驗證失敗
            預期：\(expected)
            實際：\(actual ?? "Element Not Found")
            """,
            app: app
        )
    }

    // MARK: - 按鈕狀態驗證

    private func waitButtonTitle(
        _ app: XCUIApplication,
        expected: String
    ) throws {

        let button = app.buttons["audio.play"]

        guard waitUntil(timeout: 30, condition: {

            button.exists &&
            button.isEnabled &&
            button.label == expected

        }) else {

            throw failure(
                """
                播放按鈕狀態錯誤
                預期：\(expected)
                """,
                app: app
            )
        }
    }

    // MARK: - ScrollView 與可視範圍

    private func mainScroll(
        _ app: XCUIApplication
    ) -> XCUIElement {

        app.scrollViews["audio.scroll"]
    }

    private func viewport(
        _ app: XCUIApplication,
        scroll: XCUIElement
    ) -> CGRect {

        scroll.frame.intersection(windowFrame(app))
    }

    private func elementFrame(
        _ element: XCUIElement
    ) -> CGRect? {

        guard element.exists else {
            return nil
        }

        let frame = element.frame

        return validFrame(frame) ? frame : nil
    }

    // MARK: - 元件可視比例

    private func isVisible(
        _ element: XCUIElement,
        viewport: CGRect,
        minimumRatio: CGFloat = 0.75
    ) -> Bool {

        guard let frame = elementFrame(element),
              validFrame(viewport) else {
            return false
        }

        let intersection = frame.intersection(viewport)

        guard validFrame(intersection) else {
            return false
        }

        let ratio =
            intersection.width * intersection.height /
            (frame.width * frame.height)

        let center = CGPoint(
            x: frame.midX,
            y: frame.midY
        )

        return viewport.insetBy(
            dx: 2, dy: 6
        ).contains(center) && ratio >= minimumRatio
    }

    // MARK: - 捲動位置追蹤

    private func trackingPosition(
        _ element: XCUIElement,
        app: XCUIApplication
    ) -> CGFloat? {

        if let frame = elementFrame(element) {
            return frame.midY
        }

        return elementFrame(
            app.staticTexts["audio.modeTitle"]
        )?.midY
    }

    // MARK: - 精準座標捲動

    private func dragScroll(
        _ scroll: XCUIElement,
        viewport: CGRect,
        towardsBottom: Bool,
        distance: CGFloat,
        strategy: Int
    ) {

        let frame = scroll.frame

        guard validFrame(frame),
              validFrame(viewport) else {
            return
        }

        let maximum = viewport.height * 0.48

        let safeDistance = min(
            max(distance, min(35, maximum)),
            maximum
        )

        let centerY = viewport.midY

        let startY = towardsBottom
            ? centerY + safeDistance / 2
            : centerY - safeDistance / 2

        let endY = towardsBottom
            ? centerY - safeDistance / 2
            : centerY + safeDistance / 2

        let x: CGFloat

        switch strategy % 4 {

        case 0:
            x = viewport.maxX - 10

        case 1:
            x = viewport.minX + 10

        case 2:
            x = viewport.minX +
                viewport.width * 0.25

        default:
            x = viewport.midX
        }

        let start = scroll.coordinate(
            withNormalizedOffset: CGVector(
                dx: (x - frame.minX) / frame.width,
                dy: (startY - frame.minY) / frame.height
            )
        )

        let end = scroll.coordinate(
            withNormalizedOffset: CGVector(
                dx: (x - frame.minX) / frame.width,
                dy: (endY - frame.minY) / frame.height
            )
        )

        start.press(
            forDuration: 0.10,
            thenDragTo: end
        )
    }

    // MARK: - 元件自動定位

    private func reveal(
        _ element: XCUIElement,
        in app: XCUIApplication,
        minimumRatio: CGFloat = 0.75
    ) throws {

        let scroll = mainScroll(app)

        guard scroll.waitForExistence(timeout: 15) else {

            throw failure(
                "找不到 audio.scroll",
                app: app
            )
        }

        var stalledCount = 0

        for attempt in 0..<24 {

            let visibleArea = viewport(
                app,
                scroll: scroll
            )

            guard validFrame(visibleArea) else {

                throw failure(
                    "ScrollView 可視範圍無效",
                    app: app
                )
            }

            if isVisible(
                element,
                viewport: visibleArea,
                minimumRatio: minimumRatio
            ) {
                return
            }

            let oldPosition = trackingPosition(
                element,
                app: app
            )

            let direction: Bool
            let distance: CGFloat

            if let frame = elementFrame(element) {

                let difference =
                    frame.midY - visibleArea.midY

                direction = abs(difference) > 4
                    ? difference > 0
                    : attempt % 2 == 0

                distance = min(
                    max(abs(difference), 35),
                    visibleArea.height * 0.48
                )

            } else {

                direction =
                    (attempt / 8) % 2 == 0

                distance =
                    visibleArea.height * 0.40
            }

            dragScroll(
                scroll,
                viewport: visibleArea,
                towardsBottom: direction,
                distance: distance,
                strategy: stalledCount
            )

            let newPosition = trackingPosition(
                element,
                app: app
            )

            if let oldPosition = oldPosition,
               let newPosition = newPosition {

                stalledCount =
                    abs(newPosition - oldPosition) < 3
                    ? stalledCount + 1
                    : 0

            } else {

                stalledCount += 1
            }
        }

        if isVisible(
            element,
            viewport: viewport(app, scroll: scroll),
            minimumRatio: minimumRatio
        ) {
            return
        }

        throw failure(
            "元件無法移入可視範圍",
            app: app
        )
    }

    // MARK: - 安全座標點擊

    private func tap(
        _ element: XCUIElement,
        in app: XCUIApplication
    ) throws {

        try reveal(element, in: app)

        guard element.exists,
              element.isEnabled else {

            throw failure(
                "介面元件不存在或未啟用",
                app: app
            )
        }

        element.coordinate(
            withNormalizedOffset: CGVector(
                dx: 0.5,
                dy: 0.5
            )
        ).tap()
    }

    // MARK: - 目前數字音量

    private func currentVolume(
        _ app: XCUIApplication
    ) -> Int? {

        let label = app.staticTexts["audio.volumeValue"]

        guard label.exists else {
            return nil
        }

        return Int(
            label.label
                .replacingOccurrences(
                    of: "VOLUME",
                    with: ""
                )
                .trimmingCharacters(
                    in: .whitespacesAndNewlines
                )
        )
    }

    // MARK: - 精準音量滑桿拖曳

    private func dragVolumeSlider(
        _ slider: XCUIElement,
        target: CGFloat,
        inset: CGFloat,
        app: XCUIApplication
    ) throws {

        try reveal(
            slider,
            in: app,
            minimumRatio: 0.95
        )

        guard let frame = elementFrame(slider),
              frame.width > 50,
              let number = currentVolume(app) else {

            throw failure(
                "無法取得滑桿位置",
                app: app
            )
        }

        let current = CGFloat(
            min(max(number, 0), 100)
        ) / 100

        let safeInset = min(
            max(inset, 8),
            frame.width / 4
        )

        let trackWidth =
            frame.width - safeInset * 2

        let startX = (
            safeInset + trackWidth * current
        ) / frame.width

        let endPosition: CGFloat

        if target <= 0 {
            endPosition = 2
        } else if target >= 1 {
            endPosition = frame.width - 2
        } else {
            endPosition = safeInset +
                trackWidth * target
        }

        let start = slider.coordinate(
            withNormalizedOffset: CGVector(
                dx: startX,
                dy: 0.5
            )
        )

        let end = slider.coordinate(
            withNormalizedOffset: CGVector(
                dx: endPosition / frame.width,
                dy: 0.5
            )
        )

        start.press(
            forDuration: 0.15,
            thenDragTo: end
        )
    }

    // MARK: - 橫向音量中間位置備援

    private func moveSliderToMiddle(
        _ slider: XCUIElement,
        app: XCUIApplication
    ) throws -> Bool {

        func reachedMiddle() -> Bool {

            guard let volume = currentVolume(app) else {
                return false
            }

            return (35...65).contains(volume)
        }

        if reachedMiddle() {
            return true
        }

        if slider.isHittable {

            slider.adjust(
                toNormalizedSliderPosition: 0.5
            )

            if waitUntil(
                timeout: 5,
                condition: reachedMiddle
            ) {
                return true
            }
        }

        for inset: CGFloat in [16, 20, 12, 24] {

            try dragVolumeSlider(
                slider,
                target: 0.5,
                inset: inset,
                app: app
            )

            if waitUntil(
                timeout: 5,
                condition: reachedMiddle
            ) {
                return true
            }
        }

        return false
    }

    // MARK: - 音量控制及結果驗證

    private func setVolume(
        _ value: CGFloat,
        in app: XCUIApplication
    ) throws {

        let slider = app.sliders["audio.volume"]

        try reveal(
            slider,
            in: app,
            minimumRatio: 0.95
        )

        guard slider.exists,
              slider.isEnabled else {

            throw failure(
                "音量滑桿未啟用",
                app: app
            )
        }

        let target = min(max(value, 0), 1)

        let expected = Int(
            (target * 100).rounded()
        )

        func reachedTarget() -> Bool {
            currentVolume(app) == expected
        }

        if reachedTarget() {
            return
        }

        if slider.isHittable {

            slider.adjust(
                toNormalizedSliderPosition: target
            )

            if waitUntil(
                timeout: 5,
                condition: reachedTarget
            ) {
                return
            }
        }

        if isLandscape(app) {

            let current = currentVolume(app) ?? -1

            let requiresMiddle =
                (current == 0 && expected == 100) ||
                (current == 100 && expected == 0)

            if requiresMiddle {

                _ = try moveSliderToMiddle(
                    slider,
                    app: app
                )
            }
        }

        if slider.isHittable {

            slider.adjust(
                toNormalizedSliderPosition: target
            )

            if waitUntil(
                timeout: 5,
                condition: reachedTarget
            ) {
                return
            }
        }

        for inset: CGFloat in [16, 20, 12, 24] {

            try dragVolumeSlider(
                slider,
                target: target,
                inset: inset,
                app: app
            )

            if waitUntil(
                timeout: 5,
                condition: reachedTarget
            ) {
                return
            }
        }

        let actual = currentVolume(app)

        if actual == expected {
            return
        }

        throw failure(
            """
            音量控制失敗
            預期：\(expected)
            實際：\(String(describing: actual))
            Slider：\(slider.frame)
            """,
            app: app
        )
    }

    // MARK: - 六種音響模式切換

    private func selectMode(
        _ name: String,
        expectedTitle: String,
        app: XCUIApplication
    ) throws {

        let button = app.segmentedControls["audio.mode"]
            .buttons[name]

        try tap(button, in: app)

        let title = app.staticTexts["audio.modeTitle"]

        guard waitUntil(timeout: 20, condition: {

            title.exists &&
            title.label == expectedTitle

        }) else {

            throw failure(
                "音響模式切換失敗：\(expectedTitle)",
                app: app
            )
        }
    }

    // MARK: - 播放與停止控制

    private func play(
        _ app: XCUIApplication
    ) throws {

        try waitButtonTitle(
            app,
            expected: "▶ PLAY"
        )

        try tap(
            app.buttons["audio.play"],
            in: app
        )

        try waitStatus(
            app,
            "PLAYING",
            timeout: 90
        )

        try waitButtonTitle(
            app,
            expected: "■ STOP"
        )
    }

    private func stop(
        _ app: XCUIApplication
    ) throws {

        try waitButtonTitle(
            app,
            expected: "■ STOP"
        )

        try tap(
            app.buttons["audio.play"],
            in: app
        )

        try waitStatus(
            app,
            "STOPPED",
            timeout: 60
        )

        try waitButtonTitle(
            app,
            expected: "▶ PLAY"
        )
    }

    // MARK: - 左右聲道功率表

    private func meter(
        _ identifier: String,
        app: XCUIApplication
    ) -> XCUIElement {

        app.descendants(matching: .any)
            .matching(identifier: identifier)
            .firstMatch
    }

    private func meterValue(
        _ element: XCUIElement
    ) -> Int? {

        guard element.exists,
              let value = element.value as? String else {
            return nil
        }

        return Int(
            value.replacingOccurrences(
                of: "%",
                with: ""
            )
            .trimmingCharacters(
                in: .whitespacesAndNewlines
            )
        )
    }

    // MARK: - 雙功率表動態運作驗證

    private func waitForMovingMeters(
        _ app: XCUIApplication
    ) throws {

        let left = meter("meter.left", app: app)
        let right = meter("meter.right", app: app)

        guard waitUntil(timeout: 30, condition: {

            guard let l = self.meterValue(left),
                  let r = self.meterValue(right) else {
                return false
            }

            return (1...100).contains(l) &&
                (1...100).contains(r)

        }) else {

            throw failure(
                """
                左右聲道功率表未正常運作
                Left: \(String(describing: meterValue(left)))
                Right: \(String(describing: meterValue(right)))
                """,
                app: app
            )
        }
    }

    // MARK: - 左右聲道功率表歸零

    private func verifyMetersReset(
        _ app: XCUIApplication
    ) throws {

        let left = meter("meter.left", app: app)
        let right = meter("meter.right", app: app)

        guard waitUntil(timeout: 30, condition: {

            self.meterValue(left) == 0 &&
            self.meterValue(right) == 0

        }) else {

            throw failure(
                "左右聲道功率表未正常歸零",
                app: app
            )
        }
    }

    // MARK: - 播放時間歸零

    private func verifyTimeReset(
        _ app: XCUIApplication
    ) throws {

        let time = app.staticTexts["audio.time"]

        guard waitUntil(timeout: 15, condition: {

            time.exists &&
            time.label == "00:00"

        }) else {

            throw failure(
                "播放時間未正常歸零",
                app: app
            )
        }
    }

    // MARK: - 保存實際驗收畫面

    private func saveScreenshot(
        _ app: XCUIApplication,
        name: String
    ) {

        let attachment = XCTAttachment(
            screenshot: app.screenshot()
        )

        attachment.name = name
        attachment.lifetime = .keepAlways

        add(attachment)
    }

    // MARK: - 冰藍色雙功率表截圖

    private func captureMeters(
        _ app: XCUIApplication,
        name: String
    ) throws {

        let left = meter("meter.left", app: app)
        let right = meter("meter.right", app: app)

        try reveal(
            left,
            in: app,
            minimumRatio: 0.95
        )

        try reveal(
            right,
            in: app,
            minimumRatio: 0.95
        )

        let visibleArea = viewport(
            app,
            scroll: mainScroll(app)
        )

        guard isVisible(
            left,
            viewport: visibleArea,
            minimumRatio: 0.95
        ),
        isVisible(
            right,
            viewport: visibleArea,
            minimumRatio: 0.95
        ) else {

            throw failure(
                "雙功率表未完整進入畫面",
                app: app
            )
        }

        saveScreenshot(app, name: name)

        let leftImage = XCTAttachment(
            screenshot: left.screenshot()
        )

        leftImage.name = "\(name) - LEFT"
        leftImage.lifetime = .keepAlways

        add(leftImage)

        let rightImage = XCTAttachment(
            screenshot: right.screenshot()
        )

        rightImage.name = "\(name) - RIGHT"
        rightImage.lifetime = .keepAlways

        add(rightImage)
    }

    // MARK: - Console 執行紀錄

    private func consoleText(
        _ app: XCUIApplication
    ) -> String? {

        let console = app.textViews["console.text"]

        guard console.exists else {
            return nil
        }

        return console.value as? String
    }

    // MARK: - 01. 六種模式與播放停止

    func testSixModesPlaybackAndStop() throws {

        let app = try launchApp()

        try waitStatus(app, "READY")

        try play(app)

        let modes: [(String, String)] = [

            ("原音", "Original"),

            ("前級", "Audio Research REF 20"),

            ("後級", "Boulder 3050"),

            ("Focal", "Focal Grande Utopia EM Evo"),

            ("前後級", "REF 20 + Boulder 3050"),

            ("全套", "REF 20 + Boulder 3050 + Focal")
        ]

        for (name, title) in modes {

            try selectMode(
                name,
                expectedTitle: title,
                app: app
            )

            try waitStatus(app, "PLAYING")
        }

        try stop(app)
        try verifyTimeReset(app)
        try verifyMetersReset(app)

        try play(app)
        try waitForMovingMeters(app)
        try stop(app)
        try verifyMetersReset(app)

        print("[UI Test] Six Modes PASSED")
    }

    // MARK: - 02. 音量邊界與功率表歸零

    func testVolumeBoundariesAndMeterReset() throws {

        let app = try launchApp()

        try waitStatus(app, "READY")

        try setVolume(0, in: app)

        XCTAssertEqual(currentVolume(app), 0)

        try setVolume(1, in: app)

        XCTAssertEqual(currentVolume(app), 100)

        try play(app)

        try waitForMovingMeters(app)

        try setVolume(0, in: app)

        try verifyMetersReset(app)

        try setVolume(1, in: app)

        try waitForMovingMeters(app)

        try stop(app)
        try verifyMetersReset(app)
        try verifyTimeReset(app)

        print("[UI Test] Volume Boundaries PASSED")
    }

    // MARK: - 03. 音檔錯誤及重新載入

    func testMissingAudioRetryRecovers() throws {

        let app = try launchApp(
            arguments: ["--uitest-missing-once"]
        )

        try waitStatus(app, "ERROR")

        try waitButtonTitle(
            app,
            expected: "↻ RETRY"
        )

        try tap(
            app.buttons["audio.play"],
            in: app
        )

        try waitStatus(app, "READY")

        try waitButtonTitle(
            app,
            expected: "▶ PLAY"
        )

        try play(app)
        try waitForMovingMeters(app)
        try stop(app)
        try verifyMetersReset(app)

        print("[UI Test] Audio Retry PASSED")
    }

    // MARK: - 04. 背景停止及重新播放

    func testBackgroundStopsPlaybackAndCanRestart() throws {

        let app = try launchApp()

        try waitStatus(app, "READY")

        try play(app)

        try waitForMovingMeters(app)

        XCUIDevice.shared.press(.home)

        guard waitUntil(timeout: 30, condition: {

            app.state == .runningBackground ||
            app.state == .runningBackgroundSuspended

        }) else {

            throw failure(
                "App 未正常進入背景",
                app: app
            )
        }

        app.activate()

        guard app.wait(
            for: .runningForeground,
            timeout: 60
        ) else {

            throw failure(
                "App 無法恢復前景",
                app: app
            )
        }

        try rotate(app, to: .portrait)

        try waitStatus(
            app,
            "STOPPED",
            timeout: 90
        )

        try waitButtonTitle(
            app,
            expected: "▶ PLAY"
        )

        try verifyMetersReset(app)

        try verifyTimeReset(app)

        // 完整確認回到前景後才重新播放

        try play(app)

        try waitStatus(
            app,
            "PLAYING",
            timeout: 90
        )

        try waitForMovingMeters(app)

        try stop(app)

        try verifyMetersReset(app)
        try verifyTimeReset(app)

        print("[UI Test] Background Restart PASSED")
    }

    // MARK: - 05. AI 熱管理及 Console

    func testThermalReadoutAndClearConsole() throws {

        let app = try launchApp()

        try waitStatus(app, "READY")

        try selectMode(
            "全套",
            expectedTitle:
                "REF 20 + Boulder 3050 + Focal",
            app: app
        )

        try play(app)

        let thermal = app.descendants(matching: .any)
            .matching(identifier: "thermal.readout")
            .firstMatch

        guard waitUntil(timeout: 30, condition: {

            thermal.exists &&
            thermal.label.contains("AI 推論 / AUTO")

        }) else {

            throw failure(
                "AI 智慧熱管理未進入推論狀態",
                app: app
            )
        }

        XCTAssertTrue(
            thermal.label.contains("REF 20")
        )

        XCTAssertTrue(
            thermal.label.contains("BOULDER LEFT")
        )

        XCTAssertTrue(
            thermal.label.contains("BOULDER RIGHT")
        )

        XCTAssertTrue(
            thermal.label.contains("5分鐘預測")
        )

        try stop(app)

        guard waitUntil(timeout: 20, condition: {

            thermal.exists &&
            thermal.label.contains("STANDBY")

        }) else {

            throw failure(
                "熱管理未進入待機降溫模式",
                app: app
            )
        }

        guard waitUntil(timeout: 15, condition: {

            guard let text = self.consoleText(app) else {
                return false
            }

            return !text.isEmpty

        }) else {

            throw failure(
                "找不到 Console 執行紀錄",
                app: app
            )
        }

        try tap(
            app.buttons["console.clear"],
            in: app
        )

        let console = app.textViews["console.text"]

        guard waitUntil(timeout: 20, condition: {

            guard console.exists else {
                return false
            }

            if console.value == nil {
                return true
            }

            return (console.value as? String)?
                .isEmpty == true

        }) else {

            throw failure(
                "Console 清除失敗",
                app: app
            )
        }

        print("[UI Test] Thermal Console PASSED")
    }

    // MARK: - 06. Amazing Grace 真實音檔

    func testBundledMusicPreparationAndPlayback() throws {

        let app = try launchApp(arguments: [])

        try waitStatus(
            app,
            "READY",
            timeout: 180
        )

        try play(app)
        try stop(app)
        try verifyMetersReset(app)
        try verifyTimeReset(app)

        print("[UI Test] Bundled Music PASSED")
    }

    // MARK: - 07. 冰藍色雙功率表完整生命週期

    func testIceBlueMeterPlaybackLifecycle() throws {

        let app = try launchApp()

        try waitStatus(app, "READY")

        try verifyMetersReset(app)

        try selectMode(
            "全套",
            expectedTitle:
                "REF 20 + Boulder 3050 + Focal",
            app: app
        )

        try setVolume(1, in: app)

        try play(app)

        try waitForMovingMeters(app)

        try captureMeters(
            app,
            name: "V6.3 Ice Blue Meter - PLAYING"
        )

        try stop(app)

        try verifyMetersReset(app)

        try captureMeters(
            app,
            name: "V6.3 Ice Blue Meter - STOPPED"
        )

        guard waitUntil(timeout: 20, condition: {

            guard let text = self.consoleText(app) else {
                return false
            }

            return text.contains(
                "Ice Blue VU Backlight: ON"
            ) &&
            text.contains(
                "Ice Blue VU Backlight: OFF"
            )

        }) else {

            throw failure(
                "冰藍色功率表開關紀錄不完整",
                app: app
            )
        }

        try play(app)
        try waitForMovingMeters(app)
        try stop(app)
        try verifyMetersReset(app)

        print("[UI Test] Ice Blue Meter PASSED")
    }

    // MARK: - 08. 橫向介面操作相容性

    func testLandscapeInterfaceCompatibility() throws {

        let app = try launchApp()

        try waitStatus(app, "READY")

        try rotate(app, to: .landscapeLeft)

        XCTAssertTrue(isLandscape(app))

        try selectMode(
            "全套",
            expectedTitle:
                "REF 20 + Boulder 3050 + Focal",
            app: app
        )

        try setVolume(0, in: app)

        XCTAssertEqual(currentVolume(app), 0)

        print("[Landscape Test] VOLUME 00 PASSED")

        try setVolume(1, in: app)

        XCTAssertEqual(currentVolume(app), 100)

        print("[Landscape Test] VOLUME 100 PASSED")

        saveScreenshot(
            app,
            name: "V6.3 Landscape - VOLUME 100"
        )

        try play(app)

        try waitForMovingMeters(app)

        try captureMeters(
            app,
            name: "V6.3 Landscape - PLAYING"
        )

        try stop(app)

        try verifyMetersReset(app)

        try rotate(app, to: .portrait)

        XCTAssertFalse(isLandscape(app))

        try play(app)
        try waitForMovingMeters(app)
        try stop(app)
        try verifyMetersReset(app)

        print("[UI Test] Landscape PASSED")
    }
}
