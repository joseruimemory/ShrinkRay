import Foundation
import AppKit

enum ShrinkItemStatus: Equatable {
    case armed
    case zapping
    case shrunk
    case failed(String)
}

struct ShrinkItem: Identifiable {
    let id = UUID()
    let sourceURL: URL
    let fileName: String
    let originalBytes: Int64
    let originalWidth: Int
    let originalHeight: Int
    var previewImage: NSImage?

    var status: ShrinkItemStatus = .armed
    var outputURL: URL?
    var outputBytes: Int64?
    var outputWidth: Int?
    var outputHeight: Int?
    var zappedPower: ShrinkPower?
    var keptOriginal: Bool = false

    func isAlreadySmall(for power: ShrinkPower) -> Bool {
        let longest = max(originalWidth, originalHeight)
        return longest > 0 && longest <= power.maxDimension && originalBytes > 0 && originalBytes <= 350_000
    }

    var savedBytes: Int64 {
        guard let out = outputBytes else { return 0 }
        return max(0, originalBytes - out)
    }

    var reductionPercent: Int? {
        guard let out = outputBytes, originalBytes > 0 else { return nil }
        let pct = (1.0 - Double(out) / Double(originalBytes)) * 100.0
        return max(0, min(99, Int(pct.rounded())))
    }
}
