//
//  Boulder3050SimulatorTests.swift
//  Boulder3050SimulatorTests
//
//  Created by 施昶澤 on 2026/12/7.
//




import XCTest
import UIKit
import Foundation
import AVFoundation
import AudioToolbox
import CoreGraphics

@testable import Boulder3050Simulator

final class Boulder3050SimulatorTests: XCTestCase {

    // MARK: - 共用測試音源

    private func makeBuffer(
        sampleRate: Double = 44100,
        channelCount: AVAudioChannelCount = 2,
        frames: AVAudioFrameCount = 2048,
        silent: Bool = false
    ) throws -> AVAudioPCMBuffer {

        let format = try XCTUnwrap(
            AVAudioFormat(
                standardFormatWithSampleRate: sampleRate,
                channels: channelCount
            )
        )

        let buffer = try XCTUnwrap(
            AVAudioPCMBuffer(
                pcmFormat: format,
                frameCapacity: max(1, frames)
            )
        )

        buffer.frameLength = frames

        let channels = try XCTUnwrap(
            buffer.floatChannelData
        )

        for channel in 0..<Int(channelCount) {

            let amplitude = 0.4 / Double(channel + 1)

            for frame in 0..<Int(frames) {

                let angle =
                    2.0 * Double.pi * 440.0
                    * Double(frame) / sampleRate

                channels[channel][frame] = silent
                    ? 0
                    : Float(amplitude * sin(angle))
            }
        }

        return buffer
    }

    // MARK: - 共用音訊錯誤驗證

    private func expectAudioError<T>(
        _ expected: AudioError,
        _ expression: @autoclosure () throws -> T,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {

        XCTAssertThrowsError(
            try expression(),
            file: file,
            line: line
        ) { error in

            XCTAssertEqual(
                error as? AudioError,
                expected,
                file: file,
                line: line
            )
        }
    }

    // MARK: - 01. 六種音響模式

    func testAudioModes() {

        let modes = AudioMode.allCases

        XCTAssertEqual(modes.count, 6)

        XCTAssertEqual(
            modes.map(\.rawValue),
            [0, 1, 2, 3, 4, 5]
        )

        XCTAssertEqual(
            modes.map(\.usesPreamp),
            [false, true, false, false, true, true]
        )

        XCTAssertEqual(
            modes.map(\.usesPowerAmp),
            [false, false, true, false, true, true]
        )

        XCTAssertEqual(
            modes.map(\.title),
            [
                "Original",
                "Audio Research REF 20",
                "Boulder 3050",
                "Focal Grande Utopia EM Evo",
                "REF 20 + Boulder 3050",
                "REF 20 + Boulder 3050 + Focal"
            ]
        )

        XCTAssertNil(AudioMode(rawValue: -1))
        XCTAssertNil(AudioMode(rawValue: 6))
    }

    // MARK: - 02. 完整音訊錯誤處理

    func testAudioErrorDescriptions() {

        let cases: [(AudioError, String)] = [
            (.missingFile, "找不到音樂檔案"),
            (.invalidFormat, "不支援的音訊格式"),
            (.fileTooLarge, "音檔超過記憶體處理上限"),
            (.allocationFailed, "音訊記憶體配置失敗"),
            (.silentAudio, "音訊沒有有效訊號"),
            (.invalidPlaybackState, "音訊尚未準備完成")
        ]

        for (error, expected) in cases {

            XCTAssertEqual(
                error.errorDescription,
                expected
            )

            XCTAssertEqual(
                error.localizedDescription,
                expected
            )
        }
    }

    // MARK: - 03. FIR 濾波器及異常參數

    func testFIRFilter() {

        let kernel = AudioDSP.makeFIR(
            sampleRate: 44100
        ) { _ in
            1
        }

        XCTAssertEqual(
            kernel.count,
            AudioDSP.taps
        )

        guard kernel.count == AudioDSP.taps else {
            return
        }

        XCTAssertEqual(
            kernel.reduce(0, +),
            Float(1),
            accuracy: 0.0001
        )

        XCTAssertEqual(
            kernel[AudioDSP.taps / 2],
            Float(1),
            accuracy: 0.0001
        )

        XCTAssertTrue(
            kernel.allSatisfy(\.isFinite)
        )

        for sampleRate in [
            0.0,
            -44100.0,
            Double.nan,
            Double.infinity
        ] {

            let invalid = AudioDSP.makeFIR(
                sampleRate: sampleRate
            ) { _ in
                1
            }

            XCTAssertTrue(invalid.isEmpty)
        }

        let invalidResponse = AudioDSP.makeFIR(
            sampleRate: 44100
        ) { _ in
            Double.infinity
        }

        XCTAssertTrue(invalidResponse.isEmpty)

        let zeroKernel = AudioDSP.makeFIR(
            sampleRate: 44100
        ) { _ in
            0
        }

        XCTAssertEqual(
            zeroKernel.count,
            AudioDSP.taps
        )

        XCTAssertEqual(
            zeroKernel.reduce(0, +),
            Float(0)
        )
    }

    // MARK: - 04. FIR 卷積運算

    func testConvolution() {

        var samples: [Float] = [1, 2, 3]

        AudioDSP.convolve(
            &samples,
            kernel: [0, 1, 0]
        )

        XCTAssertEqual(samples, [1, 2, 3])

        // 驗證非對稱濾波器的卷積方向

        AudioDSP.convolve(
            &samples,
            kernel: [1, 0, 0]
        )

        XCTAssertEqual(samples, [2, 3, 0])

        let previous = samples

        AudioDSP.convolve(
            &samples,
            kernel: []
        )

        XCTAssertEqual(samples, previous)

        AudioDSP.convolve(
            &samples,
            kernel: [1, 1]
        )

        XCTAssertEqual(samples, previous)

        var empty: [Float] = []

        AudioDSP.convolve(
            &empty,
            kernel: [1]
        )

        XCTAssertTrue(empty.isEmpty)
    }

    // MARK: - 05. 高通濾波及異常輸入

    func testHighPassFilters() {

        var firstOrder = [Float](
            repeating: 1,
            count: 44100
        )

        var secondOrder = firstOrder

        AudioDSP.highPass(
            &firstOrder,
            cutoff: 100,
            sampleRate: 44100
        )

        AudioDSP.butterworthHighPass(
            &secondOrder,
            cutoff: 100,
            sampleRate: 44100
        )

        XCTAssertLessThan(
            abs(firstOrder.last ?? 1),
            Float(0.001)
        )

        XCTAssertLessThan(
            abs(secondOrder.last ?? 1),
            Float(0.001)
        )

        let invalidCases: [(Double, Double)] = [
            (0, 44100),
            (-1, 44100),
            (22050, 44100),
            (100, 0),
            (100, -44100),
            (.nan, 44100),
            (100, .infinity)
        ]

        for (cutoff, rate) in invalidCases {

            var a: [Float] = [1, 2, 3]
            var b = a

            AudioDSP.highPass(
                &a,
                cutoff: cutoff,
                sampleRate: rate
            )

            AudioDSP.butterworthHighPass(
                &b,
                cutoff: cutoff,
                sampleRate: rate
            )

            XCTAssertEqual(a, [1, 2, 3])
            XCTAssertEqual(b, [1, 2, 3])
        }
    }

    // MARK: - 06. 六模式 DSP 音響訊號鏈

    func testSixDSPModes() {

        var input: [Float] = []

        for i in 0..<2048 {

            let angle =
                2.0 * Double.pi * 1000.0
                * Double(i) / 44100.0

            input.append(
                Float(0.3 * sin(angle))
            )
        }

        for mode in AudioMode.allCases {

            var output = input

            AudioDSP.process(
                &output,
                mode: mode,
                sampleRate: 44100
            )

            XCTAssertEqual(
                output.count,
                input.count
            )

            XCTAssertTrue(
                output.allSatisfy(\.isFinite)
            )

            if mode == .original {

                XCTAssertEqual(output, input)

            } else {

                let difference = zip(
                    output,
                    input
                ).map {

                    abs($0.0 - $0.1)

                }.max() ?? 0

                XCTAssertGreaterThan(
                    difference,
                    Float(0.00001),
                    mode.title
                )
            }
        }

        var expected = input

        AudioDSP.processREF20(
            &expected,
            sampleRate: 44100
        )

        AudioDSP.processBoulder3050(
            &expected,
            sampleRate: 44100
        )

        AudioDSP.processFocal(
            &expected,
            sampleRate: 44100
        )

        var actual = input

        AudioDSP.process(
            &actual,
            mode: .fullSystem,
            sampleRate: 44100
        )

        XCTAssertEqual(actual, expected)
    }

    // MARK: - 07. RMS 與峰值精確驗證

    func testAudioStatistics() throws {

        let buffer = try makeBuffer(frames: 4)

        let channels = try XCTUnwrap(
            buffer.floatChannelData
        )

        for i in 0..<4 {

            channels[0][i] = 0.5
            channels[1][i] = -0.25
        }

        let statistics = AudioDSP.statistics(buffer)

        let expectedRMS = sqrt(
            (0.25 + 0.0625) / 2.0
        )

        XCTAssertEqual(
            statistics.rms,
            expectedRMS,
            accuracy: 0.000001
        )

        XCTAssertEqual(
            statistics.peak,
            Float(0.5),
            accuracy: 0.000001
        )

        buffer.frameLength = 0

        let empty = AudioDSP.statistics(buffer)

        XCTAssertEqual(empty.rms, 0)
        XCTAssertEqual(empty.peak, 0)
    }

    // MARK: - 08. 音檔遺失及損毀

    func testMissingAndCorruptAudioFile() throws {

        expectAudioError(
            .missingFile,
            try PreparedAudio.prepare(url: nil)
        )

        let url = FileManager.default
            .temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("wav")

        defer {

            try? FileManager.default.removeItem(at: url)
        }

        expectAudioError(
            .missingFile,
            try PreparedAudio.prepare(url: url)
        )

        let invalidData = Data(
            "Invalid WAV Audio".utf8
        )

        try invalidData.write(to: url)

        XCTAssertThrowsError(
            try PreparedAudio.prepare(url: url)
        )
    }

    // MARK: - 09. 音檔記憶體容量邊界

    func testAudioFrameCountBoundaries() {

        expectAudioError(
            .invalidFormat,
            try PreparedAudio.validateFrameCount(0)
        )

        expectAudioError(
            .invalidFormat,
            try PreparedAudio.validateFrameCount(-1)
        )

        XCTAssertNoThrow(
            try PreparedAudio.validateFrameCount(1)
        )

        XCTAssertNoThrow(
            try PreparedAudio.validateFrameCount(8_000_000)
        )

        expectAudioError(
            .fileTooLarge,
            try PreparedAudio.validateFrameCount(8_000_001)
        )
    }

    // MARK: - 10. 修正音訊格式及三聲道測試

    func testAudioFormatValidation() throws {

        // 驗證不支援的取樣率

        for rate in [22050.0, 192000.0] {

            let audio = try makeBuffer(
                sampleRate: rate
            )

            expectAudioError(
                .invalidFormat,
                try PreparedAudio.prepare(source: audio)
            )
        }

        // 驗證不支援的 Int16 格式

        let integerFormat = try XCTUnwrap(
            AVAudioFormat(
                commonFormat: .pcmFormatInt16,
                sampleRate: 44100,
                channels: 2,
                interleaved: false
            )
        )

        expectAudioError(
            .invalidFormat,
            try PreparedAudio.validateFormat(integerFormat)
        )

        // 驗證不支援的交錯式音訊格式

        let interleavedFormat = try XCTUnwrap(
            AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: 44100,
                channels: 2,
                interleaved: true
            )
        )

        expectAudioError(
            .invalidFormat,
            try PreparedAudio.validateFormat(interleavedFormat)
        )

        // 驗證支援的取樣率與聲道

        let validRates: [Double] = [
            32000,
            44100,
            96000
        ]

        let validChannels: [AVAudioChannelCount] = [
            1, 2
        ]

        for rate in validRates {

            for channelCount in validChannels {

                let format = try XCTUnwrap(
                    AVAudioFormat(
                        standardFormatWithSampleRate: rate,
                        channels: channelCount
                    )
                )

                XCTAssertNoThrow(
                    try PreparedAudio.validateFormat(format)
                )
            }
        }

        // 修正三聲道格式：明確指定 Channel Layout

        let layout = try XCTUnwrap(
            AVAudioChannelLayout(
                layoutTag: kAudioChannelLayoutTag_MPEG_3_0_A
            ),
            "無法建立三聲道 Channel Layout"
        )

        let multichannelFormat = AVAudioFormat(
            standardFormatWithSampleRate: 44100,
            channelLayout: layout
        )

        XCTAssertEqual(
            multichannelFormat.channelCount,
            3
        )

        XCTAssertEqual(
            multichannelFormat.commonFormat,
            .pcmFormatFloat32
        )

        expectAudioError(
            .invalidFormat,
            try PreparedAudio.validateFormat(multichannelFormat)
        )
    }

    // MARK: - 11. 空白音訊及記憶體配置失敗

    func testInvalidAudioAndAllocationFailure() throws {

        let empty = try makeBuffer(frames: 0)

        expectAudioError(
            .invalidFormat,
            try PreparedAudio.prepare(source: empty)
        )

        let silent = try makeBuffer(silent: true)

        expectAudioError(
            .silentAudio,
            try PreparedAudio.prepare(source: silent)
        )

        let audio = try makeBuffer()

        let channels = try XCTUnwrap(
            audio.floatChannelData
        )

        channels[0][0] = .nan

        expectAudioError(
            .invalidFormat,
            try PreparedAudio.prepare(source: audio)
        )

        channels[0][0] = .infinity

        expectAudioError(
            .invalidFormat,
            try PreparedAudio.prepare(source: audio)
        )

        channels[0][0] = 0

        // 模擬記憶體配置失敗

        expectAudioError(
            .allocationFailed,
            try PreparedAudio.prepare(
                source: audio,
                allocate: { _, _ in nil }
            )
        )

        // 模擬配置容量不足

        expectAudioError(
            .allocationFailed,
            try PreparedAudio.prepare(
                source: audio,
                allocate: { format, _ in

                    AVAudioPCMBuffer(
                        pcmFormat: format,
                        frameCapacity: 1
                    )
                }
            )
        )
    }

    // MARK: - 12. 六模式 RMS 音量匹配及峰值保護

    func testRMSMatchingAndPeakProtection() throws {

        let source = try makeBuffer()

        let prepared = try PreparedAudio.prepare(
            source: source
        )

        XCTAssertEqual(prepared.buffers.count, 6)

        let reference = try XCTUnwrap(
            prepared.buffers.first
        )

        let referenceRMS = AudioDSP.statistics(reference).rms

        XCTAssertGreaterThan(referenceRMS, 0)

        for buffer in prepared.buffers {

            let statistics = AudioDSP.statistics(buffer)

            XCTAssertEqual(
                buffer.frameLength,
                source.frameLength
            )

            XCTAssertEqual(
                buffer.format.channelCount,
                2
            )

            XCTAssertEqual(
                statistics.rms,
                referenceRMS,
                accuracy: 0.00001
            )

            XCTAssertLessThanOrEqual(
                statistics.peak,
                Float(0.85001)
            )

            let channels = try XCTUnwrap(
                buffer.floatChannelData
            )

            XCTAssertGreaterThan(
                buffer.frameLength,
                25
            )

            guard buffer.frameLength > 25 else {
                continue
            }

            XCTAssertGreaterThan(
                abs(channels[0][25] - channels[1][25]),
                Float(0.00001)
            )
        }

        for mode in AudioMode.allCases {

            XCTAssertTrue(
                prepared.logs.contains(
                    "Prepared: \(mode.title)"
                )
            )
        }
    }

    // MARK: - 13. Mono 轉換 Stereo

    func testMonoToStereoConversion() throws {

        let source = try makeBuffer(channelCount: 1)

        let prepared = try PreparedAudio.prepare(
            source: source
        )

        XCTAssertEqual(prepared.buffers.count, 6)

        for buffer in prepared.buffers {

            XCTAssertEqual(
                buffer.format.channelCount,
                2
            )

            guard buffer.format.channelCount == 2 else {
                continue
            }

            let channels = try XCTUnwrap(
                buffer.floatChannelData
            )

            for i in 0..<Int(buffer.frameLength) {

                XCTAssertEqual(
                    channels[0][i],
                    channels[1][i],
                    accuracy: 0.000001
                )
            }
        }
    }

    // MARK: - 14. 真實 WAV 音檔讀取

    func testWAVFilePreparation() throws {

        let source = try makeBuffer()

        let url = FileManager.default
            .temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("wav")

        defer {

            try? FileManager.default.removeItem(at: url)
        }

        // 完成音檔寫入後再重新讀取

        do {

            let file = try AVAudioFile(
                forWriting: url,
                settings: source.format.settings,
                commonFormat: .pcmFormatFloat32,
                interleaved: false
            )

            try file.write(from: source)
        }

        let prepared = try PreparedAudio.prepare(
            url: url
        )

        XCTAssertEqual(prepared.buffers.count, 6)

        let first = try XCTUnwrap(
            prepared.buffers.first
        )

        XCTAssertEqual(
            first.frameLength,
            source.frameLength
        )

        XCTAssertTrue(
            prepared.logs.contains(
                "Audio File: \(url.lastPathComponent)"
            )
        )
    }

    // MARK: - 15. AI 預測參數及精確結果

    func testThermalParametersAndPrediction() {

        let pre = ThermalKind.preamplifier
        let power = ThermalKind.powerAmplifier

        XCTAssertEqual(pre.idleHeat, 31)
        XCTAssertEqual(power.idleHeat, 13)

        XCTAssertEqual(pre.loadHeat, 12)
        XCTAssertEqual(power.loadHeat, 42)

        XCTAssertEqual(pre.timeConstant, 720)
        XCTAssertEqual(power.timeConstant, 900)

        XCTAssertEqual(pre.targetTemperature, 55)
        XCTAssertEqual(power.targetTemperature, 52)

        XCTAssertEqual(pre.warningTemperature, 70)
        XCTAssertEqual(power.warningTemperature, 68)

        let prePrediction = ThermalPredictionEngine.predict(
            kind: .preamplifier,
            temperature: 25,
            ambient: 25,
            load: 0,
            cooling: 0
        )

        let powerPrediction = ThermalPredictionEngine.predict(
            kind: .powerAmplifier,
            temperature: 25,
            ambient: 25,
            load: 0,
            cooling: 0
        )

        XCTAssertEqual(
            prePrediction,
            35.5629943767,
            accuracy: 0.000001
        )

        XCTAssertEqual(
            powerPrediction,
            28.6849905234,
            accuracy: 0.000001
        )
    }

    // MARK: - 16. AI 預測範圍及物理模型備援

    func testThermalPredictionFallback() {

        let kinds: [ThermalKind] = [
            .preamplifier,
            .powerAmplifier
        ]

        for kind in kinds {

            for temperature in [20.0, 101.0, 120.0] {

                let predicted = ThermalPredictionEngine.predict(
                    kind: kind,
                    temperature: temperature,
                    ambient: 25,
                    load: 0.7,
                    cooling: 0.35
                )

                let physical =
                    ThermalPredictionEngine.physicalTemperature(
                        kind: kind,
                        temperature: temperature,
                        ambient: 25,
                        load: 0.7,
                        cooling: 0.35,
                        powered: true,
                        seconds: 300
                    )

                XCTAssertEqual(
                    predicted,
                    physical,
                    accuracy: 0.000001
                )
            }

            for value in [
                Double.nan,
                Double.infinity,
                -Double.infinity
            ] {

                let result = ThermalPredictionEngine.predict(
                    kind: kind,
                    temperature: value,
                    ambient: value,
                    load: value,
                    cooling: value
                )

                XCTAssertTrue(result.isFinite)

                let physical =
                    ThermalPredictionEngine.physicalTemperature(
                        kind: kind,
                        temperature: value,
                        ambient: value,
                        load: value,
                        cooling: value,
                        powered: true,
                        seconds: value
                    )

                XCTAssertTrue(physical.isFinite)
            }
        }

        XCTAssertTrue(
            ThermalPredictionEngine.canPredict(
                temperature: 100,
                ambient: 25,
                load: 1,
                cooling: 1
            )
        )

        XCTAssertFalse(
            ThermalPredictionEngine.canPredict(
                temperature: 100.001,
                ambient: 25,
                load: 1,
                cooling: 1
            )
        )
    }

    // MARK: - 17. 物理升溫降溫及散熱

    func testPhysicalThermalModel() {

        let initial =
            ThermalPredictionEngine.physicalTemperature(
                kind: .powerAmplifier,
                temperature: 25,
                ambient: 25,
                load: 1,
                cooling: 0,
                powered: true,
                seconds: 0
            )

        XCTAssertEqual(initial, 25)

        let heated =
            ThermalPredictionEngine.physicalTemperature(
                kind: .powerAmplifier,
                temperature: 25,
                ambient: 25,
                load: 1,
                cooling: 0,
                powered: true,
                seconds: 900
            )

        let expected = 80.0 - 55.0 * exp(-1.0)

        XCTAssertEqual(
            heated,
            expected,
            accuracy: 0.000001
        )

        let cooled =
            ThermalPredictionEngine.physicalTemperature(
                kind: .powerAmplifier,
                temperature: heated,
                ambient: 25,
                load: 0,
                cooling: 0,
                powered: false,
                seconds: 900
            )

        XCTAssertLessThan(cooled, heated)
        XCTAssertGreaterThan(cooled, 25)

        let activeCooling =
            ThermalPredictionEngine.physicalTemperature(
                kind: .powerAmplifier,
                temperature: 25,
                ambient: 25,
                load: 1,
                cooling: 1,
                powered: true,
                seconds: 900
            )

        XCTAssertLessThan(activeCooling, heated)

        let negativeTime =
            ThermalPredictionEngine.physicalTemperature(
                kind: .powerAmplifier,
                temperature: 40,
                ambient: 25,
                load: 1,
                cooling: 1,
                powered: true,
                seconds: -1
            )

        XCTAssertEqual(
            negativeTime,
            40,
            accuracy: 0.000001
        )
    }

    // MARK: - 18. 過熱警告與強制散熱

    func testOverheatProtection() {

        let kinds: [ThermalKind] = [
            .preamplifier,
            .powerAmplifier
        ]

        for kind in kinds {

            var unit = ThermalUnit(
                kind: kind,
                temperature: 80
            )

            XCTAssertTrue(unit.isWarning)

            unit.update(
                ambient: 25,
                load: 1,
                powered: true,
                seconds: 1
            )

            XCTAssertEqual(unit.cooling, 1)
            XCTAssertTrue(unit.powered)

            let previous = unit.temperature

            unit.update(
                ambient: 25,
                load: 0,
                powered: false,
                seconds: 300
            )

            XCTAssertLessThan(
                unit.temperature,
                previous
            )

            XCTAssertEqual(unit.cooling, 0)
            XCTAssertFalse(unit.powered)
            XCTAssertFalse(unit.usesAI)
        }
    }

    // MARK: - 19. 熱管理異常參數防護

    func testInvalidThermalInputs() {

        var unit = ThermalUnit(
            kind: .preamplifier,
            temperature: .nan
        )

        XCTAssertEqual(unit.temperature, 25)

        let invalid: [(Double, Double, Double)] = [
            (.nan, 1, 1),
            (25, .infinity, 1),
            (25, 1, -1),
            (25, 1, .nan),
            (1001, 1, 1)
        ]

        for (ambient, load, seconds) in invalid {

            unit.update(
                ambient: ambient,
                load: load,
                powered: true,
                seconds: seconds
            )

            XCTAssertEqual(unit.temperature, 25)
            XCTAssertFalse(unit.powered)
        }

        unit.update(
            ambient: 25,
            load: 0,
            powered: true,
            seconds: 0
        )

        XCTAssertTrue(unit.usesAI)
        XCTAssertEqual(unit.cooling, 0)

        var fallback = ThermalUnit(
            kind: .powerAmplifier,
            temperature: 120
        )

        fallback.update(
            ambient: 25,
            load: 1,
            powered: true,
            seconds: 0
        )

        XCTAssertFalse(fallback.usesAI)
        XCTAssertEqual(fallback.cooling, 1)
    }

    // MARK: - 20. 三組音響熱管理系統

    func testThreeThermalUnits() {

        var system = ThermalManagementSystem()

        XCTAssertFalse(system.isPowered)
        XCTAssertFalse(system.isAIActive)
        XCTAssertFalse(system.hasWarning)

        system.update(
            preampOn: true,
            powerOn: true,
            leftRMS: 0.25,
            rightRMS: 0.01,
            seconds: 30
        )

        XCTAssertTrue(system.preamplifier.powered)
        XCTAssertTrue(system.leftPower.powered)
        XCTAssertTrue(system.rightPower.powered)

        XCTAssertTrue(system.isPowered)
        XCTAssertTrue(system.isAIActive)

        XCTAssertGreaterThan(
            system.leftPower.temperature,
            system.rightPower.temperature
        )

        let previous = system.leftPower.temperature

        system.update(
            preampOn: false,
            powerOn: false,
            leftRMS: 0,
            rightRMS: 0,
            seconds: 300
        )

        XCTAssertFalse(system.isPowered)
        XCTAssertFalse(system.isAIActive)

        XCTAssertLessThan(
            system.leftPower.temperature,
            previous
        )
    }

    // MARK: - 21. 音訊負載及 dBFS 電平

    func testAudioLoadAndMeterLevel() {

        XCTAssertEqual(
            AudioLoadAnalyzer.load(rms: 0.125),
            0.25,
            accuracy: 0.000001
        )

        XCTAssertEqual(
            AudioLoadAnalyzer.load(rms: 0.25),
            1
        )

        XCTAssertEqual(
            AudioLoadAnalyzer.load(rms: 1),
            1
        )

        let invalidValues: [Float] = [
            .nan,
            .infinity,
            -.infinity,
            -1,
            0
        ]

        for value in invalidValues {

            XCTAssertEqual(
                AudioLoadAnalyzer.load(rms: value),
                0
            )

            XCTAssertEqual(
                AudioLoadAnalyzer.meterLevel(rms: value),
                0
            )
        }

        XCTAssertEqual(
            AudioLoadAnalyzer.meterLevel(rms: 1),
            1
        )

        XCTAssertEqual(
            AudioLoadAnalyzer.meterLevel(rms: 0.1),
            CGFloat(0.6),
            accuracy: 0.00001
        )
    }

    // MARK: - 22. 音訊中斷完整恢復策略

    func testInterruptionPolicy() {

        for wasPlaying in [false, true] {

            for allowed in [false, true] {

                for visible in [false, true] {

                    var policy = InterruptionPolicy()

                    XCTAssertFalse(policy.isInterrupted)

                    policy.begin(
                        wasPlaying: wasPlaying
                    )

                    XCTAssertTrue(policy.isInterrupted)

                    // 重複中斷不可覆蓋原本恢復狀態

                    policy.begin(wasPlaying: false)

                    let shouldResume = policy.end(
                        allowed: allowed,
                        visible: visible
                    )

                    XCTAssertEqual(
                        shouldResume,
                        wasPlaying && allowed && visible
                    )

                    XCTAssertFalse(policy.isInterrupted)

                    XCTAssertFalse(
                        policy.end(
                            allowed: true,
                            visible: true
                        )
                    )
                }
            }
        }

        var cancelled = InterruptionPolicy()

        cancelled.begin(wasPlaying: true)

        cancelled.cancelResume()

        XCTAssertFalse(
            cancelled.end(
                allowed: true,
                visible: true
            )
        )
    }

    // MARK: - 23. 播放引擎異常狀態

    func testPlaybackEngineInvalidState() throws {

        let engine = PlaybackEngine(
            activate: {},
            deactivate: {}
        )

        defer {
            try? engine.stop()
        }

        let invalid = PreparedAudio(
            buffers: [],
            logs: []
        )

        expectAudioError(
            .invalidPlaybackState,
            try engine.configure(invalid)
        )

        expectAudioError(
            .invalidPlaybackState,
            try engine.start(
                invalid,
                mode: .original
            )
        )

        let source = try makeBuffer()

        let prepared = try PreparedAudio.prepare(
            source: source
        )

        try engine.configure(prepared)

        XCTAssertEqual(engine.players.count, 6)

        for mode in AudioMode.allCases {

            engine.select(mode)

            for (index, player) in engine.players.enumerated() {

                let expected: Float =
                    index == mode.rawValue ? 1 : 0

                XCTAssertEqual(
                    player.volume,
                    expected
                )
            }
        }

        XCTAssertNoThrow(
            try engine.stop()
        )
    }

    // MARK: - 24. 修正音訊引擎異常處理及音量保護

    func testPlaybackFailureAndVolumeProtection() throws {

        enum TestFailure: Error, Equatable {

            case activation
            case engineStart
        }

        let source = try makeBuffer()

        let prepared = try PreparedAudio.prepare(
            source: source
        )

        // MARK: - 獨立驗證 Session 啟用失敗

        do {

            var activationAttempts = 0
            var deactivationAttempts = 0

            let activationFailure = PlaybackEngine(
                activate: {

                    activationAttempts += 1

                    throw TestFailure.activation
                },
                deactivate: {

                    deactivationAttempts += 1
                }
            )

            defer {
                try? activationFailure.stop()
            }

            try activationFailure.configure(prepared)

            XCTAssertThrowsError(
                try activationFailure.start(
                    prepared,
                    mode: .original
                )
            ) { error in

                XCTAssertEqual(
                    error as? TestFailure,
                    .activation
                )
            }

            XCTAssertEqual(activationAttempts, 1)
            XCTAssertEqual(deactivationAttempts, 0)

            XCTAssertTrue(
                activationFailure.players.allSatisfy {
                    !$0.isPlaying
                }
            )

            XCTAssertNoThrow(
                try activationFailure.stop()
            )
        }

        // MARK: - 獨立驗證 Engine 啟動失敗

        do {

            var deactivationAttempts = 0
            var engineStartAttempts = 0

            let engineFailure = PlaybackEngine(
                activate: {},
                deactivate: {

                    deactivationAttempts += 1
                },
                startEngine: { _ in

                    engineStartAttempts += 1

                    throw TestFailure.engineStart
                }
            )

            defer {
                try? engineFailure.stop()
            }

            try engineFailure.configure(prepared)

            let volumeCases: [(Float, Float)] = [
                (-1, 0),
                (2, 1),
                (.nan, 0),
                (0.5, 0.5),
                (0, 0),
                (1, 1)
            ]

            for (input, expected) in volumeCases {

                engineFailure.setVolume(input)

                XCTAssertEqual(
                    engineFailure.outputVolume,
                    expected,
                    accuracy: 0.00001
                )
            }

            XCTAssertThrowsError(
                try engineFailure.start(
                    prepared,
                    mode: .fullSystem
                )
            ) { error in

                XCTAssertEqual(
                    error as? TestFailure,
                    .engineStart
                )
            }

            XCTAssertEqual(engineStartAttempts, 1)
            XCTAssertEqual(deactivationAttempts, 1)

            XCTAssertTrue(
                engineFailure.players.allSatisfy {
                    !$0.isPlaying
                }
            )

            XCTAssertNoThrow(
                try engineFailure.stop()
            )

            // 確認停止後不會重複解除 Session

            XCTAssertEqual(deactivationAttempts, 1)
        }
    }

    // MARK: - 25. ViewController 音訊中斷

    @MainActor
    func testControllerInterruptionHandling() {

        let controller = ViewController()

        controller.handleInterruption(
            .began,
            options: 0
        )

        XCTAssertTrue(
            controller.interruption.isInterrupted
        )

        controller.handleInterruption(
            .ended,
            options: AVAudioSession.InterruptionOptions
                .shouldResume.rawValue
        )

        XCTAssertFalse(
            controller.interruption.isInterrupted
        )

        controller.handleInterruption(
            .ended,
            options: 0
        )

        XCTAssertFalse(
            controller.interruption.isInterrupted
        )
    }

    // MARK: - 26. 音訊中斷通知及異常通知

    @MainActor
    func testAudioInterruptionNotifications() {

        let controller = ViewController()

        let name = AVAudioSession.interruptionNotification

        // 驗證缺少 userInfo 的異常通知

        controller.audioInterrupted(
            Notification(name: name)
        )

        XCTAssertFalse(
            controller.interruption.isInterrupted
        )

        // 驗證音訊中斷開始通知

        let began = expectation(
            description: "Audio interruption began"
        )

        controller.audioInterrupted(
            Notification(
                name: name,
                userInfo: [
                    AVAudioSessionInterruptionTypeKey:
                        AVAudioSession.InterruptionType
                            .began.rawValue
                ]
            )
        )

        DispatchQueue.main.async {

            XCTAssertTrue(
                controller.interruption.isInterrupted
            )

            began.fulfill()
        }

        wait(
            for: [began],
            timeout: 5
        )

        // 驗證音訊中斷結束通知

        let ended = expectation(
            description: "Audio interruption ended"
        )

        controller.audioInterrupted(
            Notification(
                name: name,
                userInfo: [
                    AVAudioSessionInterruptionTypeKey:
                        AVAudioSession.InterruptionType
                            .ended.rawValue,

                    AVAudioSessionInterruptionOptionKey:
                        UInt(0)
                ]
            )
        )

        DispatchQueue.main.async {

            XCTAssertFalse(
                controller.interruption.isInterrupted
            )

            ended.fulfill()
        }

        wait(
            for: [ended],
            timeout: 5
        )
    }

    // MARK: - 27. 冰藍色動態指針及數值邊界

    @MainActor
    func testMeterLevelBoundaries() {

        let meter = VUMeterView(
            frame: CGRect(
                x: 0,
                y: 0,
                width: 180,
                height: 108
            )
        )

        meter.setPowered(true)

        // 超過上限的輸入必須限制在 1

        meter.setLevel(2)

        XCTAssertEqual(
            meter.displayedLevel,
            CGFloat(0.42),
            accuracy: 0.000001
        )

        let previous = meter.displayedLevel

        meter.setLevel(.nan)

        XCTAssertEqual(
            meter.displayedLevel,
            previous
        )

        meter.setLevel(.infinity)

        XCTAssertEqual(
            meter.displayedLevel,
            previous
        )

        // 驗證平滑下降及下限保護

        meter.setLevel(-1)

        XCTAssertLessThan(
            meter.displayedLevel,
            previous
        )

        XCTAssertGreaterThanOrEqual(
            meter.displayedLevel,
            0
        )

        meter.reset()

        XCTAssertEqual(meter.displayedLevel, 0)
        XCTAssertEqual(meter.accessibilityValue, "0%")
    }

    // MARK: - 28. REF 20 真空管暖橘色發光

    @MainActor
    func testVacuumTubePower() throws {

        let tube = VacuumTubeView(
            frame: CGRect(
                x: 0,
                y: 0,
                width: 50,
                height: 74
            )
        )

        tube.layoutSubviews()

        let glow = try XCTUnwrap(
            tube.layer.sublayers?.last
        )

        tube.setPowered(true)

        XCTAssertEqual(glow.opacity, 1)

        XCTAssertEqual(
            glow.shadowOpacity,
            Float(0.9),
            accuracy: 0.000001
        )

        tube.setPowered(false)

        XCTAssertEqual(glow.opacity, 0)
        XCTAssertEqual(glow.shadowOpacity, 0)
    }

    // MARK: - 29. 冰藍色功率表亮燈

    @MainActor
    func testIceBlueMeterPowerOn() {

        let meter = VUMeterView(
            frame: CGRect(
                x: 0,
                y: 0,
                width: 180,
                height: 108
            )
        )

        XCTAssertFalse(meter.isBacklightOn)

        meter.setPowered(true)

        XCTAssertTrue(meter.isBacklightOn)

        meter.setLevel(0.8)

        XCTAssertGreaterThan(
            meter.displayedLevel,
            0
        )

        let previous = meter.displayedLevel

        // 重複開啟背光不可影響指針

        meter.setPowered(true)

        XCTAssertTrue(meter.isBacklightOn)

        XCTAssertEqual(
            meter.displayedLevel,
            previous
        )
    }

    // MARK: - 30. 雙功率表獨立擺動及熄燈

    @MainActor
    func testDualMetersPowerOffAndReset() {

        let frame = CGRect(
            x: 0,
            y: 0,
            width: 180,
            height: 108
        )

        let left = VUMeterView(frame: frame)
        let right = VUMeterView(frame: frame)

        left.setPowered(true)
        right.setPowered(true)

        left.setLevel(0.9)
        right.setLevel(0.3)

        XCTAssertTrue(left.isBacklightOn)
        XCTAssertTrue(right.isBacklightOn)

        XCTAssertGreaterThan(
            left.displayedLevel,
            right.displayedLevel
        )

        left.setPowered(false)

        XCTAssertFalse(left.isBacklightOn)
        XCTAssertTrue(right.isBacklightOn)

        XCTAssertEqual(left.displayedLevel, 0)

        XCTAssertGreaterThan(
            right.displayedLevel,
            0
        )

        right.setPowered(false)

        XCTAssertFalse(right.isBacklightOn)
        XCTAssertEqual(right.displayedLevel, 0)

        XCTAssertEqual(left.accessibilityValue, "0%")
        XCTAssertEqual(right.accessibilityValue, "0%")

        left.setPowered(true)

        XCTAssertTrue(left.isBacklightOn)
        XCTAssertEqual(left.displayedLevel, 0)
    }

    // MARK: - 共用標準 RGB 色彩資料

    private struct RGBPixel {

        let red: Int
        let green: Int
        let blue: Int

        func difference(
            from other: RGBPixel
        ) -> Int {

            abs(red - other.red) +
            abs(green - other.green) +
            abs(blue - other.blue)
        }
    }

    // MARK: - 修正功率表影像繪製

    @MainActor
    private func renderMeter(
        _ meter: VUMeterView
    ) -> UIImage {

        let format = UIGraphicsImageRendererFormat()

        // 使用固定三倍解析度降低反鋸齒取樣誤差

        format.scale = 3
        format.opaque = false
        format.preferredRange = .standard

        let renderer = UIGraphicsImageRenderer(
            size: meter.bounds.size,
            format: format
        )

        return renderer.image { _ in

            // 直接驗證實際 draw() 繪製內容
            // 不依賴畫面動畫完成時間

            meter.draw(meter.bounds)
        }
    }

    // MARK: - 轉換實際 RGBA 像素資料

    private func rgbaBytes(
        _ image: CGImage
    ) throws -> [UInt8] {

        let width = image.width
        let height = image.height

        let colorSpace = try XCTUnwrap(
            CGColorSpace(name: CGColorSpace.sRGB)
        )

        var bytes = [UInt8](
            repeating: 0,
            count: width * height * 4
        )

        try bytes.withUnsafeMutableBytes { pointer in

            let bitmapInfo =
                CGBitmapInfo.byteOrder32Big.rawValue |
                CGImageAlphaInfo.premultipliedLast.rawValue

            let context = try XCTUnwrap(
                CGContext(
                    data: pointer.baseAddress,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: width * 4,
                    space: colorSpace,
                    bitmapInfo: bitmapInfo
                )
            )

            context.setBlendMode(.copy)

            context.interpolationQuality = .none

            context.draw(
                image,
                in: CGRect(
                    x: 0,
                    y: 0,
                    width: CGFloat(width),
                    height: CGFloat(height)
                )
            )
        }

        return bytes
    }

    // MARK: - 依照實際點座標讀取 RGB

    @MainActor
    private func readPixel(
        image: UIImage,
        point: CGPoint
    ) throws -> RGBPixel {

        let cgImage = try XCTUnwrap(
            image.cgImage
        )

        let x = Int(
            (point.x * image.scale).rounded(.down)
        )

        let y = Int(
            (point.y * image.scale).rounded(.down)
        )

        let cropped = try XCTUnwrap(
            cgImage.cropping(
                to: CGRect(
                    x: CGFloat(x),
                    y: CGFloat(y),
                    width: 1,
                    height: 1
                )
            ),
            "像素取樣座標無效：\(point)"
        )

        let bytes = try rgbaBytes(cropped)

        XCTAssertEqual(bytes.count, 4)

        guard bytes.count == 4 else {

            throw NSError(
                domain: "MeterPixelTest",
                code: 1,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "RGBA 像素資料長度錯誤"
                ]
            )
        }

        return RGBPixel(
            red: Int(bytes[0]),
            green: Int(bytes[1]),
            blue: Int(bytes[2])
        )
    }

    // MARK: - 取得完整功率表像素資料

    @MainActor
    private func imagePixels(
        _ image: UIImage
    ) throws -> [UInt8] {

        let cgImage = try XCTUnwrap(
            image.cgImage
        )

        return try rgbaBytes(cgImage)
    }

    // MARK: - 計算 V6.3 指針實際取樣位置

    @MainActor
    private func needlePoint(
        meter: VUMeterView,
        fraction: CGFloat
    ) -> CGPoint {

        // 與 ViewController.swift 的 VUMeterView
        // 使用相同的功率表幾何配置

        let panel = meter.bounds.insetBy(
            dx: 1,
            dy: 1
        )

        let center = CGPoint(
            x: panel.midX,
            y: panel.maxY - 12
        )

        let radius = max(
            1,
            min(
                panel.width * 0.43,
                panel.height - 22
            )
        )

        let start = -Double.pi * 0.84
        let end = -Double.pi * 0.16

        let angle =
            start +
            (end - start) * Double(meter.displayedLevel)

        let needleLength = max(0, radius - 3)

        let distance =
            needleLength * min(max(fraction, 0), 1)

        return CGPoint(
            x: center.x + CGFloat(cos(angle)) * distance,
            y: center.y + CGFloat(sin(angle)) * distance
        )
    }

    // MARK: - 保存實際功率表驗收影像

    @MainActor
    private func attachMeterImage(
        _ image: UIImage,
        name: String
    ) {

        let attachment = XCTAttachment(image: image)

        attachment.name = name
        attachment.lifetime = .keepAlways

        add(attachment)
    }

    // MARK: - 31. 修正冰藍色背光及動態指針影像驗證

    @MainActor
    func testIceBlueMeterRendering() throws {

        let meter = VUMeterView(
            frame: CGRect(
                x: 0,
                y: 0,
                width: 180,
                height: 108
            )
        )

        // MARK: - 第一階段：停止狀態

        meter.reset()

        XCTAssertFalse(meter.isBacklightOn)

        let standbyImage = renderMeter(meter)

        let standbyPixels = try imagePixels(
            standbyImage
        )

        attachMeterImage(
            standbyImage,
            name: "V6.3 Unit Test - STANDBY"
        )

        // MARK: - 第二階段：開啟冰藍色背光

        meter.setPowered(true)

        XCTAssertTrue(meter.isBacklightOn)

        let poweredImage = renderMeter(meter)

        let poweredPixels = try imagePixels(
            poweredImage
        )

        XCTAssertEqual(
            standbyImage.size,
            poweredImage.size
        )

        XCTAssertEqual(
            standbyPixels.count,
            poweredPixels.count
        )

        XCTAssertTrue(
            standbyPixels != poweredPixels,
            "開啟背光後，功率表像素必須改變"
        )

        attachMeterImage(
            poweredImage,
            name: "V6.3 Unit Test - BACKLIGHT ON"
        )

        // MARK: - 第三階段：驗證冰藍色背景

        // 避開文字、刻度及零位指針

        let backgroundPoints: [CGPoint] = [

            CGPoint(x: 140, y: 78),

            CGPoint(x: 150, y: 80),

            CGPoint(x: 135, y: 83)
        ]

        for point in backgroundPoints {

            let standbyPixel = try readPixel(
                image: standbyImage,
                point: point
            )

            let poweredPixel = try readPixel(
                image: poweredImage,
                point: point
            )

            XCTAssertGreaterThan(
                poweredPixel.blue,
                poweredPixel.red,
                "背光必須具有藍色色彩特徵"
            )

            XCTAssertGreaterThan(
                poweredPixel.blue,
                standbyPixel.blue,
                "背光開啟後的藍色亮度必須提高"
            )

            XCTAssertGreaterThan(
                poweredPixel.green,
                standbyPixel.green
            )
        }

        // MARK: - 第四階段：驗證指針平滑移動

        for _ in 0..<30 {

            meter.setLevel(0.5)
        }

        XCTAssertEqual(
            meter.displayedLevel,
            CGFloat(0.5),
            accuracy: 0.00001
        )

        let middleImage = renderMeter(meter)

        let middlePixels = try imagePixels(
            middleImage
        )

        XCTAssertTrue(
            middlePixels != poweredPixels,
            "指針移動後的繪製內容必須改變"
        )

        // MARK: - 第五階段：驗證另一個指針角度

        for _ in 0..<30 {

            meter.setLevel(0.85)
        }

        XCTAssertEqual(
            meter.displayedLevel,
            CGFloat(0.85),
            accuracy: 0.00001
        )

        let movingImage = renderMeter(meter)

        let movingPixels = try imagePixels(
            movingImage
        )

        XCTAssertTrue(
            movingPixels != middlePixels,
            "不同音訊電平必須繪製不同指針位置"
        )

        attachMeterImage(
            movingImage,
            name: "V6.3 Unit Test - NEEDLE MOVING"
        )

        // MARK: - 第六階段：動態計算淡藍色指針像素

        let fractions: [CGFloat] = [
            0.72,
            0.88
        ]

        for fraction in fractions {

            let point = needlePoint(
                meter: meter,
                fraction: fraction
            )

            let previousPixel = try readPixel(
                image: poweredImage,
                point: point
            )

            let needlePixel = try readPixel(
                image: movingImage,
                point: point
            )

            XCTAssertGreaterThan(
                needlePixel.blue,
                needlePixel.red,
                "指針必須呈現淡藍色色彩"
            )

            XCTAssertGreaterThan(
                needlePixel.blue,
                180,
                "指針藍色亮度不足"
            )

            XCTAssertGreaterThan(
                needlePixel.green,
                145,
                "指針必須呈現明亮冰藍色"
            )

            XCTAssertGreaterThan(
                needlePixel.difference(from: previousPixel),
                12,
                "指針所在位置必須產生實際色彩變化"
            )
        }

        // MARK: - 第七階段：停止播放及背光熄滅

        meter.setPowered(false)

        XCTAssertFalse(meter.isBacklightOn)
        XCTAssertEqual(meter.displayedLevel, 0)
        XCTAssertEqual(meter.accessibilityValue, "0%")

        let stoppedImage = renderMeter(meter)

        let stoppedPixels = try imagePixels(
            stoppedImage
        )

        attachMeterImage(
            stoppedImage,
            name: "V6.3 Unit Test - BACKLIGHT OFF"
        )

        // 比較實際 RGBA 像素，不比較 PNG 編碼資料

        XCTAssertEqual(
            stoppedPixels.count,
            standbyPixels.count
        )

        XCTAssertTrue(
            stoppedPixels == standbyPixels,
            "停止播放後必須恢復初始功率表畫面"
        )
    }
}
