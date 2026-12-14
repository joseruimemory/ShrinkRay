import Foundation

/// Os três níveis de potência do Shrink Ray (traduzidos para sci-fi, sem ambiguidade de escala).
enum ShrinkPower: String, CaseIterable, Identifiable, Sendable {
    case nano
    case micro
    case macro

    var id: String { rawValue }

    var title: String {
        switch self {
        case .nano:  "Nano"
        case .micro: "Micro"
        case .macro: "Macro"
        }
    }

    var pixelLabel: String {
        "\(maxDimension) px"
    }

    var roleLabel: String {
        switch self {
        case .nano:  "Ultra-leve"
        case .micro: "Email"
        case .macro: "HD"
        }
    }

    /// Lado maior máximo em pixeis (nunca amplia imagens já mais pequenas).
    var maxDimension: Int {
        switch self {
        case .nano:  960
        case .micro: 1280
        case .macro: 1920
        }
    }

    /// Qualidade JPEG calibrada para nitidez fotográfica com peso mínimo.
    var jpegQuality: Double {
        switch self {
        case .nano:  0.74
        case .micro: 0.80
        case .macro: 0.84
        }
    }

    /// Factor de frequência do som sintetizado do raio (Nano = mais agudo/intenso, Macro = mais grave/suave).
    var sonicPitchMultiplier: Double {
        switch self {
        case .nano:  1.26
        case .micro: 1.00
        case .macro: 0.80
        }
    }

    /// Estimativa rápida de compressão antes do disparo (para pré-visualização na câmara).
    var estimatedByteRatio: Double {
        switch self {
        case .nano:  0.030
        case .micro: 0.048
        case .macro: 0.088
        }
    }
}
