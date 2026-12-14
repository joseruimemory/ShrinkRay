import Foundation
import SwiftUI
import AppKit
import UniformTypeIdentifiers

@Observable
@MainActor
final class ShrinkRayViewModel {
    var items: [ShrinkItem] = []
    var selectedPower: ShrinkPower = .micro {
        didSet {
            UserDefaults.standard.set(selectedPower.rawValue, forKey: "sr.power")
            if oldValue != selectedPower {
                RaySoundEngine.shared.playPowerClick(power: selectedPower)
                // Se já havia fotos encolhidas com outra potência, permite re-disparar
                for i in items.indices where items[i].status == .shrunk && items[i].zappedPower != selectedPower {
                    items[i].status = .armed
                }
            }
        }
    }
    var stripMetadata: Bool = true {
        didSet { UserDefaults.standard.set(stripMetadata, forKey: "sr.stripMetadata") }
    }
    var autoZap: Bool = false {
        didSet { UserDefaults.standard.set(autoZap, forKey: "sr.autoZap") }
    }
    var customSizeEnabled: Bool = false {
        didSet {
            UserDefaults.standard.set(customSizeEnabled, forKey: "sr.customEnabled")
            rearmShrunkItems()
        }
    }
    var customWidth: Int? = 1760 {
        didSet {
            UserDefaults.standard.set(customWidth ?? 0, forKey: "sr.customW")
            if customSizeEnabled { rearmShrunkItems() }
        }
    }
    var customHeight: Int? = 780 {
        didSet {
            UserDefaults.standard.set(customHeight ?? 0, forKey: "sr.customH")
            if customSizeEnabled { rearmShrunkItems() }
        }
    }
    var customPreserveAspect: Bool = true {
        didSet {
            UserDefaults.standard.set(customPreserveAspect, forKey: "sr.customPreserveAspect")
            if customSizeEnabled { rearmShrunkItems() }
        }
    }
    var showingCustomSheet: Bool = false

    var activeCustomSize: ShrinkCustomSize? {
        guard customSizeEnabled else { return nil }
        let s = ShrinkCustomSize(width: customWidth, height: customHeight, preserveAspect: customPreserveAspect)
        return s.isValid ? s : nil
    }

    private func rearmShrunkItems() {
        for i in items.indices where items[i].status == .shrunk {
            items[i].status = .armed
        }
    }

    func applyCustomSize(width: Int?, height: Int?, preserveAspect: Bool) {
        let cleanW = width.flatMap { $0 > 0 ? max(16, min(16_384, $0)) : nil }
        let cleanH = height.flatMap { $0 > 0 ? max(16, min(16_384, $0)) : nil }
        if !preserveAspect {
            customWidth = cleanW ?? 1760
            customHeight = cleanH ?? 780
        } else {
            customWidth = (cleanW == nil && cleanH == nil) ? 1760 : cleanW
            customHeight = cleanH
        }
        customPreserveAspect = preserveAspect
        customSizeEnabled = true
        showingCustomSheet = false
        RaySoundEngine.shared.playPowerClick(power: selectedPower)
    }

    func disableCustomSize() {
        customSizeEnabled = false
        showingCustomSheet = false
        RaySoundEngine.shared.playPowerClick(power: selectedPower)
    }
    var isMuted: Bool = false {
        didSet {
            UserDefaults.standard.set(isMuted, forKey: "sr.muted")
            RaySoundEngine.shared.isMuted = isMuted
        }
    }
    var isZapping: Bool = false
    var beamFlashID: UUID = UUID()
    var showChamberBeam: Bool = false
    var statusBanner: String?

    var lifetimeBytesSaved: Int64 = 0
    var lifetimePhotosZapped: Int = 0

    private let sessionFolder: URL

    init() {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShrinkRay-\(UUID().uuidString.prefix(8))", isDirectory: true)
        self.sessionFolder = tmp

        if let raw = UserDefaults.standard.string(forKey: "sr.power"),
           let p = ShrinkPower(rawValue: raw) {
            self.selectedPower = p
        }
        if UserDefaults.standard.object(forKey: "sr.stripMetadata") != nil {
            self.stripMetadata = UserDefaults.standard.bool(forKey: "sr.stripMetadata")
        }
        self.autoZap = UserDefaults.standard.bool(forKey: "sr.autoZap")
        self.customSizeEnabled = UserDefaults.standard.bool(forKey: "sr.customEnabled")
        if UserDefaults.standard.object(forKey: "sr.customW") != nil {
            let w = UserDefaults.standard.integer(forKey: "sr.customW")
            self.customWidth = w > 0 ? w : nil
        }
        if UserDefaults.standard.object(forKey: "sr.customH") != nil {
            let h = UserDefaults.standard.integer(forKey: "sr.customH")
            self.customHeight = h > 0 ? h : nil
        }
        if UserDefaults.standard.object(forKey: "sr.customPreserveAspect") != nil {
            self.customPreserveAspect = UserDefaults.standard.bool(forKey: "sr.customPreserveAspect")
        }
        self.isMuted = UserDefaults.standard.bool(forKey: "sr.muted")
        RaySoundEngine.shared.isMuted = self.isMuted
        self.lifetimeBytesSaved = Int64(UserDefaults.standard.integer(forKey: "sr.lifetimeBytesLo"))
            + (Int64(UserDefaults.standard.integer(forKey: "sr.lifetimeBytesHi")) << 32)
        self.lifetimePhotosZapped = UserDefaults.standard.integer(forKey: "sr.lifetimePhotos")
    }

    var armedCount: Int {
        items.filter { $0.status == .armed }.count
    }

    var shrunkItems: [ShrinkItem] {
        items.filter { $0.status == .shrunk && $0.outputURL != nil }
    }

    var shrunkURLs: [URL] {
        shrunkItems.compactMap(\.outputURL)
    }

    var originalTotalBytes: Int64 {
        items.reduce(0) { $0 + $1.originalBytes }
    }

    var currentOutputTotalBytes: Int64 {
        items.reduce(0) { acc, item in
            if let out = item.outputBytes, item.status == .shrunk {
                return acc + out
            }
            return acc + Int64(Double(item.originalBytes) * selectedPower.estimatedByteRatio)
        }
    }

    var allShrunk: Bool {
        !items.isEmpty && items.allSatisfy { $0.status == .shrunk }
    }

    func addImageURLs(_ urls: [URL]) {
        let existingPaths = Set(items.map { $0.sourceURL.standardizedFileURL.path })
        let validURLs = urls.filter { url in
            guard url.isFileURL else { return false }
            let path = url.standardizedFileURL.path
            guard !existingPaths.contains(path) else { return false }
            if let type = UTType(filenameExtension: url.pathExtension) {
                return type.conforms(to: .image)
            }
            return false
        }
        guard !validURLs.isEmpty else { return }

        RaySoundEngine.shared.playTargetLock()
        statusBanner = nil

        for url in validURLs {
            let info = ShrinkEngine.inspectImage(at: url)
            let item = ShrinkItem(
                sourceURL: url,
                fileName: url.lastPathComponent,
                originalBytes: info.bytes,
                originalWidth: info.width,
                originalHeight: info.height,
                previewImage: info.preview
            )
            items.append(item)
        }

        if autoZap && !isZapping {
            zapAll()
        }
    }

    func openFilePicker() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.image]
        panel.prompt = "Carregar na Câmara"
        if panel.runModal() == .OK {
            addImageURLs(panel.urls)
        }
    }

    func pasteFromClipboard() {
        let pb = NSPasteboard.general
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            addImageURLs(urls)
            return
        }
        // Imagem directamente no clipboard (ex.: captura de ecrã)
        if let tiff = pb.data(forType: .tiff),
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? FileManager.default.createDirectory(at: sessionFolder, withIntermediateDirectories: true)
            let stamp = Int(Date().timeIntervalSince1970)
            let tmpFile = sessionFolder.appendingPathComponent("clipboard-\(stamp).png")
            if (try? png.write(to: tmpFile)) != nil {
                addImageURLs([tmpFile])
            }
        }
    }

    func removeItem(_ id: UUID) {
        items.removeAll { $0.id == id }
        if items.isEmpty { statusBanner = nil }
    }

    func clearAll() {
        items.removeAll()
        statusBanner = nil
    }

    /// Dispara o Raio Encolhedor sobre todos os alvos armados!
    func zapAll() {
        guard !isZapping else { return }
        // Se todos já foram encolhidos, re-arma todos para poder re-disparar
        if armedCount == 0 && !items.isEmpty {
            for i in items.indices {
                items[i].status = .armed
            }
        }
        let targetIDs = items.filter { $0.status == .armed }.map(\.id)
        guard !targetIDs.isEmpty else { return }

        isZapping = true
        statusBanner = nil
        let power = selectedPower
        let custom = activeCustomSize
        let strip = stripMetadata
        let runDir = sessionFolder.appendingPathComponent(UUID().uuidString.prefix(6).description, isDirectory: true)

        Task {
            var totalSavedThisRun: Int64 = 0
            var zappedCountThisRun = 0

            for id in targetIDs {
                guard let idx = items.firstIndex(where: { $0.id == id }) else { continue }
                let sourceURL = items[idx].sourceURL
                let origBytes = items[idx].originalBytes

                withAnimation(.easeOut(duration: 0.14)) {
                    items[idx].status = .zapping
                    beamFlashID = UUID()
                    showChamberBeam = true
                }
                RaySoundEngine.shared.playZap(power: power)

                let outcome: Result<ShrinkResult, Error> = await Task.detached(priority: .userInitiated) {
                    Result {
                        try ShrinkEngine.shrink(
                            sourceURL: sourceURL,
                            power: power,
                            customSize: custom,
                            stripMetadata: strip,
                            outputDirectory: runDir
                        )
                    }
                }.value

                // Pequena pausa óptica para o feixe laser varrer a miniatura de forma legível e satisfatória
                try? await Task.sleep(for: .milliseconds(210))

                if let currentIdx = items.firstIndex(where: { $0.id == id }) {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.62)) {
                        switch outcome {
                        case .success(let res):
                            items[currentIdx].outputURL = res.outputURL
                            items[currentIdx].outputBytes = res.outputSizeBytes
                            items[currentIdx].outputWidth = res.outputWidth
                            items[currentIdx].outputHeight = res.outputHeight
                            items[currentIdx].zappedPower = power
                            items[currentIdx].keptOriginal = res.keptOriginal
                            items[currentIdx].status = .shrunk
                            totalSavedThisRun += max(0, origBytes - res.outputSizeBytes)
                            zappedCountThisRun += 1
                        case .failure(let err):
                            items[currentIdx].status = .failed(err.localizedDescription)
                        }
                    }
                }
            }

            withAnimation(.easeOut(duration: 0.18)) {
                showChamberBeam = false
            }
            isZapping = false

            if zappedCountThisRun > 0 {
                recordLifetimeStats(savedBytes: totalSavedThisRun, photoCount: zappedCountThisRun)
                RaySoundEngine.shared.playComplete()
                if totalSavedThisRun > 0 {
                    let savedStr = ByteFormat.string(totalSavedThisRun)
                    statusBanner = "\(savedStr) vaporizados · prontas para arrastar para o Proton Mail"
                } else {
                    statusBanner = "Já estavam leves · originais mantidos"
                }
            }
        }
    }

    struct DesktopShotSummary {
        let pillText: String
        let hudText: String
        let keptOriginal: Bool
    }

    /// Disparo direto da Pistola no Desktop / Finder:
    /// guarda a cópia leve ao lado (`foto_micro.jpg`), copia para o clipboard (`⌘V` no Proton Mail)
    /// e regista no histórico e odómetro da app.
    func zapFromDesktop(url: URL, power: ShrinkPower) async -> DesktopShotSummary? {
        let info = ShrinkEngine.inspectImage(at: url)
        let custom = activeCustomSize
        let strip = stripMetadata
        let folder = url.deletingLastPathComponent()
        let suffix = custom.map { "_\($0.fileTag)" } ?? "_\(power.rawValue)"

        let outcome: Result<ShrinkResult, Error> = await Task.detached(priority: .userInitiated) {
            Result {
                try ShrinkEngine.shrink(
                    sourceURL: url,
                    power: power,
                    customSize: custom,
                    stripMetadata: strip,
                    outputDirectory: folder,
                    nameSuffix: suffix,
                    skipCopyWhenKeptOriginal: true
                )
            }
        }.value

        switch outcome {
        case .success(let res):
            // Coloca logo no clipboard pronta para ⌘V no Proton Mail
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.writeObjects([res.outputURL as NSURL])

            let saved = max(0, info.bytes - res.outputSizeBytes)
            recordLifetimeStats(savedBytes: saved, photoCount: 1)

            // Atualiza ou acrescenta na lista da janela
            var item = ShrinkItem(
                sourceURL: url,
                fileName: url.lastPathComponent,
                originalBytes: info.bytes,
                originalWidth: info.width,
                originalHeight: info.height,
                previewImage: info.preview
            )
            item.outputURL = res.outputURL
            item.outputBytes = res.outputSizeBytes
            item.outputWidth = res.outputWidth
            item.outputHeight = res.outputHeight
            item.zappedPower = power
            item.keptOriginal = res.keptOriginal
            item.status = .shrunk

            if let idx = items.firstIndex(where: { $0.sourceURL.standardizedFileURL.path == url.standardizedFileURL.path }) {
                items[idx] = item
            } else {
                items.insert(item, at: 0)
            }

            let outStr = ByteFormat.string(res.outputSizeBytes)
            if res.keptOriginal {
                let pill = "Já leve · \(outStr) · ⌘V"
                let hud = "\(url.lastPathComponent) já estava leve (\(outStr)) · copiada (⌘V)"
                statusBanner = hud
                return DesktopShotSummary(pillText: pill, hudText: hud, keptOriginal: true)
            } else {
                let origStr = ByteFormat.string(info.bytes)
                let pct = info.bytes > 0 ? max(0, min(99, Int(((1.0 - Double(res.outputSizeBytes) / Double(info.bytes)) * 100.0).rounded()))) : 0
                let pctSuffix = pct > 0 ? " · −\(pct)%" : ""
                let pill = "\(origStr) → \(outStr)\(pctSuffix) · ⌘V"
                let hud = "\(res.outputURL.lastPathComponent) · \(origStr) → \(outStr)\(pctSuffix) · copiada (⌘V)"
                statusBanner = hud
                return DesktopShotSummary(pillText: pill, hudText: hud, keptOriginal: false)
            }

        case .failure(let err):
            statusBanner = err.localizedDescription
            return DesktopShotSummary(pillText: err.localizedDescription, hudText: err.localizedDescription, keptOriginal: true)
        }
    }

    func copyShrunkToClipboard() {
        let urls = shrunkURLs
        guard !urls.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(urls as [NSURL])
        RaySoundEngine.shared.playPowerClick(power: .micro)
        statusBanner = urls.count == 1
            ? "1 foto copiada — cola directamente no Proton Mail (⌘V)"
            : "\(urls.count) fotos copiadas — cola directamente no Proton Mail (⌘V)"
    }

    func saveShrunkToFolder() {
        let urls = shrunkURLs
        guard !urls.isEmpty else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Guardar aqui"
        panel.message = "Escolhe a pasta onde guardar as \(urls.count) fotografias encolhidas."
        guard panel.runModal() == .OK, let destDir = panel.url else { return }

        var copied = 0
        for src in urls {
            let base = src.deletingPathExtension().lastPathComponent
            var dest = destDir.appendingPathComponent("\(base).jpg")
            var n = 2
            while FileManager.default.fileExists(atPath: dest.path) {
                dest = destDir.appendingPathComponent("\(base)-\(n).jpg")
                n += 1
            }
            if (try? FileManager.default.copyItem(at: src, to: dest)) != nil {
                copied += 1
            }
        }
        statusBanner = "\(copied) \(copied == 1 ? "foto guardada" : "fotos guardadas") em \(destDir.lastPathComponent)"
    }

    private func recordLifetimeStats(savedBytes: Int64, photoCount: Int) {
        lifetimeBytesSaved += savedBytes
        lifetimePhotosZapped += photoCount
        let lo = Int(lifetimeBytesSaved & 0xFFFF_FFFF)
        let hi = Int((lifetimeBytesSaved >> 32) & 0xFFFF_FFFF)
        UserDefaults.standard.set(lo, forKey: "sr.lifetimeBytesLo")
        UserDefaults.standard.set(hi, forKey: "sr.lifetimeBytesHi")
        UserDefaults.standard.set(lifetimePhotosZapped, forKey: "sr.lifetimePhotos")
    }
}

enum ByteFormat {
    static func string(_ bytes: Int64) -> String {
        let bf = ByteCountFormatter()
        bf.allowedUnits = [.useKB, .useMB, .useGB]
        bf.countStyle = .file
        return bf.string(fromByteCount: max(0, bytes))
    }
}
