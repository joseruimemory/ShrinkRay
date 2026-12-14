import XCTest
import AVFoundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import ShrinkRay

final class ShrinkRayTests: XCTestCase {
    private func createSyntheticImage(width: Int, height: Int, includeGPS: Bool) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ShrinkRayTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("sample_\(width)x\(height).png")

        let cs = CGColorSpace(name: CGColorSpace.displayP3)!
        let ctx = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0, space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        // Desenhar gradiente colorido para gerar ficheiro realista com detalhe
        let grad = CGGradient(
            colorsSpace: cs,
            colors: [
                CGColor(colorSpace: cs, components: [0.85, 0.25, 0.20, 1])!,
                CGColor(colorSpace: cs, components: [0.20, 0.55, 0.78, 1])!
            ] as CFArray,
            locations: [0, 1]
        )!
        ctx.drawLinearGradient(grad, start: .zero, end: CGPoint(x: width, y: height), options: [])
        let cg = ctx.makeImage()!

        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        var props: [CFString: Any] = [:]
        if includeGPS {
            props[kCGImagePropertyGPSDictionary] = [
                kCGImagePropertyGPSLatitude: 41.1579,
                kCGImagePropertyGPSLongitude: 8.6291,
                kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitudeRef: "W"
            ]
        }
        CGImageDestinationAddImage(dest, cg, props as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return url
    }

    func testPowerLevelsScaleAndStripGPS() throws {
        let src = try createSyntheticImage(width: 3000, height: 2000, includeGPS: true)
        let outDir = src.deletingLastPathComponent().appendingPathComponent("out")

        let micro = try ShrinkEngine.shrink(sourceURL: src, power: .micro, stripMetadata: true, outputDirectory: outDir)
        XCTAssertEqual(max(micro.outputWidth, micro.outputHeight), 1280)
        XCTAssertGreaterThan(micro.outputSizeBytes, 5_000)

        let nano = try ShrinkEngine.shrink(sourceURL: src, power: .nano, stripMetadata: true, outputDirectory: outDir)
        XCTAssertEqual(max(nano.outputWidth, nano.outputHeight), 960)
        XCTAssertGreaterThan(nano.outputSizeBytes, 3_000)
        XCTAssertLessThan(nano.outputSizeBytes, micro.outputSizeBytes)

        let macro = try ShrinkEngine.shrink(sourceURL: src, power: .macro, stripMetadata: true, outputDirectory: outDir)
        XCTAssertEqual(max(macro.outputWidth, macro.outputHeight), 1920)
        XCTAssertGreaterThan(macro.outputSizeBytes, micro.outputSizeBytes)

        // Verificar que o JPEG descodifica de verdade e que o GPS foi removido
        let outSrc = CGImageSourceCreateWithURL(micro.outputURL as CFURL, nil)!
        let decoded = CGImageSourceCreateImageAtIndex(outSrc, 0, nil)
        XCTAssertNotNil(decoded)
        XCTAssertEqual(decoded?.width, 1280)
        let outProps = CGImageSourceCopyPropertiesAtIndex(outSrc, 0, nil) as? [CFString: Any]
        XCTAssertNil(outProps?[kCGImagePropertyGPSDictionary])
    }

    func testNeverUpscalesSmallImages() throws {
        let small = try createSyntheticImage(width: 400, height: 300, includeGPS: false)
        let outDir = small.deletingLastPathComponent().appendingPathComponent("out")
        let res = try ShrinkEngine.shrink(sourceURL: small, power: .macro, stripMetadata: true, outputDirectory: outDir)
        XCTAssertEqual(res.outputWidth, 400)
        XCTAssertEqual(res.outputHeight, 300)
    }

    func testAlreadyLightJPEGKeptWithoutBloat() throws {
        // Criar JPEG pequeno já fortemente comprimido (qualidade 0.35) sem GPS
        let srcPNG = try createSyntheticImage(width: 640, height: 480, includeGPS: false)
        let dir = srcPNG.deletingLastPathComponent()
        let tinyJPG = dir.appendingPathComponent("already_tiny.jpg")
        let imgSrc = CGImageSourceCreateWithURL(srcPNG as CFURL, nil)!
        let cg = CGImageSourceCreateImageAtIndex(imgSrc, 0, nil)!
        let dest = CGImageDestinationCreateWithURL(tinyJPG as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: 0.35] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))

        let origSize = Int64((try tinyJPG.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        let res = try ShrinkEngine.shrink(
            sourceURL: tinyJPG,
            power: .macro,
            stripMetadata: true,
            outputDirectory: dir,
            nameSuffix: "_macro",
            skipCopyWhenKeptOriginal: true
        )
        XCTAssertTrue(res.keptOriginal)
        XCTAssertEqual(res.outputSizeBytes, origSize)
        XCTAssertEqual(res.outputURL, tinyJPG)
    }

    func testRaySoundSynthSignatures() {
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        let buffers: [AVAudioPCMBuffer] = [
            RaySoundEngine.makeArmBuffer(format: format),
            RaySoundEngine.makeHolsterBuffer(format: format),
            RaySoundEngine.makePowerClickBuffer(power: .nano, format: format),
            RaySoundEngine.makeZapBuffer(power: .nano, format: format),
            RaySoundEngine.makeZapBuffer(power: .micro, format: format),
            RaySoundEngine.makeZapBuffer(power: .macro, format: format),
            RaySoundEngine.makeMissBuffer(format: format)
        ]
        for buf in buffers {
            XCTAssertGreaterThan(buf.frameLength, 1000)
            let samples = Array(UnsafeBufferPointer(start: buf.floatChannelData![0], count: Int(buf.frameLength)))
            let peak = samples.map { abs($0) }.max() ?? 0
            XCTAssertGreaterThan(peak, 0.05)
            XCTAssertLessThanOrEqual(peak, 1.0)
        }
    }
}
