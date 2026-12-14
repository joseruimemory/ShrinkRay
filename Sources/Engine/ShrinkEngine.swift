import Foundation
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
import AppKit

/// Resultado imutável de um disparo de encolhimento sobre uma imagem.
struct ShrinkResult: Sendable {
    let outputURL: URL
    let outputSizeBytes: Int64
    let outputWidth: Int
    let outputHeight: Int
    /// `true` quando a foto já era JPEG leve dentro do limite e recodificar não pouparia bytes.
    let keptOriginal: Bool
}

enum ShrinkError: LocalizedError {
    case unreadableImage(String)
    case destinationFailed(String)
    case encodeFailed(String)

    var errorDescription: String? {
        switch self {
        case .unreadableImage(let name): "Não foi possível ler «\(name)»."
        case .destinationFailed(let name): "Não foi possível criar o ficheiro de saída para «\(name)»."
        case .encodeFailed(let name): "Falhou a compressão JPEG de «\(name)»."
        }
    }
}

/// Motor nativo `ImageIO` + `CoreGraphics` de encolhimento:
/// - Lê HEIC, ProRAW/RAW, PNG, JPEG, TIFF, WebP, GIF, BMP.
/// - Respeita orientação EXIF e nunca amplia fotos já mais pequenas que o limite.
/// - Nunca produz um ficheiro maior que o original quando já é JPEG otimizado sem GPS a limpar.
/// - Converte Display P3 -> sRGB para fidelidade universal em Proton Mail / Windows / Web.
/// - Limpa GPS e metadados privados por padrão (com opção de preservar EXIF de câmara).
enum ShrinkEngine {
    static func inspectImage(at url: URL) -> (width: Int, height: Int, bytes: Int64, preview: NSImage?) {
        let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return (0, 0, bytes, nil)
        }
        var width = 0
        var height = 0
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            let rawW = (props[kCGImagePropertyPixelWidth] as? Int) ?? 0
            let rawH = (props[kCGImagePropertyPixelHeight] as? Int) ?? 0
            let orient = (props[kCGImagePropertyOrientation] as? Int) ?? 1
            if (5...8).contains(orient) {
                width = rawH
                height = rawW
            } else {
                width = rawW
                height = rawH
            }
        }
        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 160,
            kCGImageSourceShouldCacheImmediately: true
        ]
        let preview: NSImage?
        if let cgThumb = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary) {
            preview = NSImage(cgImage: cgThumb, size: NSSize(width: cgThumb.width, height: cgThumb.height))
        } else {
            preview = nil
        }
        return (width, height, bytes, preview)
    }

    /// Encolhe uma imagem para JPEG sRGB optimizado dentro da pasta `outputDirectory`.
    /// Se `nameSuffix` for indicado (ex.: `"_micro"`), o ficheiro resultante usa esse sufixo ao lado do original.
    static func shrink(
        sourceURL: URL,
        power: ShrinkPower,
        stripMetadata: Bool,
        outputDirectory: URL,
        nameSuffix: String? = nil,
        skipCopyWhenKeptOriginal: Bool = false
    ) throws -> ShrinkResult {
        guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil) else {
            throw ShrinkError.unreadableImage(sourceURL.lastPathComponent)
        }

        let info = inspectImage(at: sourceURL)
        let originalLongest = max(info.width, info.height)
        let targetMaxPixel = originalLongest > 0 ? min(originalLongest, power.maxDimension) : power.maxDimension

        let sourceType = CGImageSourceGetType(source) as String?
        let isAlreadyJPEG = (sourceType == UTType.jpeg.identifier)
        let originalProps = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let hasGPS = originalProps?[kCGImagePropertyGPSDictionary] != nil
        let orientation = (originalProps?[kCGImagePropertyOrientation] as? Int) ?? 1

        let decodeOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: targetMaxPixel,
            kCGImageSourceShouldCacheImmediately: true
        ]

        guard let resizedCG = CGImageSourceCreateThumbnailAtIndex(source, 0, decodeOptions as CFDictionary) else {
            throw ShrinkError.unreadableImage(sourceURL.lastPathComponent)
        }

        // Converter para sRGB (evita fotos deslavadas ou escuras em Proton Mail / Windows)
        let srgbImage = convertToSRGB(resizedCG) ?? resizedCG

        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        let baseName = sourceURL.deletingPathExtension().lastPathComponent + (nameSuffix ?? "")
        let destURL = uniqueJPEGURL(baseName: baseName, in: outputDirectory)

        guard let dest = CGImageDestinationCreateWithURL(
            destURL as CFURL,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            throw ShrinkError.destinationFailed(sourceURL.lastPathComponent)
        }

        var encodeProps: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: power.jpegQuality
        ]

        // Como `srgbImage` foi desenhada de raiz num CGContext sRGB novo, já nasce
        // 100% livre de GPS, EXIF, IPTC e MakerApple quando `stripMetadata == true`.
        if !stripMetadata, let originalProps {
            for (k, v) in originalProps where k != kCGImagePropertyOrientation
                && k != kCGImagePropertyPixelWidth
                && k != kCGImagePropertyPixelHeight
                && k != kCGImagePropertyColorModel
                && k != kCGImagePropertyProfileName {
                encodeProps[k] = v
            }
        }

        CGImageDestinationAddImage(dest, srgbImage, encodeProps as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw ShrinkError.encodeFailed(sourceURL.lastPathComponent)
        }

        let outBytes = (try? destURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0

        // Proteção anti-inchaço: se já era um JPEG dentro do limite, sem GPS por limpar e sem rotação pendente,
        // e a recodificação não reduziu o peso, mantemos os bytes originais em vez de inchar o ficheiro.
        let needsStrip = stripMetadata && hasGPS
        let noResizeNeeded = originalLongest > 0 && originalLongest <= power.maxDimension
        if isAlreadyJPEG && noResizeNeeded && !needsStrip && orientation == 1 && info.bytes > 0 && outBytes >= info.bytes {
            try? FileManager.default.removeItem(at: destURL)
            if skipCopyWhenKeptOriginal {
                return ShrinkResult(
                    outputURL: sourceURL,
                    outputSizeBytes: info.bytes,
                    outputWidth: info.width,
                    outputHeight: info.height,
                    keptOriginal: true
                )
            } else {
                try? FileManager.default.copyItem(at: sourceURL, to: destURL)
                return ShrinkResult(
                    outputURL: destURL,
                    outputSizeBytes: info.bytes,
                    outputWidth: info.width,
                    outputHeight: info.height,
                    keptOriginal: true
                )
            }
        }

        return ShrinkResult(
            outputURL: destURL,
            outputSizeBytes: outBytes,
            outputWidth: srgbImage.width,
            outputHeight: srgbImage.height,
            keptOriginal: false
        )
    }

    private static func convertToSRGB(_ image: CGImage) -> CGImage? {
        guard let srgb = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let width = image.width
        let height = image.height
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: srgb,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        // Fundo branco limpo para PNGs com transparência convertidos para JPEG
        ctx.setFillColor(CGColor(colorSpace: srgb, components: [1, 1, 1, 1])!)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
    }

    private static func uniqueJPEGURL(baseName: String, in directory: URL) -> URL {
        let fm = FileManager.default
        var candidate = directory.appendingPathComponent("\(baseName).jpg")
        var idx = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(baseName)-\(idx).jpg")
            idx += 1
        }
        return candidate
    }
}
