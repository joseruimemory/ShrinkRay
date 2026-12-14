import Foundation
import AVFoundation

/// Motor sonoro partilhado da família Pistola de Raios (Shrink Ray & AutoMatte).
/// Sintetizador analógico polifónico em tempo real (`AVAudioEngine`, zero ficheiros externos):
/// - `playArm()`       — carregamento de condensador + clique mecânico ao pegar na pistola
/// - `playHolster()`   — descarga suave descendente + clique ao pousar a pistola
/// - `playPowerClick()`— estalido de seletor rotativo calibrado para Nano / Micro / Macro
/// - `playZap(power:)` — clássico raio *Flash Gordon* (0.68s, warble FM dramático ±34%, zumbido saturado, faíscas Tesla e implosão)
/// - `playMiss()`      — descarga seca de tiro falhado (sem sons genéricos do macOS)
/// - `playTargetLock()`— blip ótico duplo de alvo na mira
/// - `playComplete()`  — acorde harmónico discreto ao terminar um lote
@MainActor
final class RaySoundEngine {
    static let shared = RaySoundEngine()

    private let engine = AVAudioEngine()
    private var players: [AVAudioPlayerNode] = []
    private var nextPlayerIndex = 0
    private let format: AVAudioFormat
    private var isSetup = false
    private var bufferCache: [String: AVAudioPCMBuffer] = [:]

    var isMuted: Bool = false

    private init() {
        self.format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
    }

    private func ensureStarted() {
        if !isSetup {
            // 4 canais em round-robin permitem rajadas rápidas no Desktop sem cortar a cauda do tiro anterior
            for _ in 0..<4 {
                let p = AVAudioPlayerNode()
                engine.attach(p)
                engine.connect(p, to: engine.mainMixerNode, format: format)
                players.append(p)
            }
            engine.mainMixerNode.outputVolume = 0.88
            isSetup = true
        }
        if !engine.isRunning {
            try? engine.start()
        }
        for p in players where !p.isPlaying {
            p.play()
        }
    }

    private func playCached(_ key: String, build: () -> AVAudioPCMBuffer) {
        guard !isMuted else { return }
        ensureStarted()
        let buffer = bufferCache[key] ?? {
            let b = build()
            bufferCache[key] = b
            return b
        }()
        let player = players[nextPlayerIndex]
        nextPlayerIndex = (nextPlayerIndex + 1) % players.count
        player.scheduleBuffer(buffer, at: nil, options: .interrupts, completionHandler: nil)
    }

    // MARK: - 5 Assinaturas da Pistola de Raios

    func playArm() {
        playCached("arm") { Self.makeArmBuffer(format: self.format) }
    }

    func playHolster() {
        playCached("holster") { Self.makeHolsterBuffer(format: self.format) }
    }

    func playPowerClick(power: ShrinkPower) {
        playCached("click-\(power.rawValue)") { Self.makePowerClickBuffer(power: power, format: self.format) }
    }

    func playZap(power: ShrinkPower) {
        playCached("zap-\(power.rawValue)") { Self.makeZapBuffer(power: power, format: self.format) }
    }

    func playMiss() {
        playCached("miss") { Self.makeMissBuffer(format: self.format) }
    }

    func playTargetLock() {
        playCached("lock") { Self.makeTargetLockBuffer(format: self.format) }
    }

    func playComplete() {
        playCached("complete") { Self.makeCompleteBuffer(format: self.format) }
    }

    // MARK: - Síntese Pura (também testável em unit tests)

    nonisolated static func makeArmBuffer(format: AVAudioFormat) -> AVAudioPCMBuffer {
        let sr = format.sampleRate
        let duration = 0.28
        let count = AVAudioFrameCount(sr * duration)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)!
        buffer.frameLength = count
        guard let ch = buffer.floatChannelData?[0] else { return buffer }

        var phase = 0.0
        var seed: UInt32 = 0x1357_9BDF
        for i in 0..<Int(count) {
            let t = Double(i) / sr
            let p = t / duration
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let noise = (Double(seed >> 8) / Double(1 << 23) - 1.0)
            let click = noise * exp(-t * 360.0) * 0.45

            // Condensador sci-fi a carregar com ligeiro vibrato
            let freq = (320.0 + 1_380.0 * pow(p, 1.25)) * (1.0 + 0.07 * sin(2 * .pi * 32.0 * t))
            phase += 2 * .pi * freq / sr
            let tone = tanh(2.2 * sin(phase)) / tanh(2.2)
            let env = min(1.0, t / 0.01) * pow(max(0.0, 1.0 - p), 0.55)
            ch[i] = Float(max(-0.98, min(0.98, tone * env * 0.48 + click)))
        }
        return buffer
    }

    nonisolated static func makeHolsterBuffer(format: AVAudioFormat) -> AVAudioPCMBuffer {
        let sr = format.sampleRate
        let duration = 0.20
        let count = AVAudioFrameCount(sr * duration)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)!
        buffer.frameLength = count
        guard let ch = buffer.floatChannelData?[0] else { return buffer }

        var phase = 0.0
        var seed: UInt32 = 0x2468_ACE1
        for i in 0..<Int(count) {
            let t = Double(i) / sr
            let p = t / duration
            let freq = 1_240.0 * pow(210.0 / 1_240.0, pow(p, 0.85))
            phase += 2 * .pi * freq / sr
            let env = min(1.0, t / 0.004) * exp(-t * 15.0)
            let clickT = abs(t - 0.13)
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let noise = (Double(seed >> 8) / Double(1 << 23) - 1.0)
            let latch = clickT < 0.009 ? noise * exp(-clickT * 340.0) * 0.34 : 0.0
            ch[i] = Float(max(-0.98, min(0.98, sin(phase) * env * 0.40 + latch)))
        }
        return buffer
    }

    nonisolated static func makePowerClickBuffer(power: ShrinkPower, format: AVAudioFormat) -> AVAudioPCMBuffer {
        let sr = format.sampleRate
        let duration = 0.06
        let count = AVAudioFrameCount(sr * duration)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)!
        buffer.frameLength = count
        guard let ch = buffer.floatChannelData?[0] else { return buffer }

        let freq = 700.0 * power.sonicPitchMultiplier
        var seed: UInt32 = 0x9E37_79B9
        for i in 0..<Int(count) {
            let t = Double(i) / sr
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let noise = (Double(seed >> 8) / Double(1 << 23) - 1.0)
            let detent = noise * exp(-t * 480.0) * 0.42
            let ping = (sin(2 * .pi * freq * t) + 0.35 * sin(2 * .pi * freq * 2.0 * t)) * exp(-t * 78.0) * 0.36
            ch[i] = Float(max(-0.98, min(0.98, detent + ping)))
        }
        return buffer
    }

    /// Raio *Flash Gordon* (modelo físico 05 — mola dispersiva de aço seca):
    /// pulso laser agudo a atravessar 40 filtros all-pass dispersivos + cauda curta e seca (sem excesso de molas).
    nonisolated static func makeZapBuffer(power: ShrinkPower, format: AVAudioFormat) -> AVAudioPCMBuffer {
        let sr = format.sampleRate
        let duration = 0.44
        let count = Int(sr * duration)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
        buffer.frameLength = AVAudioFrameCount(count)
        guard let ch = buffer.floatChannelData?[0] else { return buffer }

        let mult = power.sonicPitchMultiplier

        // 1. Excitação inicial curta: estalo + pluck laser rápido (2300 Hz -> 380 Hz em 80 ms)
        var exc = [Double](repeating: 0.0, count: count)
        let excLen = min(count, Int(0.085 * sr))
        var ph = 0.0
        var seed: UInt32 = 0x51A3_7C11
        for k in 0..<excLen {
            let t = Double(k) / sr
            let f = (380.0 + 1_950.0 * exp(-t * 48.0)) * mult
            ph += 2.0 * .pi * f / sr
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let click = (Double(seed >> 8) / Double(1 << 23) - 1.0) * exp(-t * 320.0) * 0.90
            let pluck = sin(ph) * exp(-t * 28.0) * 0.85
            exc[k] = click + pluck
        }

        // 2. Cadeia dispersiva de mola de aço (40 estágios all-pass: agudos chegam primeiro -> "PEW!", médios atrás -> "BWOING!")
        var dispersed = exc
        let coeff = 0.79
        for _ in 0..<40 {
            var x1 = 0.0
            var y1 = 0.0
            for i in 0..<count {
                let x = dispersed[i]
                let y = coeff * x + x1 - coeff * y1
                x1 = x
                y1 = y
                dispersed[i] = y
            }
        }

        // 3. Mistura seca e apertada: apenas 1 eco muito subtil (0.18) e decaimento limpo no fim
        let d1 = Int(0.112 * sr)
        var out = [Double](repeating: 0.0, count: count)
        var lp = 0.0
        for i in 0..<count {
            let t = Double(i) / sr
            var v = dispersed[i] * 0.94 + exc[i] * 0.24
            if i >= d1 {
                v += out[i - d1] * 0.18
            }
            // Leve corte vintage de banda ótica + saturação limpa
            lp = lp + 0.42 * (v - lp)
            let raw = tanh(lp * 1.38)
            // Envelope seco: mantém o "PEW-BWOING!" intacto nos primeiros 220 ms e fecha seco até aos 440 ms
            let tailDecay = t > 0.18 ? exp(-(t - 0.18) * 11.5) : 1.0
            let endFade = min(1.0, (duration - t) / 0.045)
            out[i] = raw * tailDecay * endFade
            ch[i] = Float(max(-0.96, min(0.96, out[i] * 0.92)))
        }
        return buffer
    }

    nonisolated static func makeMissBuffer(format: AVAudioFormat) -> AVAudioPCMBuffer {
        let sr = format.sampleRate
        let duration = 0.22
        let count = AVAudioFrameCount(sr * duration)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)!
        buffer.frameLength = count
        guard let ch = buffer.floatChannelData?[0] else { return buffer }

        var phase = 0.0
        var seed: UInt32 = 0x51A3_7C11
        for i in 0..<Int(count) {
            let t = Double(i) / sr
            let freq = 270.0 * exp(-4.8 * t) + 92.0
            phase += 2 * .pi * freq / sr
            let pulseA = exp(-t * 36.0) * min(1.0, t / 0.003)
            let t2 = max(0.0, t - 0.085)
            let pulseB = t >= 0.085 ? exp(-t2 * 32.0) * min(1.0, t2 / 0.003) * 0.78 : 0.0
            let env = pulseA + pulseB
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let grit = (Double(seed >> 8) / Double(1 << 23) - 1.0) * 0.24
            let body = tanh(2.8 * sin(phase)) / tanh(2.8)
            ch[i] = Float(max(-0.98, min(0.98, (body * 0.78 + grit) * env * 0.56)))
        }
        return buffer
    }

    nonisolated static func makeTargetLockBuffer(format: AVAudioFormat) -> AVAudioPCMBuffer {
        let sr = format.sampleRate
        let duration = 0.095
        let count = AVAudioFrameCount(sr * duration)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)!
        buffer.frameLength = count
        guard let ch = buffer.floatChannelData?[0] else { return buffer }

        for i in 0..<Int(count) {
            let t = Double(i) / sr
            let f = t < 0.045 ? 880.0 : 1_320.0
            let localT = t < 0.045 ? t : (t - 0.045)
            let env = exp(-localT * 42.0) * min(1.0, localT / 0.004)
            ch[i] = Float(sin(2 * .pi * f * t) * env * 0.28)
        }
        return buffer
    }

    nonisolated static func makeCompleteBuffer(format: AVAudioFormat) -> AVAudioPCMBuffer {
        let sr = format.sampleRate
        let duration = 0.24
        let count = AVAudioFrameCount(sr * duration)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)!
        buffer.frameLength = count
        guard let ch = buffer.floatChannelData?[0] else { return buffer }

        for i in 0..<Int(count) {
            let t = Double(i) / sr
            let f1 = 1_046.5 // C6
            let f2 = 1_568.0 // G6
            let env1 = exp(-t * 14.0) * min(1.0, t / 0.005)
            let t2 = max(0.0, t - 0.065)
            let env2 = t >= 0.065 ? (exp(-t2 * 13.0) * min(1.0, t2 / 0.005)) : 0.0
            let s = sin(2 * .pi * f1 * t) * env1 * 0.24 + sin(2 * .pi * f2 * t2) * env2 * 0.26
            ch[i] = Float(s)
        }
        return buffer
    }
}
