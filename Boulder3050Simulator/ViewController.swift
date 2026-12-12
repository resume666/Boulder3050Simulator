//
//  ViewController.swift
//  Boulder3050Simulator
//
//  Created by 施昶澤 on 2026/12/7.
//









import UIKit
import AVFoundation
import Accelerate
import QuartzCore
import OSLog
import Darwin

// MARK: - 01. 六種音響模式

enum AudioMode: Int, CaseIterable {

    case original
    case reference20
    case boulder3050
    case focal
    case prePower
    case fullSystem

    var title: String {
        switch self {
        case .original:
            return "Original"
        case .reference20:
            return "Audio Research REF 20"
        case .boulder3050:
            return "Boulder 3050"
        case .focal:
            return "Focal Grande Utopia EM Evo"
        case .prePower:
            return "REF 20 + Boulder 3050"
        case .fullSystem:
            return "REF 20 + Boulder 3050 + Focal"
        }
    }

    var usesPreamp: Bool {
        self == .reference20 ||
        self == .prePower ||
        self == .fullSystem
    }

    var usesPowerAmp: Bool {
        self == .boulder3050 ||
        self == .prePower ||
        self == .fullSystem
    }
}

// MARK: - 02. 音訊錯誤處理

enum AudioError: LocalizedError, Equatable {

    case missingFile
    case invalidFormat
    case fileTooLarge
    case allocationFailed
    case silentAudio
    case invalidPlaybackState

    var errorDescription: String? {
        switch self {
        case .missingFile:
            return "找不到音樂檔案"
        case .invalidFormat:
            return "不支援的音訊格式"
        case .fileTooLarge:
            return "音檔超過記憶體處理上限"
        case .allocationFailed:
            return "音訊記憶體配置失敗"
        case .silentAudio:
            return "音訊沒有有效訊號"
        case .invalidPlaybackState:
            return "音訊尚未準備完成"
        }
    }
}

// MARK: - 03. DSP 數位訊號處理

enum AudioDSP {

    static let taps = 129

    static func makeFIR(
        sampleRate: Double,
        response: (Double) -> Double
    ) -> [Float] {

        guard sampleRate.isFinite,
              sampleRate > 0 else {
            return []
        }

        let fftSize = 2048
        let nyquist = fftSize / 2
        let half = taps / 2

        var magnitude = [Double](
            repeating: 0,
            count: nyquist + 1
        )

        for k in 0...nyquist {

            let frequency =
                Double(k) * sampleRate / Double(fftSize)

            var gain = response(frequency)

            let position =
                Double(k) / Double(nyquist)

            if position > 0.94 {

                let x = (position - 0.94) / 0.06

                let blend =
                    0.5 - 0.5 * cos(Double.pi * x)

                gain = gain * (1 - blend)
                    + response(sampleRate / 2) * blend
            }

            guard gain.isFinite else {
                return []
            }

            magnitude[k] = gain
        }

        var kernel = [Float](
            repeating: 0,
            count: taps
        )

        for i in 0..<taps {

            let n = Double(i - half)

            var value = magnitude[0]
                + magnitude[nyquist] * cos(Double.pi * n)

            for k in 1..<nyquist {

                let angle =
                    2 * Double.pi * Double(k) * n
                    / Double(fftSize)

                value += 2 * magnitude[k] * cos(angle)
            }

            let window = 0.5 - 0.5 * cos(
                2 * Double.pi * Double(i)
                / Double(taps - 1)
            )

            kernel[i] = Float(
                value / Double(fftSize) * window
            )
        }

        let sum = kernel.reduce(0, +)

        if abs(sum) > 0.000001 {
            kernel = kernel.map { $0 / sum }
        }

        return kernel
    }

    // MARK: - FIR 卷積運算

    static func convolve(
        _ samples: inout [Float],
        kernel: [Float]
    ) {

        guard !samples.isEmpty,
              !kernel.isEmpty,
              kernel.count % 2 == 1 else {
            return
        }

        let count = samples.count
        let padding = kernel.count / 2

        var padded = [Float](
            repeating: 0,
            count: count + kernel.count - 1
        )

        padded.replaceSubrange(
            padding..<(padding + count),
            with: samples
        )

        var result = [Float](
            repeating: 0,
            count: count
        )

        let reversedKernel = Array(kernel.reversed())

        vDSP_conv(
            padded, 1,
            reversedKernel, 1,
            &result, 1,
            vDSP_Length(count),
            vDSP_Length(kernel.count)
        )

        samples = result
    }

    // MARK: - 一階高通濾波

    static func highPass(
        _ samples: inout [Float],
        cutoff: Double,
        sampleRate: Double
    ) {

        guard sampleRate.isFinite,
              cutoff.isFinite,
              sampleRate > 0,
              cutoff > 0,
              cutoff < sampleRate / 2 else {
            return
        }

        let alpha = exp(
            -2 * Double.pi * cutoff / sampleRate
        )

        var previousInput = 0.0
        var previousOutput = 0.0

        for i in samples.indices {

            let input = Double(samples[i])

            let output = alpha * (
                previousOutput + input - previousInput
            )

            samples[i] = Float(output)

            previousInput = input
            previousOutput = output
        }
    }

    // MARK: - 二階 Butterworth 高通濾波

    static func butterworthHighPass(
        _ samples: inout [Float],
        cutoff: Double,
        sampleRate: Double
    ) {

        guard sampleRate.isFinite,
              cutoff.isFinite,
              sampleRate > 0,
              cutoff > 0,
              cutoff < sampleRate / 2 else {
            return
        }

        let omega = 2 * Double.pi * cutoff / sampleRate
        let c = cos(omega)
        let q = 1.0 / sqrt(2.0)
        let alpha = sin(omega) / (2 * q)

        let a0 = 1 + alpha
        let b0 = (1 + c) / (2 * a0)
        let b1 = -(1 + c) / a0
        let b2 = b0
        let a1 = -2 * c / a0
        let a2 = (1 - alpha) / a0

        var z1 = 0.0
        var z2 = 0.0

        for i in samples.indices {

            let x = Double(samples[i])
            let y = b0 * x + z1

            z1 = b1 * x - a1 * y + z2
            z2 = b2 * x - a2 * y

            samples[i] = Float(y)
        }
    }

    // MARK: - 04. REF 20 真空管前級模擬

    static func processREF20(
        _ samples: inout [Float],
        sampleRate: Double
    ) {

        let pole = 31224.5056
        let zero = 52286.9488

        let kernel = makeFIR(
            sampleRate: sampleRate
        ) { frequency in

            let numerator =
                1 + pow(frequency / zero, 2)

            let denominator =
                1 + pow(frequency / pole, 2)

            return sqrt(numerator / denominator)
        }

        convolve(&samples, kernel: kernel)

        let cutoff = 20.0 * sqrt(
            pow(10.0, 0.7 / 10.0) - 1.0
        )

        highPass(
            &samples,
            cutoff: cutoff,
            sampleRate: sampleRate
        )

        let harmonic = Float(
            2 * pow(10.0, -76.0 / 20.0)
        )

        let impedanceRatio = Float(
            200000.0 / (624.0 + 200000.0)
        )

        for i in samples.indices {

            let x = samples[i]

            samples[i] =
                (x + harmonic * x * x)
                * impedanceRatio
        }
    }

    // MARK: - 05. Boulder 3050 後級模擬

    static func processBoulder3050(
        _ samples: inout [Float],
        sampleRate: Double
    ) {

        let kernel = makeFIR(
            sampleRate: sampleRate
        ) { frequency in

            1 / sqrt(
                1 + pow(frequency / 200000.0, 2)
            )
        }

        convolve(&samples, kernel: kernel)

        highPass(
            &samples,
            cutoff: 0.015,
            sampleRate: sampleRate
        )
    }

    // MARK: - 06. Focal 旗艦揚聲器模擬

    static func processFocal(
        _ samples: inout [Float],
        sampleRate: Double
    ) {

        butterworthHighPass(
            &samples,
            cutoff: 18,
            sampleRate: sampleRate
        )

        let kernel = makeFIR(
            sampleRate: sampleRate
        ) { frequency in

            1 / sqrt(
                1 + pow(frequency / 40000.0, 4)
            )
        }

        convolve(&samples, kernel: kernel)
    }

    // MARK: - 07. 完整音響訊號鏈

    static func process(
        _ samples: inout [Float],
        mode: AudioMode,
        sampleRate: Double
    ) {

        if mode.usesPreamp {
            processREF20(
                &samples,
                sampleRate: sampleRate
            )
        }

        if mode.usesPowerAmp {
            processBoulder3050(
                &samples,
                sampleRate: sampleRate
            )
        }

        if mode == .focal || mode == .fullSystem {
            processFocal(
                &samples,
                sampleRate: sampleRate
            )
        }
    }

    // MARK: - 08. RMS 與峰值分析

    static func statistics(
        _ buffer: AVAudioPCMBuffer
    ) -> (rms: Double, peak: Float) {

        guard let channels = buffer.floatChannelData,
              buffer.frameLength > 0,
              !buffer.format.isInterleaved else {
            return (0, 0)
        }

        let count = vDSP_Length(buffer.frameLength)
        let channelCount = Int(buffer.format.channelCount)

        var totalMeanSquare = 0.0
        var maximum: Float = 0

        for channel in 0..<channelCount {

            var meanSquare: Float = 0
            var peak: Float = 0

            vDSP_measqv(
                channels[channel],
                1,
                &meanSquare,
                count
            )

            vDSP_maxmgv(
                channels[channel],
                1,
                &peak,
                count
            )

            totalMeanSquare += Double(meanSquare)
            maximum = max(maximum, peak)
        }

        return (
            sqrt(totalMeanSquare / Double(channelCount)),
            maximum
        )
    }
}

// MARK: - 09. 音檔讀取及六模式準備

final class PreparedAudio {

    let buffers: [AVAudioPCMBuffer]
    let logs: [String]

    typealias BufferAllocator =
        (AVAudioFormat, AVAudioFrameCount)
        -> AVAudioPCMBuffer?

    typealias ResourceResolver =
        (String, String) -> URL?

    init(
        buffers: [AVAudioPCMBuffer],
        logs: [String]
    ) {
        self.buffers = buffers
        self.logs = logs
    }

    static func allocateBuffer(
        _ format: AVAudioFormat,
        _ frames: AVAudioFrameCount
    ) -> AVAudioPCMBuffer? {

        AVAudioPCMBuffer(
            pcmFormat: format,
            frameCapacity: frames
        )
    }

    // MARK: - 音樂檔案與備援音源

    static func prepare(
        resourceURL: ResourceResolver = {
            Bundle.main.url(
                forResource: $0,
                withExtension: $1
            )
        }
    ) throws -> PreparedAudio {

        let filename =
            "Amazing_Grace_(vocalist_with_guitar)"
            + "_-_Southern_Aire"
            + "_-_United_States_Air_Force_Reserve_Band"

        return try prepare(
            url: resourceURL(filename, "mp3")
                ?? resourceURL("music", "wav")
        )
    }

    // MARK: - 音檔載入與記憶體配置

    static func prepare(
        url: URL?,
        allocate: BufferAllocator = PreparedAudio.allocateBuffer
    ) throws -> PreparedAudio {

        guard let url = url,
              FileManager.default.fileExists(
                atPath: url.path
              ) else {
            throw AudioError.missingFile
        }

        let file = try AVAudioFile(
            forReading: url,
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )

        try validateFrameCount(file.length)
        try validateFormat(file.processingFormat)

        let capacity = AVAudioFrameCount(file.length)

        guard let source = allocate(
            file.processingFormat,
            capacity
        ),
        source.frameCapacity >= capacity,
        source.format == file.processingFormat else {
            throw AudioError.allocationFailed
        }

        try file.read(into: source)

        return try prepare(
            source: source,
            sourceName: url.lastPathComponent
        )
    }

    // MARK: - 音檔容量與格式驗證

    static func validateFrameCount(
        _ frames: Int64
    ) throws {

        guard frames > 0 else {
            throw AudioError.invalidFormat
        }

        guard frames <= 8_000_000 else {
            throw AudioError.fileTooLarge
        }
    }

    static func validateFormat(
        _ format: AVAudioFormat
    ) throws {

        guard (32_000...96_000).contains(format.sampleRate),
              (1...2).contains(format.channelCount),
              format.commonFormat == .pcmFormatFloat32,
              !format.isInterleaved else {
            throw AudioError.invalidFormat
        }
    }

    // MARK: - 安全音訊資料存取

    static func floatChannels(
        _ buffer: AVAudioPCMBuffer
    ) throws -> UnsafePointer<UnsafeMutablePointer<Float>> {

        guard let channels = buffer.floatChannelData,
              !buffer.format.isInterleaved else {
            throw AudioError.invalidFormat
        }

        return channels
    }

    // MARK: - 六模式 DSP 音訊處理

    static func prepare(
        source: AVAudioPCMBuffer,
        sourceName: String = "Test Audio",
        allocate: BufferAllocator = PreparedAudio.allocateBuffer
    ) throws -> PreparedAudio {

        try validateFormat(source.format)

        try validateFrameCount(
            Int64(source.frameLength)
        )

        let sampleRate = source.format.sampleRate
        let sourceChannels = try floatChannels(source)

        guard let stereoFormat = AVAudioFormat(
            standardFormatWithSampleRate: sampleRate,
            channels: 2
        ) else {
            throw AudioError.invalidFormat
        }

        let frameCount = Int(source.frameLength)

        for channel in 0..<Int(source.format.channelCount) {

            let samples = UnsafeBufferPointer(
                start: sourceChannels[channel],
                count: frameCount
            )

            guard samples.allSatisfy({
                $0.isFinite
            }) else {
                throw AudioError.invalidFormat
            }
        }

        let originalStatistics =
            AudioDSP.statistics(source)

        guard originalStatistics.rms.isFinite,
              originalStatistics.peak.isFinite,
              originalStatistics.rms > 0.000001 else {
            throw AudioError.silentAudio
        }

        var buffers: [AVAudioPCMBuffer] = []

        var logs = [
            "Audio File: \(sourceName)",
            "Sample Rate: \(Int(sampleRate)) Hz",
            "Frames: \(frameCount)",
            "DSP FIR: 129 taps",
            "Focal Model: 18 Hz / 40 kHz"
        ]

        for mode in AudioMode.allCases {

            guard let output = allocate(
                stereoFormat,
                source.frameLength
            ),
            output.frameCapacity >= source.frameLength,
            output.format == stereoFormat else {
                throw AudioError.allocationFailed
            }

            output.frameLength = source.frameLength

            let outputChannels = try floatChannels(output)

            for channel in 0..<2 {

                let sourceChannel = min(
                    channel,
                    Int(source.format.channelCount) - 1
                )

                var samples = Array(
                    UnsafeBufferPointer(
                        start: sourceChannels[sourceChannel],
                        count: frameCount
                    )
                )

                AudioDSP.process(
                    &samples,
                    mode: mode,
                    sampleRate: sampleRate
                )

                for index in samples.indices {
                    outputChannels[channel][index] =
                        samples[index]
                }
            }

            buffers.append(output)

            logs.append(
                "Prepared: \(mode.title)"
            )
        }

        // MARK: - 六模式 RMS 音量匹配

        let statistics = buffers.map {
            AudioDSP.statistics($0)
        }

        let referenceRMS = statistics[0].rms

        guard statistics.allSatisfy({
            $0.rms.isFinite &&
            $0.peak.isFinite &&
            $0.rms > 0.000001
        }) else {
            throw AudioError.silentAudio
        }

        let ratios = statistics.map {
            referenceRMS / $0.rms
        }

        let maximumPeak = zip(
            statistics,
            ratios
        ).reduce(0.0) { current, pair in

            max(
                current,
                Double(pair.0.peak) * pair.1
            )
        }

        let commonGain = min(
            0.5,
            0.85 / max(maximumPeak, 0.000001)
        )

        for index in buffers.indices {

            let buffer = buffers[index]
            let channels = try floatChannels(buffer)

            var gain = Float(
                commonGain * ratios[index]
            )

            for channel in 0..<2 {

                vDSP_vsmul(
                    channels[channel],
                    1,
                    &gain,
                    channels[channel],
                    1,
                    vDSP_Length(buffer.frameLength)
                )
            }

            let measured = AudioDSP.statistics(buffer)

            let rmsDB = 20 * log10(
                max(measured.rms, 0.00000001)
            )

            logs.append(
                String(
                    format: "%@ | RMS %.3f dBFS | Peak %.4f",
                    AudioMode.allCases[index].title,
                    rmsDB,
                    measured.peak
                )
            )
        }

        return PreparedAudio(
            buffers: buffers,
            logs: logs
        )
    }
}

// MARK: - 10. 音響熱管理參數

enum ThermalKind {

    case preamplifier
    case powerAmplifier

    var idleHeat: Double {
        switch self {
        case .preamplifier: return 31
        case .powerAmplifier: return 13
        }
    }

    var loadHeat: Double {
        switch self {
        case .preamplifier: return 12
        case .powerAmplifier: return 42
        }
    }

    var timeConstant: Double {
        switch self {
        case .preamplifier: return 720
        case .powerAmplifier: return 900
        }
    }

    var targetTemperature: Double {
        switch self {
        case .preamplifier: return 55
        case .powerAmplifier: return 52
        }
    }

    var warningTemperature: Double {
        switch self {
        case .preamplifier: return 70
        case .powerAmplifier: return 68
        }
    }
}

// MARK: - 11. AI 溫度預測引擎

enum ThermalPredictionEngine {

    static func unitInterval(
        _ value: Double
    ) -> Double {

        value.isFinite
            ? min(max(value, 0), 1)
            : 0
    }

    static func validTemperature(
        _ value: Double,
        fallback: Double
    ) -> Double {

        value.isFinite &&
        (-273.15...1000).contains(value)
            ? value
            : fallback
    }

    static func canPredict(
        temperature: Double,
        ambient: Double,
        load: Double,
        cooling: Double
    ) -> Bool {

        temperature.isFinite &&
        ambient.isFinite &&
        load.isFinite &&
        cooling.isFinite &&
        (-273.15...1000).contains(temperature) &&
        (-273.15...1000).contains(ambient) &&
        (0...75).contains(temperature - ambient)
    }

    static func predict(
        kind: ThermalKind,
        temperature: Double,
        ambient: Double,
        load: Double,
        cooling: Double
    ) -> Double {

        let inDomain = canPredict(
            temperature: temperature,
            ambient: ambient,
            load: load,
            cooling: cooling
        )

        let ambient = validTemperature(
            ambient,
            fallback: 25
        )

        let temperature = validTemperature(
            temperature,
            fallback: ambient
        )

        let e = temperature - ambient
        let l = unitInterval(load)
        let f = unitInterval(cooling)

        let features: [Double] = [
            1,
            e,
            l,
            f,
            e * f,
            l * f,
            e * f * f,
            l * f * f,
            f * f
        ]

        let weights: [Double]

        switch kind {

        case .preamplifier:

            weights = [
                10.5629943767,
                0.6590900952,
                4.0889010491,
                -1.6310950272,
                -0.2176481364,
                -0.6313916234,
                0.0310691594,
                0.0602516789,
                0.1556501705
            ]

        case .powerAmplifier:

            weights = [
                3.6849905234,
                0.7164451037,
                11.9053539988,
                -0.4626803869,
                -0.1898774327,
                -1.4948135575,
                0.0223274258,
                0.1175106797,
                0.0363723532
            ]
        }

        guard inDomain else {

            return physicalTemperature(
                kind: kind,
                temperature: temperature,
                ambient: ambient,
                load: l,
                cooling: f,
                powered: true,
                seconds: 300
            )
        }

        let result = zip(
            features,
            weights
        ).reduce(0.0) { total, pair in

            total + pair.0 * pair.1
        }

        return ambient + result
    }

    // MARK: - 熱傳導物理模型與備援

    static func physicalTemperature(
        kind: ThermalKind,
        temperature: Double,
        ambient: Double,
        load: Double,
        cooling: Double,
        powered: Bool,
        seconds: Double
    ) -> Double {

        let l = unitInterval(load)
        let f = unitInterval(cooling)

        let ambient = validTemperature(
            ambient,
            fallback: 25
        )

        let temperature = validTemperature(
            temperature,
            fallback: ambient
        )

        let seconds = seconds.isFinite
            ? max(seconds, 0)
            : 0

        let coolingFactor = 1 + 0.8 * f

        let heat = powered
            ? kind.idleHeat + kind.loadHeat * l
            : 0

        let equilibrium =
            ambient + heat / coolingFactor

        let decay = exp(
            -seconds * coolingFactor
            / kind.timeConstant
        )

        return equilibrium
            + (temperature - equilibrium) * decay
    }
}

// MARK: - 12. AI 智慧散熱控制

struct ThermalUnit {

    let kind: ThermalKind

    private(set) var temperature: Double
    private(set) var predictedTemperature: Double
    private(set) var cooling: Double = 0
    private(set) var powered = false
    private(set) var usesAI = false

    init(
        kind: ThermalKind,
        temperature: Double = 25
    ) {

        self.kind = kind

        let safeTemperature =
            ThermalPredictionEngine.validTemperature(
                temperature,
                fallback: 25
            )

        self.temperature = safeTemperature
        self.predictedTemperature = safeTemperature
    }

    var isWarning: Bool {

        temperature >= kind.warningTemperature ||
        predictedTemperature >= kind.warningTemperature
    }

    mutating func update(
        ambient: Double,
        load: Double,
        powered: Bool,
        seconds: Double
    ) {

        guard ambient.isFinite,
              (-273.15...1000).contains(ambient),
              load.isFinite,
              seconds.isFinite,
              seconds >= 0 else {
            return
        }

        self.powered = powered

        let l =
            ThermalPredictionEngine.unitInterval(load)

        cooling = 0

        if powered {

            let availableCooling: [Double] = [
                0, 0.35, 0.70, 1
            ]

            cooling = availableCooling.first { value in

                ThermalPredictionEngine.predict(
                    kind: kind,
                    temperature: temperature,
                    ambient: ambient,
                    load: l,
                    cooling: value
                ) <= kind.targetTemperature

            } ?? 1

            if temperature >= kind.warningTemperature {
                cooling = 1
            }
        }

        temperature =
            ThermalPredictionEngine.physicalTemperature(
                kind: kind,
                temperature: temperature,
                ambient: ambient,
                load: l,
                cooling: cooling,
                powered: powered,
                seconds: seconds
            )

        usesAI = powered &&
            ThermalPredictionEngine.canPredict(
                temperature: temperature,
                ambient: ambient,
                load: l,
                cooling: cooling
            )

        if powered {

            predictedTemperature =
                ThermalPredictionEngine.predict(
                    kind: kind,
                    temperature: temperature,
                    ambient: ambient,
                    load: l,
                    cooling: cooling
                )

        } else {

            predictedTemperature =
                ThermalPredictionEngine.physicalTemperature(
                    kind: kind,
                    temperature: temperature,
                    ambient: ambient,
                    load: 0,
                    cooling: 0,
                    powered: false,
                    seconds: 300
                )
        }
    }
}

// MARK: - 13. 音訊負載分析

enum AudioLoadAnalyzer {

    static func load(
        rms: Float
    ) -> Double {

        guard rms.isFinite else {
            return 0
        }

        let normalized =
            Double(max(rms, 0)) / 0.25

        return min(
            max(normalized * normalized, 0),
            1
        )
    }

    static func meterLevel(
        rms: Float
    ) -> CGFloat {

        guard rms.isFinite else {
            return 0
        }

        let db = 20 * log10(
            max(Double(rms), 0.000001)
        )

        return CGFloat(
            min(max((db + 50) / 50, 0), 1)
        )
    }
}

// MARK: - 14. 三組音響熱管理系統

struct ThermalManagementSystem {

    private(set) var preamplifier: ThermalUnit
    private(set) var leftPower: ThermalUnit
    private(set) var rightPower: ThermalUnit

    let ambientTemperature: Double = 25

    init(initialTemperature: Double = 25) {

        preamplifier = ThermalUnit(
            kind: .preamplifier,
            temperature: initialTemperature
        )

        leftPower = ThermalUnit(
            kind: .powerAmplifier,
            temperature: initialTemperature
        )

        rightPower = ThermalUnit(
            kind: .powerAmplifier,
            temperature: initialTemperature
        )
    }

    var hasWarning: Bool {

        preamplifier.isWarning ||
        leftPower.isWarning ||
        rightPower.isWarning
    }

    var isAIActive: Bool {

        preamplifier.usesAI ||
        leftPower.usesAI ||
        rightPower.usesAI
    }

    var isPowered: Bool {

        preamplifier.powered ||
        leftPower.powered ||
        rightPower.powered
    }

    mutating func update(
        preampOn: Bool,
        powerOn: Bool,
        leftRMS: Float,
        rightRMS: Float,
        seconds: Double
    ) {

        let leftLoad =
            AudioLoadAnalyzer.load(rms: leftRMS)

        let rightLoad =
            AudioLoadAnalyzer.load(rms: rightRMS)

        preamplifier.update(
            ambient: ambientTemperature,
            load: (leftLoad + rightLoad) / 2,
            powered: preampOn,
            seconds: seconds
        )

        leftPower.update(
            ambient: ambientTemperature,
            load: leftLoad,
            powered: powerOn,
            seconds: seconds
        )

        rightPower.update(
            ambient: ambientTemperature,
            load: rightLoad,
            powered: powerOn,
            seconds: seconds
        )
    }
}

// MARK: - 15. 真空管暖橘色動態發光

final class VacuumTubeView: UIView {

    private let glass = CALayer()
    private let glow = CALayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        configureLayers()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureLayers()
    }

    private func configureLayers() {

        backgroundColor = .clear

        glass.backgroundColor =
            UIColor(white: 0.20, alpha: 1).cgColor

        glass.borderColor =
            UIColor(white: 0.65, alpha: 1).cgColor

        glass.borderWidth = 1

        glow.backgroundColor =
            UIColor.systemOrange.cgColor

        glow.shadowColor =
            UIColor.systemOrange.cgColor

        glow.shadowRadius = 14
        glow.shadowOffset = .zero
        glow.opacity = 0

        layer.addSublayer(glass)
        layer.addSublayer(glow)
    }

    override func layoutSubviews() {

        super.layoutSubviews()

        glass.frame = bounds.insetBy(
            dx: 3,
            dy: 3
        )

        glass.cornerRadius =
            glass.bounds.width / 2

        glow.frame = bounds.insetBy(
            dx: bounds.width * 0.34,
            dy: bounds.height * 0.18
        )

        glow.cornerRadius =
            glow.bounds.width / 2
    }

    func setPowered(_ powered: Bool) {

        CATransaction.begin()
        CATransaction.setAnimationDuration(0.45)

        glow.opacity = powered ? 1 : 0
        glow.shadowOpacity = powered ? 0.9 : 0

        CATransaction.commit()
    }
}

// MARK: - 16. Hi-End 冰藍色雙聲道動態功率表

final class VUMeterView: UIView {

    private(set) var displayedLevel: CGFloat = 0
    private(set) var isBacklightOn = false

    var gradientFactory: ([CGColor]) -> CGGradient? = {
        CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: $0 as CFArray,
            locations: [0, 0.65, 1]
        )
    }

    // MARK: - 淡冰藍色背光開關

    func setPowered(_ powered: Bool) {

        guard isBacklightOn != powered else {
            return
        }

        isBacklightOn = powered

        if !powered {
            reset()
        }

        setNeedsDisplay()

        let fade = CATransition()
        fade.type = .fade
        fade.duration = 0.45

        fade.timingFunction =
            CAMediaTimingFunction(name: .easeInEaseOut)

        layer.add(
            fade,
            forKey: "meterBacklight"
        )
    }

    // MARK: - 左右聲道平滑動態指針

    func setLevel(_ value: CGFloat) {

        guard value.isFinite else {
            return
        }

        let target = min(max(value, 0), 1)

        let speed: CGFloat =
            target > displayedLevel ? 0.42 : 0.12

        displayedLevel +=
            (target - displayedLevel) * speed

        accessibilityValue = String(
            format: "%.0f%%",
            Double(displayedLevel * 100)
        )

        setNeedsDisplay()
    }

    // MARK: - 停止播放指針歸零

    func reset() {

        displayedLevel = 0
        accessibilityValue = "0%"

        setNeedsDisplay()
    }

    // MARK: - Hi-End 冰藍色功率表繪製

    override func draw(_ rect: CGRect) {

        guard let context = UIGraphicsGetCurrentContext(),
              bounds.width > 12,
              bounds.height > 24 else {
            return
        }

        let panel = bounds.insetBy(dx: 1, dy: 1)

        // MARK: - 黑色精密金屬外框

        let face = UIBezierPath(
            roundedRect: panel,
            cornerRadius: 8
        )

        UIColor(white: 0.07, alpha: 1).setFill()
        face.fill()

        let innerRect = panel.insetBy(dx: 4, dy: 4)

        let innerFace = UIBezierPath(
            roundedRect: innerRect,
            cornerRadius: 5
        )

        // MARK: - 淡冰藍色 LED 背光

        context.saveGState()
        innerFace.addClip()

        let colors: [CGColor]

        if isBacklightOn {

            colors = [
                UIColor(
                    red: 0.82, green: 0.95,
                    blue: 1.00, alpha: 1
                ).cgColor,
                UIColor(
                    red: 0.53, green: 0.80,
                    blue: 0.96, alpha: 1
                ).cgColor,
                UIColor(
                    red: 0.22, green: 0.43,
                    blue: 0.63, alpha: 1
                ).cgColor
            ]

        } else {

            colors = [
                UIColor(
                    red: 0.22, green: 0.27,
                    blue: 0.32, alpha: 1
                ).cgColor,
                UIColor(
                    red: 0.12, green: 0.16,
                    blue: 0.20, alpha: 1
                ).cgColor,
                UIColor(
                    red: 0.05, green: 0.08,
                    blue: 0.12, alpha: 1
                ).cgColor
            ]
        }

        // MARK: - 冰藍色漸層與繪圖備援

        if let gradient = gradientFactory(colors) {

            let lightCenter = CGPoint(
                x: innerRect.midX,
                y: innerRect.midY
            )

            context.drawRadialGradient(
                gradient,
                startCenter: lightCenter,
                startRadius: 0,
                endCenter: lightCenter,
                endRadius: max(
                    innerRect.width,
                    innerRect.height
                ) * 0.65,
                options: [.drawsAfterEndLocation]
            )

        } else {

            context.setFillColor(colors[1])
            context.fill(innerRect)
        }

        context.restoreGState()

        // MARK: - 金屬內框

        context.setStrokeColor(
            UIColor(white: 0.42, alpha: 1).cgColor
        )

        context.setLineWidth(0.6)
        context.addPath(innerFace.cgPath)
        context.strokePath()

        // MARK: - 指針中心及擺動角度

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

        // MARK: - 深藍色精密刻度

        let scaleColor = isBacklightOn
            ? UIColor(
                red: 0.10, green: 0.24,
                blue: 0.36, alpha: 1
            )
            : UIColor(white: 0.48, alpha: 1)

        for i in 0...20 {

            let angle =
                start + (end - start) * Double(i) / 20

            let major = i % 4 == 0

            let inner = max(
                0,
                radius - (major ? 10 : 6)
            )

            let p1 = CGPoint(
                x: center.x + CGFloat(cos(angle)) * inner,
                y: center.y + CGFloat(sin(angle)) * inner
            )

            let p2 = CGPoint(
                x: center.x + CGFloat(cos(angle)) * radius,
                y: center.y + CGFloat(sin(angle)) * radius
            )

            context.setStrokeColor(scaleColor.cgColor)
            context.setLineWidth(major ? 1.6 : 0.8)

            context.move(to: p1)
            context.addLine(to: p2)
            context.strokePath()
        }

        // MARK: - dBFS 音訊電平數字

        let scaleLabels = [
            "-50", "-40", "-30",
            "-20", "-10", "0"
        ]

        let scaleAttributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedDigitSystemFont(
                ofSize: 8,
                weight: .medium
            ),
            .foregroundColor: scaleColor
        ]

        for (index, label) in scaleLabels.enumerated() {

            let angle =
                start + (end - start) * Double(index) / 5

            let distance = max(0, radius - 18)

            let text = label as NSString

            let size = text.size(
                withAttributes: scaleAttributes
            )

            text.draw(
                at: CGPoint(
                    x: center.x
                        + CGFloat(cos(angle)) * distance
                        - size.width / 2,
                    y: center.y
                        + CGFloat(sin(angle)) * distance
                        - size.height / 2
                ),
                withAttributes: scaleAttributes
            )
        }

        // MARK: - 淡藍色發光動態指針

        let angle =
            start + (end - start) * Double(displayedLevel)

        let needleLength = max(0, radius - 3)

        let tip = CGPoint(
            x: center.x + CGFloat(cos(angle)) * needleLength,
            y: center.y + CGFloat(sin(angle)) * needleLength
        )

        context.saveGState()
        context.setLineCap(.round)

        if isBacklightOn {

            context.setShadow(
                offset: .zero,
                blur: 7,
                color: UIColor(
                    red: 0.35, green: 0.80,
                    blue: 1.00, alpha: 0.85
                ).cgColor
            )
        }

        context.setStrokeColor(
            UIColor(
                red: 0.08, green: 0.28,
                blue: 0.48, alpha: 1
            ).cgColor
        )

        context.setLineWidth(3.4)
        context.move(to: center)
        context.addLine(to: tip)
        context.strokePath()

        let needleColor = isBacklightOn
            ? UIColor(
                red: 0.77, green: 0.94,
                blue: 1.00, alpha: 1
            )
            : UIColor(
                red: 0.30, green: 0.44,
                blue: 0.56, alpha: 1
            )

        context.setStrokeColor(needleColor.cgColor)
        context.setLineWidth(1.8)
        context.move(to: center)
        context.addLine(to: tip)
        context.strokePath()

        context.restoreGState()

        // MARK: - 金屬指針中心軸

        let hub = CGRect(
            x: center.x - 4,
            y: center.y - 4,
            width: 8,
            height: 8
        )

        context.setFillColor(
            UIColor(white: 0.16, alpha: 1).cgColor
        )

        context.fillEllipse(in: hub)

        context.setStrokeColor(
            UIColor(
                red: 0.45, green: 0.63,
                blue: 0.75, alpha: 1
            ).cgColor
        )

        context.setLineWidth(0.7)
        context.strokeEllipse(in: hub)

        // MARK: - Hi-End VU 音訊電平標示

        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedSystemFont(
                ofSize: 9,
                weight: .semibold
            ),
            .foregroundColor: scaleColor
        ]

        let title = "VU / dBFS" as NSString

        let size = title.size(
            withAttributes: attributes
        )

        title.draw(
            at: CGPoint(
                x: panel.midX - size.width / 2,
                y: panel.midY + 4
            ),
            withAttributes: attributes
        )
    }
}

// MARK: - 17. 動態指針弱參考管理

private final class MeterDisplayTarget: NSObject {

    weak var owner: ViewController?

    init(owner: ViewController) {
        self.owner = owner
        super.init()
    }

    @MainActor @objc func tick() {
        owner?.updateMeters()
    }
}

// MARK: - 18. 音訊中斷恢復策略

struct InterruptionPolicy {

    private(set) var isInterrupted = false
    private var resumeRequested = false

    mutating func begin(wasPlaying: Bool) {

        guard !isInterrupted else {
            return
        }

        isInterrupted = true
        resumeRequested = wasPlaying
    }

    mutating func cancelResume() {
        resumeRequested = false
    }

    mutating func end(
        allowed: Bool,
        visible: Bool
    ) -> Bool {

        let result =
            isInterrupted &&
            resumeRequested &&
            allowed &&
            visible

        isInterrupted = false
        resumeRequested = false

        return result
    }
}

// MARK: - 19. 音訊播放引擎協定

protocol AudioPlaybackControlling: AnyObject {

    var players: [AVAudioPlayerNode] { get }

    func configure(_ audio: PreparedAudio) throws

    func select(_ mode: AudioMode)

    func setVolume(_ value: Float)

    func start(
        _ audio: PreparedAudio,
        mode: AudioMode
    ) throws

    func stop(releaseSession: Bool) throws
}

// MARK: - 獨立音訊播放引擎

final class PlaybackEngine: AudioPlaybackControlling {

    private let engine = AVAudioEngine()

    private(set) var players: [AVAudioPlayerNode] = []

    private var sessionActive = false

    private let activate: () throws -> Void
    private let deactivate: () throws -> Void

    private let startEngine: (AVAudioEngine) throws -> Void

    private var configuredAudio: PreparedAudio?

    var outputVolume: Float {
        engine.mainMixerNode.outputVolume
    }

    init(
        activate: @escaping () throws -> Void = {

            let session = AVAudioSession.sharedInstance()

            try session.setCategory(
                .playback,
                mode: .default
            )

            try session.setActive(true)
        },

        deactivate: @escaping () throws -> Void = {

            try AVAudioSession.sharedInstance().setActive(
                false,
                options: [.notifyOthersOnDeactivation]
            )
        },

        startEngine: @escaping (AVAudioEngine) throws -> Void = {
            try $0.start()
        }
    ) {

        self.activate = activate
        self.deactivate = deactivate
        self.startEngine = startEngine
    }

    // MARK: - 六模式播放引擎配置

    func configure(
        _ audio: PreparedAudio
    ) throws {

        guard audio.buffers.count == AudioMode.allCases.count,
              let first = audio.buffers.first,
              first.frameLength > 0,
              first.format.channelCount == 2,
              audio.buffers.allSatisfy({
                  $0.frameLength == first.frameLength &&
                  $0.format == first.format
              }) else {
            throw AudioError.invalidPlaybackState
        }

        try PreparedAudio.validateFormat(first.format)

        try stop()

        configuredAudio = nil

        for player in players {
            engine.detach(player)
        }

        players.removeAll()

        for buffer in audio.buffers {

            let player = AVAudioPlayerNode()

            engine.attach(player)

            engine.connect(
                player,
                to: engine.mainMixerNode,
                format: buffer.format
            )

            player.volume = 0

            players.append(player)
        }

        configuredAudio = audio
    }

    // MARK: - 音響模式選擇

    func select(_ mode: AudioMode) {

        for (i, player) in players.enumerated() {
            player.volume = i == mode.rawValue ? 1 : 0
        }
    }

    // MARK: - 音量上下限保護

    func setVolume(_ value: Float) {

        engine.mainMixerNode.outputVolume =
            value.isFinite
                ? min(max(value, 0), 1)
                : 0
    }

    // MARK: - 六模式同步播放

    func start(
        _ audio: PreparedAudio,
        mode: AudioMode
    ) throws {

        guard configuredAudio === audio,
              players.count == AudioMode.allCases.count,
              players.count == audio.buffers.count else {
            throw AudioError.invalidPlaybackState
        }

        do {

            try activate()

            sessionActive = true

            engine.prepare()

            try startEngine(engine)

            for (player, buffer) in zip(
                players,
                audio.buffers
            ) {

                player.stop()

                player.scheduleBuffer(
                    buffer,
                    at: nil,
                    options: [.loops],
                    completionHandler: nil
                )
            }

            select(mode)

            let start = AVAudioTime(
                hostTime: mach_absolute_time()
                    + AVAudioTime.hostTime(forSeconds: 0.3)
            )

            for player in players {
                player.play(at: start)
            }

        } catch {

            try? stop()

            throw error
        }
    }

    // MARK: - 停止播放及釋放音訊資源

    func stop(
        releaseSession: Bool = true
    ) throws {

        for player in players {
            player.stop()
        }

        engine.stop()

        if sessionActive {

            if releaseSession {
                try deactivate()
            }

            sessionActive = false
        }
    }

    deinit {
        try? stop()
    }
}

// MARK: - 20. 安全音訊取樣與功率表分析

enum MeterSampleReader {

    static func read(
        buffer: AVAudioPCMBuffer,
        sampleTime: AVAudioFramePosition
    ) -> (left: Float, right: Float, seconds: Int)? {

        let totalFrames = Int(buffer.frameLength)

        guard sampleTime >= 0,
              totalFrames > 0,
              buffer.format.channelCount == 2,
              !buffer.format.isInterleaved,
              let channels = buffer.floatChannelData else {
            return nil
        }

        let frame = Int(
            sampleTime % Int64(totalFrames)
        )

        let windowSize = max(
            1,
            Int(buffer.format.sampleRate * 0.02)
        )

        let count = min(
            windowSize,
            totalFrames - frame
        )

        var left: Float = 0
        var right: Float = 0

        vDSP_rmsqv(
            channels[0].advanced(by: frame),
            1,
            &left,
            vDSP_Length(count)
        )

        vDSP_rmsqv(
            channels[1].advanced(by: frame),
            1,
            &right,
            vDSP_Length(count)
        )

        let seconds = Int(
            Double(frame) / buffer.format.sampleRate
        )

        return (left, right, seconds)
    }
}

// MARK: - 21. 主畫面控制器

final class ViewController: UIViewController {

    var playback: AudioPlaybackControlling = PlaybackEngine()

    var audioLoader: @Sendable (Int) throws -> PreparedAudio = {
        try ViewController.loadAudio(attempt: $0)
    }

    private var players: [AVAudioPlayerNode] {
        playback.players
    }

    private(set) var interruption = InterruptionPolicy()

    private(set) var visible = false
    private(set) var preparing = false
    private(set) var prepareAttempts = 0

    private var backgroundAt: CFTimeInterval?
    private var foregroundActive = true

    private(set) var prepared: PreparedAudio?
    private(set) var selectedMode: AudioMode = .original
    private(set) var isPlaying = false

    private var displayLink: CADisplayLink?

    var thermalSystem = ThermalManagementSystem()

    private var thermalTimer: Timer?
    private var lastThermalTick: CFTimeInterval = 0

    private var currentLeftRMS: Float = 0
    private var currentRightRMS: Float = 0

    private var previousThermalWarning = false

    private let logger = Logger(
        subsystem: "AIHiEndAudio",
        category: "AudioV6"
    )

    private let gold = UIColor(
        red: 0.88,
        green: 0.76,
        blue: 0.52,
        alpha: 1
    )

    private let titleLabel = UILabel()

    let modeLabel = UILabel()
    let statusLabel = UILabel()
    let volumeLabel = UILabel()
    let timeLabel = UILabel()
    let thermalReadout = UILabel()

    let leftMeter = VUMeterView(frame: .zero)
    let rightMeter = VUMeterView(frame: .zero)

    private let tubes = (0..<4).map { _ in
        VacuumTubeView(frame: .zero)
    }

    let playButton = UIButton(type: .system)
    let volumeSlider = UISlider()
    let console = UITextView()

    let modeSelector = UISegmentedControl(
        items: [
            "原音",
            "前級",
            "後級",
            "Focal",
            "前後級",
            "全套"
        ]
    )

    // MARK: - 22. App 生命週期

    override func viewDidLoad() {

        super.viewDidLoad()

        buildUI()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(audioInterrupted(_:)),
            name: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance()
        )

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(appBackground),
            name: UIApplication.didEnterBackgroundNotification,
            object: nil
        )

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(appForeground),
            name: UIApplication.willEnterForegroundNotification,
            object: nil
        )

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(appActivated),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )

        log(
            "AI Hi-End Audio V6.3",
            color: gold
        )

        log(
            "Ice Blue Dual Mono VU Meter",
            color: .systemCyan
        )

        log(
            "音效與溫度為模擬；未經實機量測驗證",
            color: .systemOrange
        )

        log(
            "開始準備六種音響模式",
            color: .systemPurple
        )

        prepareAudio()
    }

    override func viewDidAppear(_ animated: Bool) {

        super.viewDidAppear(animated)

        visible = true

        foregroundActive =
            UIApplication.shared.applicationState != .background

        startThermalManagement()
    }

    override func viewDidDisappear(_ animated: Bool) {

        super.viewDidDisappear(animated)

        sceneDisconnected()
    }

    // MARK: - 畫面離開與 Scene 資源釋放

    func sceneDisconnected() {

        visible = false

        interruption.cancelResume()

        thermalTimer?.invalidate()
        thermalTimer = nil

        stopPlayback()
    }

    deinit {

        thermalTimer?.invalidate()
        displayLink?.invalidate()

        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - 23. 共用介面元件

    private func makeLabel(
        _ title: String,
        size: CGFloat = 14,
        color: UIColor = .white
    ) -> UILabel {

        let label = UILabel()

        label.text = title
        label.textColor = color

        label.font = .systemFont(
            ofSize: size,
            weight: .medium
        )

        label.numberOfLines = 0

        return label
    }

    private func makePanel(
        title: String,
        content: UIView
    ) -> UIStackView {

        let heading = makeLabel(
            title,
            size: 12,
            color: gold
        )

        heading.textAlignment = .center

        let panel = UIStackView(
            arrangedSubviews: [heading, content]
        )

        panel.axis = .vertical
        panel.spacing = 12

        panel.isLayoutMarginsRelativeArrangement = true

        panel.layoutMargins = UIEdgeInsets(
            top: 14,
            left: 12,
            bottom: 14,
            right: 12
        )

        panel.backgroundColor =
            UIColor(white: 0.13, alpha: 1)

        panel.layer.cornerRadius = 10
        panel.layer.borderWidth = 1

        panel.layer.borderColor =
            UIColor(white: 0.30, alpha: 1).cgColor

        return panel
    }

    // MARK: - 24. UIKit 旗艦主畫面

    private func buildUI() {

        view.backgroundColor =
            UIColor(white: 0.045, alpha: 1)

        let scroll = UIScrollView()

        scroll.accessibilityIdentifier = "audio.scroll"
        scroll.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(scroll)

        // MARK: - 直向與橫向安全區域

        let safeArea = view.safeAreaLayoutGuide

        NSLayoutConstraint.activate([

            scroll.topAnchor.constraint(
                equalTo: safeArea.topAnchor
            ),

            scroll.leadingAnchor.constraint(
                equalTo: safeArea.leadingAnchor
            ),

            scroll.trailingAnchor.constraint(
                equalTo: safeArea.trailingAnchor
            ),

            scroll.bottomAnchor.constraint(
                equalTo: safeArea.bottomAnchor
            )
        ])

        let stack = UIStackView()

        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false

        scroll.addSubview(stack)

        NSLayoutConstraint.activate([

            stack.topAnchor.constraint(
                equalTo: scroll.contentLayoutGuide.topAnchor,
                constant: 12
            ),

            stack.leadingAnchor.constraint(
                equalTo: scroll.contentLayoutGuide.leadingAnchor,
                constant: 14
            ),

            stack.trailingAnchor.constraint(
                equalTo: scroll.contentLayoutGuide.trailingAnchor,
                constant: -14
            ),

            stack.bottomAnchor.constraint(
                equalTo: scroll.contentLayoutGuide.bottomAnchor,
                constant: -16
            ),

            stack.widthAnchor.constraint(
                equalTo: scroll.frameLayoutGuide.widthAnchor,
                constant: -28
            )
        ])

        // MARK: - Hi-End 主標題

        titleLabel.text = "AI HI-END AUDIO V6.3"
        titleLabel.textColor = gold

        titleLabel.font = .systemFont(
            ofSize: 22,
            weight: .bold
        )

        titleLabel.textAlignment = .center

        stack.addArrangedSubview(titleLabel)

        let subtitle = makeLabel(
            "HIGH-FIDELITY SOUND REPRODUCTION",
            size: 11,
            color: .lightGray
        )

        subtitle.textAlignment = .center

        stack.addArrangedSubview(subtitle)

        // MARK: - REF 20 真空管前級

        let tubeStack = UIStackView(
            arrangedSubviews: tubes
        )

        tubeStack.axis = .horizontal
        tubeStack.distribution = .fillEqually
        tubeStack.spacing = 12

        tubeStack.heightAnchor.constraint(
            equalToConstant: 74
        ).isActive = true

        stack.addArrangedSubview(
            makePanel(
                title: "AUDIO RESEARCH — REF 20",
                content: tubeStack
            )
        )

        // MARK: - Boulder 3050 冰藍色雙功率表

        leftMeter.isAccessibilityElement = true
        rightMeter.isAccessibilityElement = true

        leftMeter.accessibilityLabel = "左聲道音訊電平"
        rightMeter.accessibilityLabel = "右聲道音訊電平"

        leftMeter.accessibilityIdentifier = "meter.left"
        rightMeter.accessibilityIdentifier = "meter.right"

        leftMeter.backgroundColor = .clear
        rightMeter.backgroundColor = .clear

        leftMeter.isOpaque = false
        rightMeter.isOpaque = false

        leftMeter.contentMode = .redraw
        rightMeter.contentMode = .redraw

        leftMeter.reset()
        rightMeter.reset()

        leftMeter.setPowered(false)
        rightMeter.setPowered(false)

        let leftLabel = makeLabel(
            "LEFT CHANNEL",
            size: 10,
            color: .lightGray
        )

        let rightLabel = makeLabel(
            "RIGHT CHANNEL",
            size: 10,
            color: .lightGray
        )

        leftLabel.textAlignment = .center
        rightLabel.textAlignment = .center

        leftMeter.heightAnchor.constraint(
            equalToConstant: 108
        ).isActive = true

        rightMeter.heightAnchor.constraint(
            equalToConstant: 108
        ).isActive = true

        let leftStack = UIStackView(
            arrangedSubviews: [leftMeter, leftLabel]
        )

        leftStack.axis = .vertical
        leftStack.spacing = 5

        let rightStack = UIStackView(
            arrangedSubviews: [rightMeter, rightLabel]
        )

        rightStack.axis = .vertical
        rightStack.spacing = 5

        let meterStack = UIStackView(
            arrangedSubviews: [leftStack, rightStack]
        )

        meterStack.axis = .horizontal
        meterStack.distribution = .fillEqually
        meterStack.spacing = 12

        stack.addArrangedSubview(
            makePanel(
                title: "BOULDER 3050 — DUAL MONO",
                content: meterStack
            )
        )

        // MARK: - Focal 旗艦揚聲器

        let focalLabel = makeLabel(
            "GRANDE UTOPIA EM EVO × 2\n"
            + "18 Hz – 40 kHz | 14 Hz (-6 dB)",
            size: 13
        )

        focalLabel.textAlignment = .center

        stack.addArrangedSubview(
            makePanel(
                title: "FOCAL — FLAGSHIP LOUDSPEAKERS",
                content: focalLabel
            )
        )

        // MARK: - 六模式切換介面

        modeSelector.selectedSegmentIndex = 0
        modeSelector.accessibilityIdentifier = "audio.mode"
        modeSelector.selectedSegmentTintColor = gold

        modeSelector.backgroundColor =
            UIColor(white: 0.15, alpha: 1)

        modeSelector.setTitleTextAttributes(
            [
                .foregroundColor: UIColor.white,
                .font: UIFont.systemFont(ofSize: 11)
            ],
            for: .normal
        )

        modeSelector.setTitleTextAttributes(
            [
                .foregroundColor: UIColor.black,
                .font: UIFont.boldSystemFont(ofSize: 11)
            ],
            for: .selected
        )

        modeSelector.addTarget(
            self,
            action: #selector(modeChanged),
            for: .valueChanged
        )

        stack.addArrangedSubview(modeSelector)

        modeLabel.text = AudioMode.original.title
        modeLabel.textColor = gold
        modeLabel.textAlignment = .center
        modeLabel.numberOfLines = 0

        modeLabel.accessibilityIdentifier = "audio.modeTitle"

        modeLabel.font = .systemFont(
            ofSize: 14,
            weight: .semibold
        )

        stack.addArrangedSubview(modeLabel)

        // MARK: - 數字音量顯示

        volumeLabel.text = "VOLUME 50"
        volumeLabel.textColor = .systemGreen
        volumeLabel.textAlignment = .center

        volumeLabel.accessibilityIdentifier = "audio.volumeValue"

        volumeLabel.font = .monospacedDigitSystemFont(
            ofSize: 24,
            weight: .medium
        )

        volumeLabel.backgroundColor = .black

        volumeLabel.heightAnchor.constraint(
            equalToConstant: 42
        ).isActive = true

        stack.addArrangedSubview(volumeLabel)

        // MARK: - 直向與橫向音量滑桿

        volumeSlider.minimumValue = 0
        volumeSlider.maximumValue = 1
        volumeSlider.value = 0.5

        volumeSlider.minimumTrackTintColor = gold

        volumeSlider.accessibilityLabel = "播放音量"
        volumeSlider.accessibilityIdentifier = "audio.volume"

        volumeSlider.addTarget(
            self,
            action: #selector(volumeChanged),
            for: .valueChanged
        )

        stack.addArrangedSubview(volumeSlider)

        // MARK: - 音樂播放介面

        let songLabel = makeLabel(
            "Amazing Grace — Southern Aire",
            size: 13
        )

        songLabel.textAlignment = .center

        stack.addArrangedSubview(songLabel)

        timeLabel.text = "00:00"
        timeLabel.textColor = .lightGray
        timeLabel.textAlignment = .center
        timeLabel.accessibilityIdentifier = "audio.time"

        timeLabel.font = .monospacedDigitSystemFont(
            ofSize: 13,
            weight: .regular
        )

        stack.addArrangedSubview(timeLabel)

        playButton.setTitle(
            "準備音訊中...",
            for: .normal
        )

        playButton.accessibilityIdentifier = "audio.play"

        playButton.setTitleColor(.black, for: .normal)

        playButton.backgroundColor = gold
        playButton.layer.cornerRadius = 10

        playButton.heightAnchor.constraint(
            equalToConstant: 46
        ).isActive = true

        playButton.isEnabled = false
        playButton.alpha = 0.5

        playButton.addTarget(
            self,
            action: #selector(togglePlayback),
            for: .touchUpInside
        )

        stack.addArrangedSubview(playButton)

        statusLabel.text = "PROCESSING"
        statusLabel.textColor = .systemPurple
        statusLabel.textAlignment = .center

        statusLabel.accessibilityIdentifier = "audio.status"

        statusLabel.font = .monospacedSystemFont(
            ofSize: 12,
            weight: .medium
        )

        stack.addArrangedSubview(statusLabel)

        // MARK: - AI 智慧熱管理面板

        thermalReadout.numberOfLines = 0
        thermalReadout.textColor = .systemGreen

        thermalReadout.font = .monospacedSystemFont(
            ofSize: 12,
            weight: .medium
        )

        thermalReadout.isAccessibilityElement = true
        thermalReadout.accessibilityIdentifier = "thermal.readout"

        stack.addArrangedSubview(
            makePanel(
                title: "AI THERMAL MANAGEMENT — SIMULATION",
                content: thermalReadout
            )
        )

        renderThermalStatus()

        // MARK: - 彩色 Console 面板

        let consoleTitle = makeLabel(
            "SYSTEM CONSOLE",
            size: 12,
            color: gold
        )

        let clearButton = UIButton(type: .system)

        clearButton.setTitle(
            "Clear",
            for: .normal
        )

        clearButton.accessibilityIdentifier = "console.clear"
        clearButton.tintColor = gold

        clearButton.addTarget(
            self,
            action: #selector(clearConsole),
            for: .touchUpInside
        )

        let consoleHeader = UIStackView(
            arrangedSubviews: [
                consoleTitle,
                clearButton
            ]
        )

        consoleHeader.axis = .horizontal
        consoleHeader.distribution = .equalSpacing

        stack.addArrangedSubview(consoleHeader)

        console.accessibilityIdentifier = "console.text"
        console.backgroundColor = .black

        console.isEditable = false
        console.isSelectable = true

        console.font = .monospacedSystemFont(
            ofSize: 11,
            weight: .regular
        )

        console.layer.cornerRadius = 8

        console.heightAnchor.constraint(
            equalToConstant: 210
        ).isActive = true

        stack.addArrangedSubview(console)
    }

    // MARK: - 25. 背景音訊運算與重新嘗試

    func prepareAudio() {

        guard !preparing else {
            return
        }

        preparing = true
        prepareAttempts += 1

        let attempt = prepareAttempts
        let loader = audioLoader

        prepared = nil

        statusLabel.text = "PROCESSING"
        statusLabel.textColor = .systemPurple

        playButton.setTitle(
            "準備音訊中...",
            for: .normal
        )

        playButton.isEnabled = false
        playButton.alpha = 0.5

        DispatchQueue.global(
            qos: .userInitiated
        ).async { [weak self] in

            let result = Result {
                try loader(attempt)
            }

            DispatchQueue.main.async { [weak self] in

                self?.finishPreparation(result)
            }
        }
    }

    // MARK: - Debug 自動化測試音源

    nonisolated static func loadAudio(
        attempt: Int
    ) throws -> PreparedAudio {

        #if DEBUG

        let arguments =
            ProcessInfo.processInfo.arguments

        if arguments.contains("--uitest-missing-once"),
           attempt == 1 {

            return try PreparedAudio.prepare(url: nil)
        }

        if arguments.contains("--uitest-tone") ||
           arguments.contains("--uitest-missing-once") {

            return try PreparedAudio.prepare(
                source: makeTestTone(),
                sourceName: "UI Test Tone"
            )
        }

        #endif

        return try PreparedAudio.prepare()
    }

    #if DEBUG

    nonisolated static func makeTestTone(
        allocate: PreparedAudio.BufferAllocator =
            PreparedAudio.allocateBuffer
    ) throws -> AVAudioPCMBuffer {

        guard let format = AVAudioFormat(
            standardFormatWithSampleRate: 44100,
            channels: 2
        ),

        let buffer = allocate(format, 44100),

        buffer.frameCapacity >= 44100,

        buffer.format == format,

        let channels = buffer.floatChannelData else {

            throw AudioError.allocationFailed
        }

        buffer.frameLength = 44100

        for i in 0..<44100 {

            channels[0][i] = Float(
                0.2 * sin(
                    2 * Double.pi * 440
                    * Double(i) / 44100
                )
            )

            channels[1][i] = Float(
                0.1 * sin(
                    2 * Double.pi * 660
                    * Double(i) / 44100
                )
            )
        }

        return buffer
    }

    #endif

    // MARK: - 音訊準備完成

    func finishPreparation(
        _ result: Result<PreparedAudio, Error>
    ) {

        preparing = false

        do {

            let audio = try result.get()

            try playback.configure(audio)

            prepared = audio

            playback.setVolume(volumeSlider.value)

            updateModeVolumes()

            audio.logs.forEach {
                log($0, color: .systemCyan)
            }

            statusLabel.text =
                interruption.isInterrupted
                    ? "INTERRUPTED"
                    : "READY"

            statusLabel.textColor =
                interruption.isInterrupted
                    ? .systemOrange
                    : .systemGreen

            playButton.setTitle(
                interruption.isInterrupted
                    ? "取消自動恢復"
                    : "▶ PLAY",
                for: .normal
            )

            playButton.isEnabled = true
            playButton.alpha = 1

            log(
                "六種音訊模式準備完成",
                color: .systemGreen
            )

        } catch {

            prepared = nil

            showError(
                error,
                buttonTitle: "↻ RETRY"
            )
        }
    }

    // MARK: - 26. 集中錯誤處理

    private func showError(
        _ error: Error,
        buttonTitle: String
    ) {

        statusLabel.text = "ERROR"
        statusLabel.textColor = .systemRed

        playButton.setTitle(
            buttonTitle,
            for: .normal
        )

        playButton.isEnabled = true
        playButton.alpha = 1

        log(
            error.localizedDescription,
            color: .systemRed
        )
    }

    // MARK: - 27. 六模式同步播放

    @objc func togglePlayback() {

        if interruption.isInterrupted {

            interruption.cancelResume()

            log(
                "已取消中斷後自動恢復播放",
                color: .systemOrange
            )

            return
        }

        if isPlaying {

            stopPlayback()

        } else if prepared == nil {

            prepareAudio()

        } else {

            startPlayback()
        }
    }

    func startPlayback() {

        guard visible,
              foregroundActive,
              !interruption.isInterrupted,
              let audio = prepared,
              !isPlaying else {
            return
        }

        do {

            try playback.start(
                audio,
                mode: selectedMode
            )

            isPlaying = true

            updateTubePower()

            playButton.setTitle(
                "■ STOP",
                for: .normal
            )

            statusLabel.text = "PLAYING"
            statusLabel.textColor = .systemGreen

            startMeterAnimation()

            log(
                "音樂開始播放",
                color: .systemGreen
            )

            log(
                "Mode: \(selectedMode.title)",
                color: gold
            )

            log(
                "Ice Blue VU Backlight: ON",
                color: .systemCyan
            )

        } catch {

            stopPlayback()

            showError(
                error,
                buttonTitle: "▶ PLAY"
            )
        }
    }

    // MARK: - 28. 停止播放及功率表熄燈

    func stopPlayback(
        releaseSession: Bool = true
    ) {

        let wasPlaying = isPlaying

        do {

            try playback.stop(
                releaseSession: releaseSession
            )

        } catch {

            log(
                error.localizedDescription,
                color: .systemRed
            )
        }

        isPlaying = false

        currentLeftRMS = 0
        currentRightRMS = 0

        displayLink?.invalidate()
        displayLink = nil

        updateTubePower()

        leftMeter.reset()
        rightMeter.reset()

        timeLabel.text = "00:00"

        thermalSystem.update(
            preampOn: false,
            powerOn: false,
            leftRMS: 0,
            rightRMS: 0,
            seconds: 0
        )

        renderThermalStatus()

        if prepared != nil {

            playButton.setTitle(
                "▶ PLAY",
                for: .normal
            )

            statusLabel.text = "STOPPED"
            statusLabel.textColor = .lightGray
        }

        if wasPlaying {

            log(
                "停止播放，進入降溫模式",
                color: .systemCyan
            )

            log(
                "Ice Blue VU Backlight: OFF",
                color: .lightGray
            )
        }
    }

    // MARK: - 29. 音訊中斷通知

    @objc func audioInterrupted(
        _ notification: Notification
    ) {

        guard let raw = notification.userInfo?[
            AVAudioSessionInterruptionTypeKey
        ] as? UInt,

        let type = AVAudioSession.InterruptionType(
            rawValue: raw
        ) else {

            return
        }

        let options = notification.userInfo?[
            AVAudioSessionInterruptionOptionKey
        ] as? UInt ?? 0

        DispatchQueue.main.async { [weak self] in

            self?.handleInterruption(
                type,
                options: options
            )
        }
    }

    // MARK: - 音訊中斷開始及恢復

    func handleInterruption(
        _ type: AVAudioSession.InterruptionType,
        options: UInt
    ) {

        switch type {

        case .began:

            interruption.begin(
                wasPlaying: isPlaying
            )

            stopPlayback(releaseSession: false)

            statusLabel.text = "INTERRUPTED"
            statusLabel.textColor = .systemOrange

            if prepared != nil {

                playButton.setTitle(
                    "取消自動恢復",
                    for: .normal
                )
            }

            log(
                "Audio Session 中斷",
                color: .systemOrange
            )

        case .ended:

            let shouldResume =
                AVAudioSession.InterruptionOptions(
                    rawValue: options
                ).contains(.shouldResume)

            let wasInterrupted =
                interruption.isInterrupted

            let resume = interruption.end(
                allowed: shouldResume,
                visible: visible && foregroundActive
            )

            guard wasInterrupted else {
                return
            }

            if prepared != nil {

                statusLabel.text = "STOPPED"
                statusLabel.textColor = .lightGray

                playButton.setTitle(
                    "▶ PLAY",
                    for: .normal
                )

            } else if preparing {

                statusLabel.text = "PROCESSING"
                statusLabel.textColor = .systemPurple
            }

            if resume {
                startPlayback()
            }

        @unknown default:

            interruption.cancelResume()
        }
    }

    // MARK: - 30. App 前景與背景管理

    @objc func appBackground() {

        foregroundActive = false

        backgroundAt = CACurrentMediaTime()

        interruption.cancelResume()

        stopPlayback()

        thermalTimer?.invalidate()
        thermalTimer = nil
    }

    @objc func appForeground() {

        if let start = backgroundAt {

            thermalSystem.update(
                preampOn: false,
                powerOn: false,
                leftRMS: 0,
                rightRMS: 0,
                seconds: max(
                    0,
                    CACurrentMediaTime() - start
                )
            )

            backgroundAt = nil
        }

        if visible {
            startThermalManagement()
        }
    }

    @objc func appActivated() {
        foregroundActive = true
    }

    // MARK: - 31. 音響模式切換

    @objc func modeChanged() {

        guard let mode = AudioMode(
            rawValue: modeSelector.selectedSegmentIndex
        ) else {
            return
        }

        selectedMode = mode

        modeLabel.text = mode.title

        currentLeftRMS = 0
        currentRightRMS = 0

        updateModeVolumes()
        updateTubePower()

        log(
            "Mode → \(mode.title)",
            color: gold
        )
    }

    private func updateModeVolumes() {
        playback.select(selectedMode)
    }

    // MARK: - 真空管及冰藍色功率表同步控制

    private func updateTubePower() {

        tubes.forEach {
            $0.setPowered(
                isPlaying && selectedMode.usesPreamp
            )
        }

        leftMeter.setPowered(isPlaying)
        rightMeter.setPowered(isPlaying)
    }

    // MARK: - 32. 即時音量控制

    @objc func volumeChanged() {

        let volume = volumeSlider.value

        playback.setVolume(volume)

        let number = Int(
            (volume * 100).rounded()
        )

        volumeLabel.text = String(
            format: "VOLUME %02d",
            number
        )

        volumeSlider.accessibilityValue = "\(number)%"
    }

    // MARK: - 33. 動態指針更新計時器

    private func startMeterAnimation() {

        displayLink?.invalidate()

        let target = MeterDisplayTarget(owner: self)

        let link = CADisplayLink(
            target: target,
            selector: #selector(MeterDisplayTarget.tick)
        )

        link.preferredFramesPerSecond = 30

        link.add(
            to: .main,
            forMode: .common
        )

        displayLink = link
    }

    // MARK: - 34. 真實音訊樣本驅動冰藍色指針

    func updateMeters() {

        guard isPlaying,
              let prepared = prepared,
              players.indices.contains(selectedMode.rawValue),
              prepared.buffers.indices.contains(selectedMode.rawValue)
        else {
            return
        }

        let index = selectedMode.rawValue
        let player = players[index]
        let buffer = prepared.buffers[index]

        guard let nodeTime = player.lastRenderTime,

              let playerTime = player.playerTime(
                forNodeTime: nodeTime
              ),

              let sample = MeterSampleReader.read(
                buffer: buffer,
                sampleTime: playerTime.sampleTime
              ) else {

            return
        }

        let volume = volumeSlider.value

        let leftRMS = sample.left * volume
        let rightRMS = sample.right * volume

        currentLeftRMS =
            0.9 * currentLeftRMS + 0.1 * leftRMS

        currentRightRMS =
            0.9 * currentRightRMS + 0.1 * rightRMS

        leftMeter.setLevel(
            AudioLoadAnalyzer.meterLevel(rms: leftRMS)
        )

        rightMeter.setLevel(
            AudioLoadAnalyzer.meterLevel(rms: rightRMS)
        )

        timeLabel.text = String(
            format: "%02d:%02d",
            sample.seconds / 60,
            sample.seconds % 60
        )
    }

    // MARK: - 35. AI 智慧熱管理計時器

    private func startThermalManagement() {

        thermalTimer?.invalidate()

        lastThermalTick = CACurrentMediaTime()

        let timer = Timer(
            timeInterval: 1,
            repeats: true
        ) { [weak self] _ in

            self?.updateThermalManagement()
        }

        RunLoop.main.add(
            timer,
            forMode: .common
        )

        thermalTimer = timer

        renderThermalStatus()

        log(
            "AI Thermal Engine Ready",
            color: .systemGreen
        )
    }

    // MARK: - 36. 即時溫度預測及智慧散熱

    func updateThermalManagement() {

        let now = CACurrentMediaTime()

        let seconds = min(
            max(now - lastThermalTick, 0),
            5
        )

        lastThermalTick = now

        thermalSystem.update(
            preampOn: isPlaying && selectedMode.usesPreamp,
            powerOn: isPlaying && selectedMode.usesPowerAmp,
            leftRMS: isPlaying ? currentLeftRMS : 0,
            rightRMS: isPlaying ? currentRightRMS : 0,
            seconds: seconds
        )

        renderThermalStatus()

        let warning = thermalSystem.hasWarning

        if warning != previousThermalWarning {

            log(
                warning
                    ? "模擬熱管理：溫度警示"
                    : "模擬熱管理：溫度恢復正常",
                color: warning
                    ? .systemOrange
                    : .systemGreen
            )

            previousThermalWarning = warning
        }
    }

    // MARK: - 37. AI 熱管理資訊顯示

    func renderThermalStatus() {

        let pre = thermalSystem.preamplifier
        let left = thermalSystem.leftPower
        let right = thermalSystem.rightPower

        let engineStatus: String

        if thermalSystem.isAIActive {

            engineStatus = "AI 推論 / AUTO"

        } else if thermalSystem.isPowered {

            engineStatus = "物理模型 / AUTO"

        } else {

            engineStatus = "物理降溫 / STANDBY"
        }

        let systemStatus =
            thermalSystem.hasWarning
                ? "WARNING"
                : "NORMAL"

        thermalReadout.text = String(
            format: """
            REF 20        %.2f°C
            5分鐘預測     %.2f°C
            虛擬散熱      %.0f%%
            BOULDER LEFT  %.2f°C
            5分鐘預測     %.2f°C
            虛擬散熱      %.0f%%
            BOULDER RIGHT %.2f°C
            5分鐘預測     %.2f°C
            虛擬散熱      %.0f%%
            Ambient       %.1f°C
            %@
            Status: %@
            """,
            pre.temperature,
            pre.predictedTemperature,
            pre.cooling * 100,
            left.temperature,
            left.predictedTemperature,
            left.cooling * 100,
            right.temperature,
            right.predictedTemperature,
            right.cooling * 100,
            thermalSystem.ambientTemperature,
            engineStatus,
            systemStatus
        )

        thermalReadout.accessibilityLabel =
            thermalReadout.text

        thermalReadout.textColor =
            thermalSystem.hasWarning
                ? .systemOrange
                : .systemGreen
    }

    // MARK: - 38. 彩色 Console 執行紀錄

    func log(
        _ message: String,
        color: UIColor
    ) {

        let line = "[V6.3] \(message)"

        if color == .systemRed {

            logger.error(
                "\(line, privacy: .public)"
            )

        } else {

            logger.notice(
                "\(line, privacy: .public)"
            )
        }

        let attributes: [NSAttributedString.Key: Any] = [

            .foregroundColor: color,

            .font: UIFont.monospacedSystemFont(
                ofSize: 11,
                weight: .regular
            )
        ]

        let attributed = NSAttributedString(
            string: line + "\n",
            attributes: attributes
        )

        console.textStorage.append(attributed)

        // MARK: - Console 記憶體容量保護

        if console.textStorage.length > 30000 {

            let removeCount =
                console.textStorage.length - 25000

            let text =
                console.textStorage.string as NSString

            let range =
                text.rangeOfComposedCharacterSequences(
                    for: NSRange(
                        location: 0,
                        length: removeCount
                    )
                )

            console.textStorage.deleteCharacters(
                in: range
            )
        }

        console.scrollRangeToVisible(
            NSRange(
                location: console.textStorage.length,
                length: 0
            )
        )
    }

    // MARK: - 清除 Console

    @objc func clearConsole() {
        console.text = ""
    }
}
