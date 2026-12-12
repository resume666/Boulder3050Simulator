//
//  CoverageCompletionTests.swift
//  Boulder3050SimulatorTests
//
//  Created by 施昶澤 on 2026/12/12.
//

import XCTest
import UIKit
import AVFoundation
import CoreGraphics

@testable import Boulder3050Simulator

// MARK: - 共用音訊測試資料

private enum CoverageFixtures {

    static func makeBuffer(
        sampleRate: Double = 44100,
        channels: AVAudioChannelCount = 2,
        frames: AVAudioFrameCount = 512
    ) throws -> AVAudioPCMBuffer {

        guard let format = AVAudioFormat(
            standardFormatWithSampleRate: sampleRate,
            channels: channels
        ),
        let buffer = AVAudioPCMBuffer(
            pcmFormat: format,
            frameCapacity: frames
        ),
        let data = buffer.floatChannelData else {
            throw AudioError.allocationFailed
        }

        buffer.frameLength = frames

        for channel in 0..<Int(channels) {
            for index in 0..<Int(frames) {
                data[channel][index] = Float(
                    0.2 * sin(
                        2 * Double.pi * 440 *
                        Double(index) / sampleRate
                    )
                )
            }
        }

        return buffer
    }

    static func makeAudio(
        sampleRate: Double = 44100
    ) throws -> PreparedAudio {

        let buffers = try AudioMode.allCases.map { _ in
            try makeBuffer(sampleRate: sampleRate)
        }

        return PreparedAudio(
            buffers: buffers,
            logs: ["Coverage Test Audio Ready"]
        )
    }
}

// MARK: - 安全模擬音訊播放引擎

private final class MockPlaybackEngine:
    AudioPlaybackControlling {

    private let graph = AVAudioEngine()

    private(set) var players: [AVAudioPlayerNode] = []

    let provideRenderNodes: Bool

    var configureError: Error?
    var startError: Error?
    var stopError: Error?

    private(set) var configureCount = 0
    private(set) var startCount = 0
    private(set) var stopCount = 0

    private(set) var selectedMode: AudioMode = .original
    private(set) var volume: Float = 0.5

    private(set) var lastReleaseSession = true

    init(provideRenderNodes: Bool = false) {
        self.provideRenderNodes = provideRenderNodes
    }

    // MARK: - 安全配置模擬播放節點

    func configure(_ audio: PreparedAudio) throws {

        configureCount += 1

        if let error = configureError {
            throw error
        }

        for player in players {
            graph.detach(player)
        }

        players.removeAll()

        // 一般單元測試不需要真實音訊節點

        guard provideRenderNodes else {
            return
        }

        // 渲染測試必須使用已連接引擎的節點

        for buffer in audio.buffers {

            let player = AVAudioPlayerNode()

            graph.attach(player)

            graph.connect(
                player,
                to: graph.mainMixerNode,
                format: buffer.format
            )

            players.append(player)
        }

        // 不啟動真實音訊引擎
    }

    func select(_ mode: AudioMode) {
        selectedMode = mode
    }

    func setVolume(_ value: Float) {
        volume = value
    }

    func start(
        _ audio: PreparedAudio,
        mode: AudioMode
    ) throws {

        startCount += 1
        selectedMode = mode

        if let error = startError {
            throw error
        }
    }

    func stop(releaseSession: Bool) throws {

        stopCount += 1
        lastReleaseSession = releaseSession

        if let error = stopError {
            throw error
        }
    }
}

// MARK: - 最終覆蓋率補強測試

final class CoverageCompletionTests: XCTestCase {

    // MARK: - 共用控制器設定

    @MainActor
    private func makeController(
        appear: Bool = true,
        waitUntilReady: Bool = true,
        provideRenderNodes: Bool = false
    ) -> (
        controller: ViewController,
        engine: MockPlaybackEngine
    ) {

        let controller = ViewController()

        let engine = MockPlaybackEngine(
            provideRenderNodes: provideRenderNodes
        )

        controller.playback = engine

        controller.audioLoader = { _ in
            try CoverageFixtures.makeAudio()
        }

        controller.loadViewIfNeeded()

        if appear {

            controller.beginAppearanceTransition(
                true,
                animated: false
            )

            controller.endAppearanceTransition()

            controller.appActivated()
        }

        if waitUntilReady {

            waitForPreparation(controller)

            XCTAssertNotNil(controller.prepared)

            XCTAssertEqual(
                controller.statusLabel.text,
                "READY"
            )
        }

        return (controller, engine)
    }

    // MARK: - 音訊準備等待機制

    @MainActor
    private func waitForPreparation(
        _ controller: ViewController,
        timeout: TimeInterval = 15
    ) {

        let deadline = Date().addingTimeInterval(timeout)

        while controller.preparing && Date() < deadline {

            RunLoop.main.run(
                until: Date().addingTimeInterval(0.02)
            )
        }

        XCTAssertFalse(
            controller.preparing,
            "音訊準備超過等待時間"
        )
    }

    // MARK: - 01. Scene 初始化保護與資源釋放

    @MainActor
    func testSceneDelegateDisconnect() throws {

        let delegate = SceneDelegate()

        // 驗證無效 UIWindowScene

        delegate.configureWindow(in: nil)

        XCTAssertNil(delegate.window)

        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first
        )

        let fixture = makeController()

        let controller = fixture.controller
        let engine = fixture.engine

        let window = UIWindow(windowScene: scene)

        window.rootViewController = controller
        delegate.window = window

        controller.startPlayback()

        XCTAssertTrue(controller.isPlaying)
        XCTAssertTrue(controller.leftMeter.isBacklightOn)
        XCTAssertTrue(controller.rightMeter.isBacklightOn)

        delegate.sceneDidBecomeActive(scene)
        delegate.sceneWillResignActive(scene)
        delegate.sceneWillEnterForeground(scene)
        delegate.sceneDidEnterBackground(scene)

        delegate.sceneDidDisconnect(scene)

        XCTAssertNil(delegate.window)
        XCTAssertFalse(controller.visible)
        XCTAssertFalse(controller.isPlaying)
        XCTAssertFalse(controller.leftMeter.isBacklightOn)
        XCTAssertFalse(controller.rightMeter.isBacklightOn)

        XCTAssertGreaterThan(engine.stopCount, 0)

        delegate.sceneDidDisconnect(scene)

        XCTAssertNil(delegate.window)

        print("[Coverage] SceneDelegate PASSED")
    }

    // MARK: - 02. 畫面離開與停止播放

    @MainActor
    func testViewDidDisappearStopsPlayback() {

        let fixture = makeController()
        let controller = fixture.controller

        defer {
            controller.sceneDisconnected()
        }

        controller.startPlayback()

        XCTAssertTrue(controller.visible)
        XCTAssertTrue(controller.isPlaying)

        controller.beginAppearanceTransition(
            false,
            animated: false
        )

        controller.endAppearanceTransition()

        XCTAssertFalse(controller.visible)
        XCTAssertFalse(controller.isPlaying)

        XCTAssertEqual(
            controller.statusLabel.text,
            "STOPPED"
        )

        XCTAssertEqual(
            controller.timeLabel.text,
            "00:00"
        )

        XCTAssertEqual(
            controller.leftMeter.displayedLevel, 0
        )

        XCTAssertEqual(
            controller.rightMeter.displayedLevel, 0
        )

        XCTAssertFalse(controller.leftMeter.isBacklightOn)
        XCTAssertFalse(controller.rightMeter.isBacklightOn)

        print("[Coverage] ViewDidDisappear PASSED")
    }

    // MARK: - 03. 音訊中斷後自動恢復

    @MainActor
    func testInterruptionAutomaticResume() {

        let fixture = makeController()
        let controller = fixture.controller
        let engine = fixture.engine

        defer {
            controller.sceneDisconnected()
        }

        controller.startPlayback()

        XCTAssertTrue(controller.isPlaying)
        XCTAssertEqual(engine.startCount, 1)

        controller.startPlayback()

        XCTAssertEqual(engine.startCount, 1)

        controller.handleInterruption(
            .began,
            options: 0
        )

        XCTAssertTrue(
            controller.interruption.isInterrupted
        )

        XCTAssertFalse(controller.isPlaying)
        XCTAssertFalse(engine.lastReleaseSession)

        XCTAssertEqual(
            controller.statusLabel.text,
            "INTERRUPTED"
        )

        controller.startPlayback()

        XCTAssertFalse(controller.isPlaying)

        controller.handleInterruption(
            .ended,
            options: AVAudioSession.InterruptionOptions
                .shouldResume.rawValue
        )

        XCTAssertFalse(
            controller.interruption.isInterrupted
        )

        XCTAssertTrue(controller.isPlaying)
        XCTAssertEqual(engine.startCount, 2)

        XCTAssertEqual(
            controller.statusLabel.text,
            "PLAYING"
        )

        print("[Coverage] Automatic Resume PASSED")
    }

    // MARK: - 04. 取消音訊自動恢復

    @MainActor
    func testCancelInterruptionResume() {

        let fixture = makeController()
        let controller = fixture.controller
        let engine = fixture.engine

        defer {
            controller.sceneDisconnected()
        }

        controller.startPlayback()

        controller.handleInterruption(
            .began,
            options: 0
        )

        controller.togglePlayback()

        XCTAssertTrue(
            controller.console.text.contains(
                "已取消中斷後自動恢復播放"
            )
        )

        controller.handleInterruption(
            .ended,
            options: AVAudioSession.InterruptionOptions
                .shouldResume.rawValue
        )

        XCTAssertFalse(controller.isPlaying)
        XCTAssertEqual(engine.startCount, 1)

        XCTAssertEqual(
            controller.statusLabel.text,
            "STOPPED"
        )

        print("[Coverage] Cancel Resume PASSED")
    }

    // MARK: - 05. 背景播放保護

    @MainActor
    func testBackgroundPreventsResume() {

        let fixture = makeController()
        let controller = fixture.controller
        let engine = fixture.engine

        defer {
            controller.sceneDisconnected()
        }

        controller.startPlayback()

        controller.handleInterruption(
            .began,
            options: 0
        )

        controller.appBackground()

        XCTAssertFalse(controller.isPlaying)

        controller.startPlayback()

        XCTAssertFalse(controller.isPlaying)

        controller.handleInterruption(
            .ended,
            options: AVAudioSession.InterruptionOptions
                .shouldResume.rawValue
        )

        XCTAssertEqual(engine.startCount, 1)

        controller.appForeground()
        controller.appActivated()

        controller.startPlayback()

        XCTAssertTrue(controller.isPlaying)
        XCTAssertEqual(engine.startCount, 2)

        print("[Coverage] Background Protection PASSED")
    }

    // MARK: - 06. 音訊準備期間中斷

    @MainActor
    func testInterruptionDuringPreparation() {

        let fixture = makeController(
            appear: false,
            waitUntilReady: false
        )

        let controller = fixture.controller

        defer {
            controller.sceneDisconnected()
        }

        XCTAssertTrue(controller.preparing)

        let attempts = controller.prepareAttempts

        controller.prepareAudio()

        XCTAssertEqual(
            controller.prepareAttempts,
            attempts
        )

        controller.startPlayback()

        XCTAssertFalse(controller.isPlaying)

        controller.handleInterruption(
            .began,
            options: 0
        )

        XCTAssertEqual(
            controller.statusLabel.text,
            "INTERRUPTED"
        )

        controller.handleInterruption(
            .ended,
            options: 0
        )

        XCTAssertEqual(
            controller.statusLabel.text,
            "PROCESSING"
        )

        controller.handleInterruption(
            .began,
            options: 0
        )

        waitForPreparation(controller)

        XCTAssertNotNil(controller.prepared)

        XCTAssertEqual(
            controller.statusLabel.text,
            "INTERRUPTED"
        )

        XCTAssertEqual(
            controller.playButton.title(for: .normal),
            "取消自動恢復"
        )

        controller.handleInterruption(
            .ended,
            options: AVAudioSession.InterruptionOptions
                .shouldResume.rawValue
        )

        XCTAssertFalse(controller.isPlaying)

        XCTAssertEqual(
            controller.statusLabel.text,
            "STOPPED"
        )

        controller.startPlayback()

        XCTAssertFalse(controller.isPlaying)

        controller.appForeground()

        print("[Coverage] Preparation Interruption PASSED")
    }

    // MARK: - 07. 音檔準備失敗與重新嘗試

    @MainActor
    func testPreparationFailureAndRetry() {

        let controller = ViewController()
        let engine = MockPlaybackEngine()

        controller.playback = engine

        controller.audioLoader = { attempt in

            if attempt == 1 {
                throw AudioError.missingFile
            }

            return try CoverageFixtures.makeAudio()
        }

        defer {
            controller.sceneDisconnected()
        }

        controller.loadViewIfNeeded()

        waitForPreparation(controller)

        XCTAssertNil(controller.prepared)

        XCTAssertEqual(
            controller.statusLabel.text,
            "ERROR"
        )

        XCTAssertEqual(
            controller.playButton.title(for: .normal),
            "↻ RETRY"
        )

        XCTAssertEqual(engine.configureCount, 0)

        controller.togglePlayback()

        waitForPreparation(controller)

        XCTAssertNotNil(controller.prepared)

        XCTAssertEqual(
            controller.prepareAttempts,
            2
        )

        XCTAssertEqual(engine.configureCount, 1)

        XCTAssertEqual(
            controller.statusLabel.text,
            "READY"
        )

        // 不建立未連接引擎的播放器

        XCTAssertTrue(engine.players.isEmpty)

        print("[Coverage] Preparation Retry PASSED")
    }

    // MARK: - 08. 播放引擎配置失敗與恢復

    @MainActor
    func testConfigureFailureAndRecovery() {

        let controller = ViewController()
        let engine = MockPlaybackEngine()

        engine.configureError =
            AudioError.invalidPlaybackState

        controller.playback = engine

        controller.audioLoader = { _ in
            try CoverageFixtures.makeAudio()
        }

        defer {
            controller.sceneDisconnected()
        }

        controller.loadViewIfNeeded()

        waitForPreparation(controller)

        XCTAssertEqual(
            controller.statusLabel.text,
            "ERROR"
        )

        XCTAssertNil(controller.prepared)

        engine.configureError = nil

        controller.togglePlayback()

        waitForPreparation(controller)

        XCTAssertNotNil(controller.prepared)

        XCTAssertEqual(
            controller.statusLabel.text,
            "READY"
        )

        XCTAssertEqual(engine.configureCount, 2)

        print("[Coverage] Configure Recovery PASSED")
    }

    // MARK: - 09. 播放失敗及錯誤恢復

    @MainActor
    func testStartPlaybackFailure() {

        let fixture = makeController()
        let controller = fixture.controller
        let engine = fixture.engine

        defer {
            controller.sceneDisconnected()
        }

        engine.startError =
            AudioError.invalidPlaybackState

        controller.startPlayback()

        XCTAssertFalse(controller.isPlaying)

        XCTAssertEqual(
            controller.statusLabel.text,
            "ERROR"
        )

        XCTAssertEqual(
            controller.playButton.title(for: .normal),
            "▶ PLAY"
        )

        XCTAssertFalse(controller.leftMeter.isBacklightOn)
        XCTAssertFalse(controller.rightMeter.isBacklightOn)

        engine.startError = nil

        controller.startPlayback()

        XCTAssertTrue(controller.isPlaying)

        XCTAssertEqual(
            controller.statusLabel.text,
            "PLAYING"
        )

        print("[Coverage] Start Recovery PASSED")
    }

    // MARK: - 10. 停止播放失敗保護

    @MainActor
    func testStopPlaybackFailure() {

        let fixture = makeController()
        let controller = fixture.controller
        let engine = fixture.engine

        defer {
            engine.stopError = nil
            controller.sceneDisconnected()
        }

        controller.startPlayback()

        XCTAssertTrue(controller.isPlaying)

        engine.stopError =
            AudioError.invalidPlaybackState

        controller.stopPlayback()

        XCTAssertFalse(controller.isPlaying)
        XCTAssertFalse(controller.leftMeter.isBacklightOn)
        XCTAssertFalse(controller.rightMeter.isBacklightOn)

        XCTAssertEqual(
            controller.timeLabel.text,
            "00:00"
        )

        XCTAssertEqual(
            controller.leftMeter.accessibilityValue,
            "0%"
        )

        XCTAssertEqual(
            controller.rightMeter.accessibilityValue,
            "0%"
        )

        XCTAssertTrue(
            controller.console.text.contains(
                AudioError.invalidPlaybackState
                    .localizedDescription
            )
        )

        engine.stopError = nil

        controller.startPlayback()

        XCTAssertTrue(controller.isPlaying)

        print("[Coverage] Stop Recovery PASSED")
    }

    // MARK: - 11. 無效音響模式保護

    @MainActor
    func testInvalidModeSelection() {

        let fixture = makeController()
        let controller = fixture.controller
        let engine = fixture.engine

        defer {
            controller.sceneDisconnected()
        }

        let originalMode = controller.selectedMode

        controller.modeSelector.selectedSegmentIndex =
            UISegmentedControl.noSegment

        controller.modeChanged()

        XCTAssertEqual(
            controller.selectedMode,
            originalMode
        )

        controller.modeSelector.selectedSegmentIndex =
            AudioMode.fullSystem.rawValue

        controller.modeChanged()

        XCTAssertEqual(
            controller.selectedMode,
            .fullSystem
        )

        XCTAssertEqual(
            engine.selectedMode,
            .fullSystem
        )

        print("[Coverage] Mode Protection PASSED")
    }

    // MARK: - 12. 智慧熱管理警示與恢復

    @MainActor
    func testThermalWarningAndRecovery() {

        let fixture = makeController()
        let controller = fixture.controller

        defer {
            controller.sceneDisconnected()
        }

        controller.modeSelector.selectedSegmentIndex =
            AudioMode.fullSystem.rawValue

        controller.modeChanged()
        controller.startPlayback()

        XCTAssertTrue(controller.isPlaying)

        controller.thermalSystem =
            ThermalManagementSystem(
                initialTemperature: 150
            )

        controller.updateThermalManagement()

        XCTAssertTrue(controller.thermalSystem.hasWarning)

        XCTAssertFalse(
            controller.thermalSystem.isAIActive
        )

        XCTAssertTrue(
            controller.thermalReadout.text?
                .contains("WARNING") == true
        )

        XCTAssertTrue(
            controller.thermalReadout.text?
                .contains("物理模型 / AUTO") == true
        )

        XCTAssertTrue(
            controller.console.text.contains(
                "模擬熱管理：溫度警示"
            )
        )

        controller.thermalSystem =
            ThermalManagementSystem(
                initialTemperature: 25
            )

        controller.updateThermalManagement()

        XCTAssertFalse(controller.thermalSystem.hasWarning)

        XCTAssertTrue(
            controller.thermalSystem.isAIActive
        )

        XCTAssertTrue(
            controller.thermalReadout.text?
                .contains("NORMAL") == true
        )

        XCTAssertTrue(
            controller.console.text.contains(
                "模擬熱管理：溫度恢復正常"
            )
        )

        controller.stopPlayback()

        XCTAssertTrue(
            controller.thermalReadout.text?
                .contains("物理降溫 / STANDBY") == true
        )

        print("[Coverage] Thermal Recovery PASSED")
    }

    // MARK: - 13. Console 記憶體容量保護

    @MainActor
    func testConsoleMemoryProtection() {

        let fixture = makeController()
        let controller = fixture.controller

        defer {
            controller.sceneDisconnected()
        }

        controller.clearConsole()

        let initialText = String(
            repeating: "測試🧪",
            count: 7500
        )

        controller.console.textStorage.setAttributedString(
            NSAttributedString(string: initialText)
        )

        controller.log(
            "Console Memory Limit Test",
            color: .systemGreen
        )

        XCTAssertLessThanOrEqual(
            controller.console.textStorage.length,
            25000
        )

        XCTAssertTrue(
            controller.console.text.hasSuffix(
                "Console Memory Limit Test\n"
            )
        )

        controller.log(
            "Console Error Test",
            color: .systemRed
        )

        XCTAssertTrue(
            controller.console.text.contains(
                "Console Error Test"
            )
        )

        controller.clearConsole()

        XCTAssertTrue(controller.console.text.isEmpty)

        print("[Coverage] Console Protection PASSED")
    }

    // MARK: - 14. 真空管 NSCoder 初始化

    @MainActor
    func testVacuumTubeCoderInitialization() throws {

        let original = VacuumTubeView(
            frame: CGRect(
                x: 0, y: 0,
                width: 50, height: 74
            )
        )

        let data = try NSKeyedArchiver.archivedData(
            withRootObject: original,
            requiringSecureCoding: false
        )

        let restored = try XCTUnwrap(
            NSKeyedUnarchiver
                .unarchiveTopLevelObjectWithData(data)
                as? VacuumTubeView
        )

        restored.layoutSubviews()

        let glow = try XCTUnwrap(
            restored.layer.sublayers?.last
        )

        restored.setPowered(true)

        XCTAssertEqual(glow.opacity, 1)

        XCTAssertEqual(
            glow.shadowOpacity,
            Float(0.9),
            accuracy: 0.000001
        )

        restored.setPowered(false)

        XCTAssertEqual(glow.opacity, 0)
        XCTAssertEqual(glow.shadowOpacity, 0)

        print("[Coverage] VacuumTube NSCoder PASSED")
    }

    // MARK: - 15. 功率表漸層失敗備援

    @MainActor
    func testMeterGradientFallback() throws {

        let meter = VUMeterView(
            frame: CGRect(
                x: 0, y: 0,
                width: 180, height: 108
            )
        )

        meter.setPowered(true)

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false

        let renderer = UIGraphicsImageRenderer(
            size: meter.bounds.size,
            format: format
        )

        let normalImage = renderer.image { _ in
            meter.draw(meter.bounds)
        }

        var gradientAttempts = 0

        meter.gradientFactory = { _ in

            gradientAttempts += 1

            return nil
        }

        let fallbackImage = renderer.image { _ in
            meter.draw(meter.bounds)
        }

        XCTAssertEqual(gradientAttempts, 1)

        XCTAssertNotEqual(
            try XCTUnwrap(normalImage.pngData()),
            try XCTUnwrap(fallbackImage.pngData())
        )

        XCTAssertEqual(
            fallbackImage.size,
            meter.bounds.size
        )

        let attachment = XCTAttachment(
            image: fallbackImage
        )

        attachment.name = "VU Meter Gradient Fallback"
        attachment.lifetime = .keepAlways

        add(attachment)

        print("[Coverage] Meter Gradient PASSED")
    }

    // MARK: - 16. 功率表無效尺寸保護

    @MainActor
    func testMeterInvalidDrawingBounds() {

        let meter = VUMeterView(
            frame: CGRect(
                x: 0, y: 0,
                width: 8, height: 10
            )
        )

        var gradientCalled = false

        meter.gradientFactory = { _ in

            gradientCalled = true

            return nil
        }

        let renderer = UIGraphicsImageRenderer(
            size: meter.bounds.size
        )

        _ = renderer.image { _ in
            meter.draw(meter.bounds)
        }

        XCTAssertFalse(gradientCalled)

        print("[Coverage] Meter Bounds PASSED")
    }

    // MARK: - 17. 音檔備援與配置失敗

    func testAudioResourceFallbackAndAllocation() throws {

        let source = try CoverageFixtures.makeBuffer()

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("wav")

        defer {
            try? FileManager.default.removeItem(at: url)
        }

        do {

            let file = try AVAudioFile(
                forWriting: url,
                settings: source.format.settings,
                commonFormat: .pcmFormatFloat32,
                interleaved: false
            )

            try file.write(from: source)
        }

        var requestedExtensions: [String] = []

        let audio = try PreparedAudio.prepare(
            resourceURL: { _, fileExtension in

                requestedExtensions.append(fileExtension)

                return fileExtension == "wav"
                    ? url : nil
            }
        )

        XCTAssertEqual(
            requestedExtensions,
            ["mp3", "wav"]
        )

        XCTAssertEqual(audio.buffers.count, 6)

        XCTAssertThrowsError(
            try PreparedAudio.prepare(
                resourceURL: { _, _ in nil }
            )
        ) { error in
            XCTAssertEqual(
                error as? AudioError,
                .missingFile
            )
        }

        XCTAssertThrowsError(
            try PreparedAudio.prepare(
                url: url,
                allocate: { _, _ in nil }
            )
        ) { error in
            XCTAssertEqual(
                error as? AudioError,
                .allocationFailed
            )
        }

        print("[Coverage] Audio Fallback PASSED")
    }

    // MARK: - 18. 無效 PCM 音訊資料保護

    func testInvalidFloatChannelAccess() throws {

        let format = try XCTUnwrap(
            AVAudioFormat(
                commonFormat: .pcmFormatInt16,
                sampleRate: 44100,
                channels: 2,
                interleaved: false
            )
        )

        let buffer = try XCTUnwrap(
            AVAudioPCMBuffer(
                pcmFormat: format,
                frameCapacity: 128
            )
        )

        buffer.frameLength = 128

        XCTAssertThrowsError(
            try PreparedAudio.floatChannels(buffer)
        ) { error in
            XCTAssertEqual(
                error as? AudioError,
                .invalidFormat
            )
        }

        print("[Coverage] Invalid PCM PASSED")
    }

    // MARK: - 19. 測試音源配置失敗

    #if DEBUG

    func testTestToneAllocationFailure() {

        XCTAssertThrowsError(
            try ViewController.makeTestTone(
                allocate: { _, _ in nil }
            )
        ) { error in
            XCTAssertEqual(
                error as? AudioError,
                .allocationFailed
            )
        }

        print("[Coverage] Tone Allocation PASSED")
    }

    #endif

    // MARK: - 20. 功率表取樣資料邊界

    func testMeterSampleReaderBoundaries() throws {

        let buffer = try CoverageFixtures.makeBuffer(
            frames: 128
        )

        let channels = try XCTUnwrap(
            buffer.floatChannelData
        )

        for index in 0..<128 {

            channels[0][index] = 0.2
            channels[1][index] = 0.1
        }

        let first = try XCTUnwrap(
            MeterSampleReader.read(
                buffer: buffer,
                sampleTime: 0
            )
        )

        XCTAssertEqual(
            first.left, Float(0.2),
            accuracy: 0.000001
        )

        XCTAssertEqual(
            first.right, Float(0.1),
            accuracy: 0.000001
        )

        let last = try XCTUnwrap(
            MeterSampleReader.read(
                buffer: buffer,
                sampleTime: 127
            )
        )

        XCTAssertEqual(
            last.left, Float(0.2),
            accuracy: 0.000001
        )

        let repeated = try XCTUnwrap(
            MeterSampleReader.read(
                buffer: buffer,
                sampleTime: 128
            )
        )

        XCTAssertEqual(
            repeated.right, Float(0.1),
            accuracy: 0.000001
        )

        XCTAssertNil(
            MeterSampleReader.read(
                buffer: buffer,
                sampleTime: -1
            )
        )

        let mono = try CoverageFixtures.makeBuffer(
            channels: 1
        )

        XCTAssertNil(
            MeterSampleReader.read(
                buffer: mono,
                sampleTime: 0
            )
        )

        buffer.frameLength = 0

        XCTAssertNil(
            MeterSampleReader.read(
                buffer: buffer,
                sampleTime: 0
            )
        )

        print("[Coverage] Meter Boundaries PASSED")
    }

    // MARK: - 21. 無效音訊取樣率

    func testPlaybackInvalidSampleRate() throws {

        let audio = try CoverageFixtures.makeAudio(
            sampleRate: 22050
        )

        let engine = PlaybackEngine(
            activate: {},
            deactivate: {},
            startEngine: { _ in }
        )

        XCTAssertThrowsError(
            try engine.configure(audio)
        ) { error in
            XCTAssertEqual(
                error as? AudioError,
                .invalidFormat
            )
        }

        XCTAssertTrue(engine.players.isEmpty)

        print("[Coverage] Sample Rate PASSED")
    }

    // MARK: - 22. 尚未渲染音訊的節點保護

    @MainActor
    func testMeterBeforeAudioRendering() throws {

        let fixture = makeController(
            provideRenderNodes: true
        )

        let controller = fixture.controller
        let engine = fixture.engine

        defer {
            controller.sceneDisconnected()
        }

        XCTAssertEqual(
            engine.players.count,
            AudioMode.allCases.count
        )

        // 確認播放器已連接 AVAudioEngine

        for player in engine.players {
            XCTAssertNotNil(player.engine)
        }

        controller.updateMeters()

        XCTAssertEqual(
            controller.leftMeter.displayedLevel,
            0
        )

        controller.startPlayback()

        XCTAssertTrue(controller.isPlaying)

        // 引擎未啟動，不應產生有效音訊樣本

        controller.updateMeters()

        XCTAssertEqual(
            controller.leftMeter.displayedLevel,
            0
        )

        XCTAssertEqual(
            controller.rightMeter.displayedLevel,
            0
        )

        controller.stopPlayback()

        controller.updateMeters()

        XCTAssertFalse(controller.isPlaying)

        print("[Coverage] Render Protection PASSED")
    }

    // MARK: - 23. 真實播放引擎重新配置

    func testPlaybackEngineReconfiguration() throws {

        let firstAudio = try CoverageFixtures.makeAudio()

        let secondAudio = try CoverageFixtures.makeAudio(
            sampleRate: 48000
        )

        let engine = PlaybackEngine(
            activate: {},
            deactivate: {},
            startEngine: { _ in }
        )

        defer {
            try? engine.stop()
        }

        try engine.configure(firstAudio)

        let oldPlayers = engine.players

        XCTAssertEqual(oldPlayers.count, 6)

        try engine.configure(secondAudio)

        XCTAssertEqual(engine.players.count, 6)

        for oldPlayer in oldPlayers {

            XCTAssertNil(oldPlayer.engine)

            XCTAssertFalse(
                engine.players.contains {
                    $0 === oldPlayer
                }
            )
        }

        for newPlayer in engine.players {
            XCTAssertNotNil(newPlayer.engine)
        }

        engine.select(.fullSystem)

        XCTAssertEqual(
            engine.players[
                AudioMode.fullSystem.rawValue
            ].volume,
            1
        )

        print("[Coverage] Engine Reconfiguration PASSED")
    }

    // MARK: - 24. DSP 處理後過低電平保護

    func testDSPProcessedSilentAudio() throws {

        let source = try CoverageFixtures.makeBuffer(
            frames: 8192
        )

        let channels = try XCTUnwrap(
            source.floatChannelData
        )

        // 輸入為接近靜音的直流訊號

        for channel in 0..<2 {
            for index in 0..<8192 {
                channels[channel][index] = 0.000002
            }
        }

        let originalStatistics =
            AudioDSP.statistics(source)

        XCTAssertGreaterThan(
            originalStatistics.rms,
            0.000001
        )

        // 高通濾波後部分模式低於有效電平

        XCTAssertThrowsError(
            try PreparedAudio.prepare(
                source: source,
                sourceName: "Near Silent DC"
            )
        ) { error in
            XCTAssertEqual(
                error as? AudioError,
                .silentAudio
            )
        }

        print("[Coverage] DSP Silent Protection PASSED")
    }

    // MARK: - 25. 未開始中斷就收到結束通知

    @MainActor
    func testInterruptionWithoutBegin() {

        let fixture = makeController()
        let controller = fixture.controller
        let engine = fixture.engine

        defer {
            controller.sceneDisconnected()
        }

        controller.startPlayback()

        XCTAssertTrue(controller.isPlaying)

        controller.handleInterruption(
            .ended,
            options: AVAudioSession.InterruptionOptions
                .shouldResume.rawValue
        )

        XCTAssertFalse(
            controller.interruption.isInterrupted
        )

        XCTAssertTrue(controller.isPlaying)

        XCTAssertEqual(engine.startCount, 1)

        XCTAssertEqual(
            controller.statusLabel.text,
            "PLAYING"
        )

        print("[Coverage] Unexpected End PASSED")
    }
}
