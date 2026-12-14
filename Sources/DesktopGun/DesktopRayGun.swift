import AppKit
import ApplicationServices
import Carbon.HIToolbox
import QuartzCore
import SwiftUI
import UniformTypeIdentifiers
import os

/// Pistola de Raios no Desktop & nos 4 modos do Finder (Ícones, Lista, Colunas, Galeria + Desktop):
/// - `⌥⌘S` (ou botão Pistola) arma a mira ótica Braun em todos os ecrãs.
/// - Teclas `1` / `2` / `3` ou roda do rato mudam a potência (`Nano` / `Micro` / `Macro`) em pleno voo.
/// - Clique sobre qualquer imagem no Desktop ou em qualquer vista do Finder dispara um **feixe laser real em Core Animation**
///   acima da mira, com flash de plasma, implosão das cantoneiras (Proposta 02), faíscas, som *Flash Gordon* e etiqueta de telemetria.
@Observable
@MainActor
final class DesktopRayGun {
    static let shared = DesktopRayGun()

    private(set) var aiming = false
    weak var viewModel: ShrinkRayViewModel?

    private var windows: [RayAimWindow] = []
    private var hotKey: EventHotKeyRef?
    private var keyMonitors: [Any] = []
    private var firing = false
    private var generation = 0
    private var alertOpen = false
    private var askedSystem = false

    static let log = Logger(subsystem: "com.mundofantasma.shrinkray", category: "pistola")

    private init() {}

    /// Regista o atalho global `⌥⌘S` (sem conflito com o `⌥⌘Z` da AutoMatte).
    func registerHotKey() {
        guard hotKey == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            Task { @MainActor in DesktopRayGun.shared.toggle() }
            return noErr
        }, 1, &spec, nil, nil)
        let id = EventHotKeyID(signature: OSType(0x5352_5947), id: 1) // 'SRYG'
        let status = RegisterEventHotKey(
            UInt32(kVK_ANSI_S),
            UInt32(cmdKey | optionKey),
            id,
            GetApplicationEventTarget(),
            0,
            &hotKey
        )
        Self.log.notice("atalho ⌥⌘S registado: \(status == noErr ? "sim" : "erro \(status)", privacy: .public)")
    }

    func toggle() {
        aiming ? putDown() : takeUp()
    }

    var currentPower: ShrinkPower {
        viewModel?.selectedPower ?? .micro
    }

    func setPower(_ power: ShrinkPower) {
        viewModel?.selectedPower = power
        refreshAimViews()
    }

    func cyclePower(delta: Int) {
        let all = ShrinkPower.allCases
        guard let idx = all.firstIndex(of: currentPower) else { return }
        let next = (idx + (delta > 0 ? 1 : -1) + all.count) % all.count
        setPower(all[next])
    }

    func takeUp() {
        guard !aiming else { return }
        guard AXIsProcessTrusted() else {
            Self.log.error("pistola: sem autorização de Acessibilidade")
            if !askedSystem {
                askedSystem = true
                _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
                return
            }
            guard !alertOpen else { return }
            alertOpen = true
            defer { alertOpen = false }
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "A Pistola de Raios precisa de Acessibilidade"
            alert.informativeText = "Para detetar a fotografia por baixo da mira no Desktop e nos 4 modos do Finder, ativa o Shrink Ray em Definições do Sistema › Privacidade e Segurança › Acessibilidade e prime ⌥⌘S novamente."
            alert.addButton(withTitle: "Abrir Definições do Sistema")
            alert.addButton(withTitle: "Cancelar")
            if alert.runModal() == .alertFirstButtonReturn,
               let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
            return
        }

        NSApp.activate(ignoringOtherApps: true)
        generation += 1
        windows = NSScreen.screens.map { screen in
            let w = RayAimWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.level = .screenSaver
            w.isOpaque = false
            w.backgroundColor = NSColor.black.withAlphaComponent(0.01)
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            w.acceptsMouseMovedEvents = true
            w.isReleasedWhenClosed = false
            w.contentView = RayAimView(frame: NSRect(origin: .zero, size: screen.frame.size))
            w.orderFrontRegardless()
            return w
        }
        windows.first(where: { $0.frame.contains(NSEvent.mouseLocation) })?.makeKey()

        let keyHandler: (NSEvent) -> Void = { e in
            Task { @MainActor in
                switch Int(e.keyCode) {
                case kVK_Escape:
                    DesktopRayGun.shared.putDown()
                case kVK_ANSI_1, kVK_ANSI_Keypad1:
                    DesktopRayGun.shared.setPower(.nano)
                case kVK_ANSI_2, kVK_ANSI_Keypad2:
                    DesktopRayGun.shared.setPower(.micro)
                case kVK_ANSI_3, kVK_ANSI_Keypad3:
                    DesktopRayGun.shared.setPower(.macro)
                default:
                    break
                }
            }
        }
        keyMonitors = [
            NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: keyHandler) as Any,
            NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
                keyHandler(e)
                return e
            } as Any
        ]
        aiming = true
        RaySoundEngine.shared.playArm()
        Self.log.notice("pistola armada em \(self.windows.count) ecrã(s)")
    }

    func putDown() {
        guard aiming else { return }
        generation += 1
        keyMonitors.forEach { NSEvent.removeMonitor($0) }
        keyMonitors = []
        windows.forEach { $0.orderOut(nil) }
        windows = []
        aiming = false
        firing = false
        RaySoundEngine.shared.playHolster()
        Self.log.notice("pistola pousada")
    }

    private func refreshAimViews() {
        for w in windows {
            w.contentView?.needsDisplay = true
        }
    }

    /// Ponto de origem do feixe laser no ecrã (sai da janela do Shrink Ray se visível, senão do canto inferior direito do ecrã).
    private func beamOrigin(for target: NSPoint) -> NSPoint {
        if let mainWin = NSApp.windows.first(where: { !($0 is RayAimWindow) && $0.canBecomeMain && $0.isVisible && !$0.ignoresMouseEvents }) {
            let f = mainWin.frame
            if hypot(f.midX - target.x, f.midY - target.y) > 160 {
                return NSPoint(x: f.midX, y: f.midY)
            }
        }
        let screen = NSScreen.screens.first(where: { $0.frame.contains(target) }) ?? NSScreen.main ?? NSScreen.screens[0]
        let sf = screen.frame
        // Se o alvo estiver muito perto do canto inferior direito, dispara do canto inferior esquerdo
        let rightCorner = NSPoint(x: sf.maxX - 36, y: sf.minY + 36)
        if hypot(rightCorner.x - target.x, rightCorner.y - target.y) < 260 {
            return NSPoint(x: sf.minX + 36, y: sf.minY + 36)
        }
        return rightCorner
    }

    /// Disparo sobre `point` (coordenadas AppKit globais).
    func fire(at point: NSPoint) {
        guard aiming, !firing else { return }
        firing = true

        for w in windows {
            (w.contentView as? RayAimView)?.triggerRecoil()
        }

        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let axPoint = CGPoint(x: point.x, y: top - point.y)
        let gen = generation
        let power = currentPower
        let origin = beamOrigin(for: point)

        windows.forEach { $0.orderOut(nil) }
        let covering = NSApp.windows.filter { w in
            !(w is RayAimWindow) && w.canBecomeMain && !w.ignoresMouseEvents && w.isVisible && w.frame.contains(point)
        }
        covering.forEach { $0.orderOut(nil) }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            let (url, why) = Self.picture(at: axPoint)
            covering.forEach { $0.orderFront(nil) }

            // Reaparece a mira logo (o DesktopLaserFX corre acima dela no nível .screenSaver + 2!)
            if self.aiming && gen == self.generation {
                self.windows.forEach { $0.orderFrontRegardless() }
                self.windows.first(where: { $0.frame.contains(point) })?.makeKey()
            }

            if let url {
                Self.log.notice("acertou: \(url.lastPathComponent, privacy: .public)")
                // 1. Som Flash Gordon + Feixe Laser & Implosão IMEDIATOS (0 ms de atraso!)
                RaySoundEngine.shared.playZap(power: power)
                DesktopLaserFX.fireHitBeam(from: origin, to: point, power: power)

                Task { @MainActor in
                    let summary = await self.viewModel?.zapFromDesktop(url: url, power: power)
                    let pill = summary?.pillText ?? "Encolhida · ⌘V"
                    let keptOriginal = summary?.keptOriginal ?? false
                    DesktopLaserFX.showTelemetryPill(at: point, text: pill, keptOriginal: keptOriginal)
                    if self.aiming && gen == self.generation {
                        (self.windows.first(where: { $0.frame.contains(point) })?.contentView as? RayAimView)?
                            .tell(summary?.hudText ?? "Encolhida: \(url.lastPathComponent)", isError: false)
                    }
                    self.firing = false
                }
            } else {
                Self.log.notice("falhou: \(why, privacy: .public)")
                RaySoundEngine.shared.playMiss()
                DesktopLaserFX.fireMissPulse(at: point)
                if self.aiming && gen == self.generation {
                    (self.windows.first(where: { $0.frame.contains(point) })?.contentView as? RayAimView)?
                        .tell(why, isError: true)
                }
                self.firing = false
            }
        }
    }

    // MARK: - Deteção exata nos 4 modos do Finder (Ícones, Lista, Colunas, Galeria) + Desktop

    private static let majorContainers: Set<String> = [
        "AXOutline", "AXList", "AXTable", "AXBrowser", "AXGrid",
        "AXScrollArea", "AXSplitGroup", "AXWindow", "AXApplication"
    ]
    private static let itemContainers: Set<String> = ["AXRow", "AXCell", "AXGroup"]
    private static let textRoles: Set<String> = ["AXTextField", "AXStaticText"]

    static func picture(at point: CGPoint) -> (URL?, String) {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.5)
        var found: AXUIElement?
        let status = AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &found)
        guard status == .success, let hit = found else {
            return (nil, "Sem alvo detetado (Acessibilidade não respondeu).")
        }
        AXUIElementSetMessagingTimeout(hit, 0.5)

        var pid: pid_t = 0
        AXUIElementGetPid(hit, &pid)
        let app = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "?"
        let notAPicture = "Não é uma imagem no Desktop ou no Finder."
        guard app == "com.apple.finder" else {
            log.notice("fora do Finder: \(app, privacy: .public)")
            return (nil, notAPicture)
        }
        let twoPictures = "Mais do que uma imagem nesse ponto — aponta diretamente para a foto."

        // Construir a cadeia do elemento atingido até à AXWindow ou AXApplication (Desktop)
        var chain: [AXUIElement] = []
        var next: AXUIElement? = hit
        while let current = next, chain.count < 20 {
            chain.append(current)
            if string(current, kAXRoleAttribute) == "AXWindow" { break }
            next = parentOf(current)
        }
        let roles = chain.map { string($0, kAXRoleAttribute) ?? "" }
        let window = roles.last == "AXWindow" ? chain.last : nil
        let onDesktop = roles.last == "AXApplication"

        // Excluir barra lateral, barra de ferramentas e barra de caminho
        if isInSidebar(chain: chain, roles: roles) || roles.contains("AXToolbar") {
            return (nil, notAPicture)
        }

        // 1. PRIORIDADE MÁXIMA — URL direto no elemento atingido, nos seus ancestrais de item (AXCell / AXRow / AXGroup)
        //    ou nos filhos do MESMO item único (resolve Lista ao clicar na miniatura/data/tamanho, Colunas e Ícones!).
        for (idx, elem) in chain.enumerated() {
            let role = roles[idx]
            if idx > 0 && majorContainers.contains(role) { break }

            // URL direto no próprio elemento
            let direct = directPictureURLs(on: elem)
            if direct.count == 1, let url = direct.first { return (url, "") }
            if direct.count > 1 { return (nil, twoPictures) }

            // Se estamos num AXRow ou AXCell (uma linha/célula = 1 ficheiro em Lista, Colunas ou Galeria!),
            // inspecionar os filhos desse item único (ex.: o AXTextField irmão do AXImage que guarda o AXURL!)
            if role == "AXRow" || role == "AXCell" {
                let rowURLs = collectPictureURLs(insideItem: elem, maxDepth: 3)
                if rowURLs.count == 1, let url = rowURLs.first { return (url, "") }
                if rowURLs.count > 1 { return (nil, twoPictures) }
            } else if role == "AXGroup" {
                // Um AXGroup pode representar UM ícone (1 AXImage + 1 AXTextField) OU uma grelha inteira.
                // Só lemos os filhos se contiver no máximo 1 imagem ou até 6 filhos diretos.
                if let kids = children(of: elem, upTo: 8),
                   kids.filter({ string($0, kAXRoleAttribute) == "AXImage" }).count <= 1 {
                    let groupURLs = collectPictureURLs(insideItem: elem, maxDepth: 2)
                    if groupURLs.count == 1, let url = groupURLs.first { return (url, "") }
                    if groupURLs.count > 1 { return (nil, twoPictures) }
                }
            }
        }

        // 2. VISTA DE GALERIA / PRÉ-VISUALIZAÇÃO DE COLUNAS:
        //    Se clicámos numa grande pré-visualização (`AXImage` ou `AXGroup` fora de uma linha com URL),
        //    ler o ficheiro atualmente selecionado na janela do Finder (`AXSelectedRows` / `AXSelectedChildren`).
        if let window,
           let previewURL = selectedPreviewPicture(in: window, hitRole: roles.first ?? "", chainRoles: roles) {
            return (previewURL, "")
        }

        // 3. FALLBACK POR NOME + PASTA (Desktop e vistas sem AXURL exposto)
        let folder = resolveFolder(window: window, onDesktop: onDesktop)
        if let folder {
            var names: [String] = []
            for (idx, elem) in chain.prefix(5).enumerated() {
                if idx > 0 && majorContainers.contains(roles[idx]) { break }
                appendNames(from: elem, into: &names)
                if roles[idx] == "AXRow" || roles[idx] == "AXCell" || roles[idx] == "AXGroup" {
                    if let kids = children(of: elem, upTo: 10),
                       kids.filter({ string($0, kAXRoleAttribute) == "AXImage" }).count <= 1 {
                        for kid in kids where textRoles.contains(string(kid, kAXRoleAttribute) ?? "") {
                            appendNames(from: kid, into: &names)
                        }
                    }
                }
            }
            var listings: [URL: [String]] = [:]
            var matched: [URL] = []
            for name in names {
                for url in files(named: name, in: folder, cache: &listings) where isPicture(url) && !matched.contains(url) {
                    matched.append(url)
                }
            }
            if matched.count == 1, let url = matched.first { return (url, "") }
            if matched.count > 1 { return (nil, twoPictures) }
        }

        // Registar dump completo no log para diagnóstico futuro se algum caso raro falhar
        dumpHierarchy(chain: chain)
        return (nil, notAPicture)
    }

    private static func isInSidebar(chain: [AXUIElement], roles: [String]) -> Bool {
        for e in chain {
            for attr in [kAXIdentifierAttribute as String, kAXDescriptionAttribute as String] {
                let s = string(e, attr) ?? ""
                if s.localizedCaseInsensitiveContains("sidebar") || s.localizedCaseInsensitiveContains("barra lateral") {
                    return true
                }
            }
        }
        if let split = roles.lastIndex(of: "AXSplitGroup"), split > 0,
           let panes = children(of: chain[split], upTo: 12)?.filter({ string($0, kAXRoleAttribute) != "AXSplitter" }),
           panes.count >= 2, CFEqual(panes[0], chain[split - 1]) {
            return true
        }
        return false
    }

    private static func directPictureURLs(on elem: AXUIElement) -> Set<URL> {
        var urls = Set<URL>()
        for attr in [kAXURLAttribute as String, kAXDocumentAttribute as String] {
            if let url = urlAttribute(elem, attr), url.isFileURL, isPicture(url) {
                urls.insert(url.resolvingSymlinksInPath())
            }
        }
        return urls
    }

    private static func collectPictureURLs(insideItem elem: AXUIElement, maxDepth: Int) -> Set<URL> {
        var result = directPictureURLs(on: elem)
        guard maxDepth > 0, let kids = children(of: elem, upTo: 18) else { return result }
        for kid in kids {
            let role = string(kid, kAXRoleAttribute) ?? ""
            if majorContainers.contains(role) { continue }
            result.formUnion(collectPictureURLs(insideItem: kid, maxDepth: maxDepth - 1))
            if result.count > 1 { return result }
        }
        return result
    }

    /// Resolve a imagem grande em pré-visualização na vista de Galeria ou na coluna de pré-visualização da vista de Colunas.
    private static func selectedPreviewPicture(in window: AXUIElement, hitRole: String, chainRoles: [String]) -> URL? {
        // Só ativar quando o clique foi numa imagem/grupo/scroll de pré-visualização (nunca num espaço vazio de outra área)
        guard hitRole == "AXImage" || hitRole == "AXGroup" || hitRole == "AXScrollArea" || hitRole == "AXStaticText" else {
            return nil
        }
        // Percorrer a árvore da janela (máximo 80 nós) à procura de listas/outlines/browsers com seleção ativa
        var queue: [AXUIElement] = [window]
        var visited = 0
        var selectedURLs = Set<URL>()

        while !queue.isEmpty && visited < 90 {
            let cur = queue.removeFirst()
            visited += 1
            let role = string(cur, kAXRoleAttribute) ?? ""

            // Ignorar a barra lateral
            let ident = (string(cur, kAXIdentifierAttribute) ?? "") + " " + (string(cur, kAXDescriptionAttribute) ?? "")
            if ident.localizedCaseInsensitiveContains("sidebar") || ident.localizedCaseInsensitiveContains("barra lateral") {
                continue
            }

            for selAttr in [kAXSelectedRowsAttribute as String, kAXSelectedChildrenAttribute as String] {
                if let selItems = elementArray(cur, selAttr), !selItems.isEmpty, selItems.count <= 4 {
                    for item in selItems {
                        let urls = collectPictureURLs(insideItem: item, maxDepth: 3)
                        selectedURLs.formUnion(urls)
                    }
                }
            }

            if let kids = children(of: cur, upTo: 24) {
                for kid in kids {
                    let kr = string(kid, kAXRoleAttribute) ?? ""
                    if kr != "AXToolbar" && kr != "AXMenuBar" && kr != "AXRow" {
                        queue.append(kid)
                    }
                }
            }
            if role == "AXBrowser" || role == "AXOutline" || role == "AXList" {
                if selectedURLs.count == 1 { return selectedURLs.first }
            }
        }
        return selectedURLs.count == 1 ? selectedURLs.first : nil
    }

    private static func resolveFolder(window: AXUIElement?, onDesktop: Bool) -> URL? {
        if let window, let url = urlAttribute(window, kAXDocumentAttribute), url.isFileURL {
            return url.resolvingSymlinksInPath()
        }
        if onDesktop {
            return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first?.resolvingSymlinksInPath()
        }
        return nil
    }

    private static func appendNames(from elem: AXUIElement, into names: inout [String]) {
        for attr in [kAXTitleAttribute as String, kAXValueAttribute as String, kAXDescriptionAttribute as String, "AXFilename"] {
            if let s = string(elem, attr), !s.isEmpty, !names.contains(s) {
                names.append(s)
            }
        }
    }

    private static func files(named name: String, in folder: URL, cache: inout [URL: [String]]) -> [URL] {
        guard !name.isEmpty, !name.contains("/") else { return [] }
        let exact = folder.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: exact.path) { return [exact] }
        let all = cache[folder] ?? ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
        cache[folder] = all
        return all.filter { ($0 as NSString).deletingPathExtension == name }
            .map { folder.appendingPathComponent($0) }
            .filter { FileManager.default.displayName(atPath: $0.path) == name }
    }

    private static func isPicture(_ url: URL) -> Bool {
        UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) ?? false
    }

    private static func dumpHierarchy(chain: [AXUIElement]) {
        for (i, e) in chain.prefix(6).enumerated() {
            let r = string(e, kAXRoleAttribute) ?? "?"
            let t = string(e, kAXTitleAttribute) ?? ""
            let v = string(e, kAXValueAttribute) ?? ""
            let u = urlAttribute(e, kAXURLAttribute)?.lastPathComponent ?? ""
            log.notice("miss[\(i, privacy: .public)]: \(r, privacy: .public) title=«\(t, privacy: .public)» val=«\(v, privacy: .public)» url=«\(u, privacy: .public)»")
        }
    }

    private static func children(of element: AXUIElement, upTo limit: Int) -> [AXUIElement]? {
        var count: CFIndex = 0
        guard AXUIElementGetAttributeValueCount(element, kAXChildrenAttribute as CFString, &count) == .success,
              count > 0, count <= limit else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success else { return nil }
        return value as? [AXUIElement]
    }

    private static func elementArray(_ element: AXUIElement, _ attribute: String) -> [AXUIElement]? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? [AXUIElement]
    }

    private static func parentOf(_ element: AXUIElement) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXParentAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private static func urlAttribute(_ element: AXUIElement, _ attribute: String) -> URL? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success, let value else { return nil }
        if CFGetTypeID(value) == CFURLGetTypeID() { return (value as! CFURL) as URL }
        if let s = value as? String { return s.hasPrefix("file:") ? URL(string: s) : (s.hasPrefix("/") ? URL(fileURLWithPath: s) : nil) }
        return nil
    }
}

// MARK: - Borderless Aim Window

final class RayAimWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

// MARK: - Mira Ótica Dieter Rams / Braun + HUD de Topo

final class RayAimView: NSView {
    private var aim: NSPoint?
    private var message: String?
    private var isErrorMessage = false
    private var recoilAmount: CGFloat = 0
    private var clearMessage: DispatchWorkItem?
    private var powerPillRects: [(ShrinkPower, NSRect)] = []

    static let dotCursor: NSCursor = {
        let size = NSSize(width: 12, height: 12)
        let img = NSImage(size: size, flipped: false) { rect in
            NSColor(calibratedRed: 0.90, green: 0.28, blue: 0.14, alpha: 0.96).setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 3.5, dy: 3.5)).fill()
            return true
        }
        return NSCursor(image: img, hotSpot: NSPoint(x: 6, y: 6))
    }()

    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.activeAlways, .mouseMoved, .cursorUpdate, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }

    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: Self.dotCursor) }
    override func cursorUpdate(with event: NSEvent) { Self.dotCursor.set() }

    override func viewDidMoveToWindow() {
        guard let window else { return }
        window.makeFirstResponder(self)
        aim = convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
        needsDisplay = true
    }

    override func mouseMoved(with event: NSEvent) {
        aim = convert(event.locationInWindow, from: nil)
        Self.dotCursor.set()
        needsDisplay = true
    }

    override func scrollWheel(with event: NSEvent) {
        guard abs(event.scrollingDeltaY) > 2 else { return }
        DesktopRayGun.shared.cyclePower(delta: event.scrollingDeltaY > 0 ? 1 : -1)
    }

    override func mouseDown(with event: NSEvent) {
        let loc = convert(event.locationInWindow, from: nil)
        for (power, rect) in powerPillRects where rect.contains(loc) {
            DesktopRayGun.shared.setPower(power)
            return
        }
        DesktopRayGun.shared.fire(at: NSEvent.mouseLocation)
    }

    override func rightMouseDown(with event: NSEvent) {
        DesktopRayGun.shared.putDown()
    }

    override func keyDown(with event: NSEvent) {
        switch Int(event.keyCode) {
        case kVK_Escape:
            DesktopRayGun.shared.putDown()
        case kVK_ANSI_1, kVK_ANSI_Keypad1:
            DesktopRayGun.shared.setPower(.nano)
        case kVK_ANSI_2, kVK_ANSI_Keypad2:
            DesktopRayGun.shared.setPower(.micro)
        case kVK_ANSI_3, kVK_ANSI_Keypad3:
            DesktopRayGun.shared.setPower(.macro)
        default:
            super.keyDown(with: event)
        }
    }

    func triggerRecoil() {
        recoilAmount = 1.0
        needsDisplay = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.10) { [weak self] in
            self?.recoilAmount = 0
            self?.needsDisplay = true
        }
    }

    func tell(_ text: String, isError: Bool) {
        message = text
        isErrorMessage = isError
        needsDisplay = true
        clearMessage?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.message = nil
            self?.isErrorMessage = false
            self?.needsDisplay = true
        }
        clearMessage = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6, execute: work)
    }

    override func draw(_ dirtyRect: NSRect) {
        drawBraunHUD()
        if let p = aim {
            drawOpticalReticle(at: p)
        }
    }

    private func drawBraunHUD() {
        let power = DesktopRayGun.shared.currentPower
        let graphite = NSColor(calibratedRed: 0.135, green: 0.135, blue: 0.130, alpha: 0.94)
        let border = NSColor(calibratedWhite: 1.0, alpha: 0.14)
        let bone = NSColor(calibratedRed: 0.945, green: 0.940, blue: 0.920, alpha: 1.0)
        let muted = NSColor(calibratedWhite: 0.64, alpha: 1.0)
        let vermilion = NSColor(calibratedRed: 0.85, green: 0.275, blue: 0.15, alpha: 1.0)
        let mint = NSColor(calibratedRed: 0.22, green: 0.72, blue: 0.42, alpha: 1.0)

        let hudHeight: CGFloat = 40
        let hudY = bounds.maxY - hudHeight - 44

        if let msg = message {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedSystemFont(ofSize: 12.5, weight: .medium),
                .foregroundColor: bone
            ]
            let size = (msg as NSString).size(withAttributes: attrs)
            let w = size.width + 52
            let rect = NSRect(x: bounds.midX - w / 2, y: hudY, width: w, height: hudHeight)

            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowOffset = NSSize(width: 0, height: -6)
            shadow.shadowBlurRadius = 18
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
            shadow.set()
            graphite.setFill()
            NSBezierPath(roundedRect: rect, xRadius: hudHeight / 2, yRadius: hudHeight / 2).fill()
            NSGraphicsContext.restoreGraphicsState()

            border.setStroke()
            let stroke = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: hudHeight / 2, yRadius: hudHeight / 2)
            stroke.lineWidth = 1
            stroke.stroke()

            (isErrorMessage ? vermilion : mint).setFill()
            NSBezierPath(ovalIn: NSRect(x: rect.minX + 16, y: rect.midY - 4, width: 8, height: 8)).fill()

            (msg as NSString).draw(at: NSPoint(x: rect.minX + 32, y: rect.midY - size.height / 2), withAttributes: attrs)
            powerPillRects = []
            return
        }

        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .bold),
            .foregroundColor: bone,
            .kern: 1.2
        ]
        let hintAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11.5, weight: .regular),
            .foregroundColor: muted
        ]
        let titleStr = "SHRINK RAY" as NSString
        let hintStr = "Clica numa foto · Esc pousa" as NSString
        let titleW = titleStr.size(withAttributes: titleAttrs).width
        let hintW = hintStr.size(withAttributes: hintAttrs).width
        let pillW: CGFloat = 78
        let pillsTotalW = pillW * 3 + 12
        let totalW = 18 + 8 + 10 + titleW + 16 + pillsTotalW + 16 + hintW + 18
        let hudRect = NSRect(x: bounds.midX - totalW / 2, y: hudY, width: totalW, height: hudHeight)

        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowOffset = NSSize(width: 0, height: -6)
        shadow.shadowBlurRadius = 18
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
        shadow.set()
        graphite.setFill()
        NSBezierPath(roundedRect: hudRect, xRadius: hudHeight / 2, yRadius: hudHeight / 2).fill()
        NSGraphicsContext.restoreGraphicsState()

        border.setStroke()
        let outline = NSBezierPath(roundedRect: hudRect.insetBy(dx: 0.5, dy: 0.5), xRadius: hudHeight / 2, yRadius: hudHeight / 2)
        outline.lineWidth = 1
        outline.stroke()

        vermilion.setFill()
        NSBezierPath(ovalIn: NSRect(x: hudRect.minX + 16, y: hudRect.midY - 4, width: 8, height: 8)).fill()

        let tSize = titleStr.size(withAttributes: titleAttrs)
        titleStr.draw(at: NSPoint(x: hudRect.minX + 32, y: hudRect.midY - tSize.height / 2), withAttributes: titleAttrs)

        var px = hudRect.minX + 32 + titleW + 16
        powerPillRects = []
        for (idx, p) in ShrinkPower.allCases.enumerated() {
            let pRect = NSRect(x: px, y: hudRect.midY - 12, width: pillW, height: 24)
            powerPillRects.append((p, pRect))
            let active = (p == power)
            if active {
                vermilion.setFill()
                NSBezierPath(roundedRect: pRect, xRadius: 12, yRadius: 12).fill()
            } else {
                NSColor(calibratedWhite: 1.0, alpha: 0.06).setFill()
                NSBezierPath(roundedRect: pRect, xRadius: 12, yRadius: 12).fill()
            }
            let pLabel = "\(idx + 1) \(p.title.uppercased())" as NSString
            let pAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedSystemFont(ofSize: 10, weight: active ? .bold : .medium),
                .foregroundColor: active ? NSColor.white : muted
            ]
            let ps = pLabel.size(withAttributes: pAttrs)
            pLabel.draw(at: NSPoint(x: pRect.midX - ps.width / 2, y: pRect.midY - ps.height / 2), withAttributes: pAttrs)
            px += pillW + 6
        }

        let hSize = hintStr.size(withAttributes: hintAttrs)
        hintStr.draw(at: NSPoint(x: px + 10, y: hudRect.midY - hSize.height / 2), withAttributes: hintAttrs)
    }

    private func drawOpticalReticle(at p: NSPoint) {
        let power = DesktopRayGun.shared.currentPower
        let baseRadius: CGFloat = switch power {
        case .nano:  21
        case .micro: 27
        case .macro: 33
        }
        let r = baseRadius - recoilAmount * 7.0

        let halo = NSColor(calibratedWhite: 0.08, alpha: 0.72)
        let vermilion = NSColor(calibratedRed: 0.90, green: 0.29, blue: 0.15, alpha: 0.96)
        let bone = NSColor(calibratedRed: 0.95, green: 0.94, blue: 0.91, alpha: 0.92)

        halo.setStroke()
        let outerHalo = NSBezierPath(ovalIn: NSRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
        outerHalo.lineWidth = 4.0
        outerHalo.stroke()

        vermilion.setStroke()
        let ring = NSBezierPath(ovalIn: NSRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
        ring.lineWidth = 1.6
        ring.stroke()

        let diag = NSBezierPath()
        let innerD = max(6.5, r * 0.34)
        let outerD = r + 7.5
        for angle in [45.0, 135.0, 225.0, 315.0] {
            let rad = CGFloat(angle * .pi / 180.0)
            let c = cos(rad), s = sin(rad)
            diag.move(to: NSPoint(x: p.x + c * outerD, y: p.y + s * outerD))
            diag.line(to: NSPoint(x: p.x + c * innerD, y: p.y + s * innerD))
        }
        halo.setStroke()
        diag.lineWidth = 4.0
        diag.lineCapStyle = .round
        diag.stroke()

        vermilion.setStroke()
        diag.lineWidth = 1.8
        diag.stroke()

        let ticks = NSBezierPath()
        for angle in [0.0, 90.0, 180.0, 270.0] {
            let rad = CGFloat(angle * .pi / 180.0)
            let c = cos(rad), s = sin(rad)
            ticks.move(to: NSPoint(x: p.x + c * (r - 3.5), y: p.y + s * (r - 3.5)))
            ticks.line(to: NSPoint(x: p.x + c * (r + 3.5), y: p.y + s * (r + 3.5)))
        }
        bone.setStroke()
        ticks.lineWidth = 1.1
        ticks.stroke()

        let tag = power.title.uppercased() as NSString
        let tagAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 9, weight: .bold),
            .foregroundColor: bone,
            .kern: 0.8
        ]
        let ts = tag.size(withAttributes: tagAttrs)
        let tagRect = NSRect(x: p.x - (ts.width + 10) / 2, y: p.y - r - 24, width: ts.width + 10, height: 15)
        NSColor(calibratedRed: 0.13, green: 0.13, blue: 0.125, alpha: 0.86).setFill()
        NSBezierPath(roundedRect: tagRect, xRadius: 4, yRadius: 4).fill()
        tag.draw(at: NSPoint(x: tagRect.minX + 5, y: tagRect.minY + 2), withAttributes: tagAttrs)
    }
}

// MARK: - Efeitos Visuais em Core Animation Pura (SEMPRE ACIMA DA MIRA: .screenSaver + 2!)

@MainActor
private enum DesktopLaserFX {
    private static let fxLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) + 2)
    private static var activeWindows: [NSWindow] = []

    private static func makeOverlayWindow(frame: NSRect) -> NSWindow {
        let w = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.level = fxLevel
        w.isOpaque = false
        w.backgroundColor = .clear
        w.ignoresMouseEvents = true
        w.hasShadow = false
        w.isReleasedWhenClosed = false
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let view = NSView(frame: NSRect(origin: .zero, size: frame.size))
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.clear.cgColor
        w.contentView = view
        w.orderFrontRegardless()
        activeWindows.append(w)
        return w
    }

    private static func dismiss(_ w: NSWindow, after seconds: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            w.orderOut(nil)
            activeWindows.removeAll { $0 === w }
        }
    }

    /// Disparo real de Feixe Laser + Flash de Plasma + Implosão Proposta 02 + 12 Faíscas em Core Animation (60/120fps).
    static func fireHitBeam(from originScreen: NSPoint, to targetScreen: NSPoint, power: ShrinkPower) {
        let screen = NSScreen.screens.first(where: { $0.frame.contains(targetScreen) }) ?? NSScreen.main ?? NSScreen.screens[0]
        let w = makeOverlayWindow(frame: screen.frame)
        guard let root = w.contentView?.layer else { return }

        let p0 = CGPoint(x: originScreen.x - screen.frame.minX, y: originScreen.y - screen.frame.minY)
        let p1 = CGPoint(x: targetScreen.x - screen.frame.minX, y: targetScreen.y - screen.frame.minY)

        let vermilion = NSColor(calibratedRed: 0.96, green: 0.30, blue: 0.14, alpha: 1.0).cgColor
        let amber = NSColor(calibratedRed: 1.0, green: 0.68, blue: 0.18, alpha: 1.0).cgColor
        let hotWhite = NSColor(calibratedRed: 1.0, green: 0.98, blue: 0.92, alpha: 1.0).cgColor
        let bone = NSColor(calibratedRed: 0.95, green: 0.94, blue: 0.90, alpha: 1.0).cgColor

        let beamPath = CGMutablePath()
        beamPath.move(to: p0)
        beamPath.addLine(to: p1)

        // 1. Halo luminoso exterior do feixe laser
        let glowBeam = CAShapeLayer()
        glowBeam.path = beamPath
        glowBeam.strokeColor = vermilion
        glowBeam.fillColor = nil
        glowBeam.lineWidth = power == .macro ? 22 : (power == .micro ? 16 : 12)
        glowBeam.lineCap = .round
        glowBeam.shadowColor = vermilion
        glowBeam.shadowRadius = 18
        glowBeam.shadowOpacity = 0.95
        glowBeam.shadowOffset = .zero
        glowBeam.opacity = 0
        root.addSublayer(glowBeam)

        // 2. Núcleo incandescente branco-âmbar do feixe laser
        let coreBeam = CAShapeLayer()
        coreBeam.path = beamPath
        coreBeam.strokeColor = hotWhite
        coreBeam.fillColor = nil
        coreBeam.lineWidth = power == .macro ? 6 : 4.5
        coreBeam.lineCap = .round
        coreBeam.shadowColor = amber
        coreBeam.shadowRadius = 8
        coreBeam.shadowOpacity = 1.0
        coreBeam.shadowOffset = .zero
        coreBeam.opacity = 0
        root.addSublayer(coreBeam)

        let strokeAnim = CABasicAnimation(keyPath: "strokeEnd")
        strokeAnim.fromValue = 0.0
        strokeAnim.toValue = 1.0
        strokeAnim.duration = 0.075
        strokeAnim.timingFunction = CAMediaTimingFunction(name: .easeOut)

        let beamOpacity = CAKeyframeAnimation(keyPath: "opacity")
        beamOpacity.values = [0.0, 1.0, 0.72, 1.0, 0.55, 0.0]
        beamOpacity.keyTimes = [0.0, 0.08, 0.25, 0.40, 0.68, 1.0]
        beamOpacity.duration = 0.42
        beamOpacity.isRemovedOnCompletion = false
        beamOpacity.fillMode = .forwards

        let widthShrink = CABasicAnimation(keyPath: "lineWidth")
        widthShrink.fromValue = glowBeam.lineWidth
        widthShrink.toValue = 1.5
        widthShrink.duration = 0.42

        glowBeam.add(strokeAnim, forKey: "s")
        glowBeam.add(beamOpacity, forKey: "o")
        glowBeam.add(widthShrink, forKey: "w")

        coreBeam.add(strokeAnim, forKey: "s")
        coreBeam.add(beamOpacity, forKey: "o")

        // 3. Flash de plasma no ponto de impacto
        let flash = CALayer()
        flash.bounds = CGRect(x: 0, y: 0, width: 140, height: 140)
        flash.position = p1
        flash.cornerRadius = 70
        flash.backgroundColor = hotWhite
        flash.shadowColor = vermilion
        flash.shadowRadius = 28
        flash.shadowOpacity = 1.0
        flash.shadowOffset = .zero
        flash.opacity = 0
        root.addSublayer(flash)

        let fScale = CABasicAnimation(keyPath: "transform.scale")
        fScale.fromValue = 0.15
        fScale.toValue = 1.25
        fScale.duration = 0.28
        fScale.timingFunction = CAMediaTimingFunction(name: .easeOut)

        let fAlpha = CAKeyframeAnimation(keyPath: "opacity")
        fAlpha.values = [0.0, 0.95, 0.45, 0.0]
        fAlpha.keyTimes = [0.0, 0.15, 0.45, 1.0]
        fAlpha.duration = 0.30
        fAlpha.isRemovedOnCompletion = false
        fAlpha.fillMode = .forwards

        flash.add(fScale, forKey: "sc")
        flash.add(fAlpha, forKey: "op")

        // 4. Duas ondas de choque concêntricas
        for (idx, (radius, delay, color)) in [(190.0, 0.0, vermilion), (126.0, 0.07, amber)].enumerated() {
            let ring = CAShapeLayer()
            let rRect = CGRect(x: -radius / 2, y: -radius / 2, width: radius, height: radius)
            ring.path = CGPath(ellipseIn: rRect, transform: nil)
            ring.position = p1
            ring.fillColor = nil
            ring.strokeColor = color
            ring.lineWidth = idx == 0 ? 8.0 : 4.5
            ring.shadowColor = color
            ring.shadowRadius = 10
            ring.shadowOpacity = 0.85
            ring.shadowOffset = .zero
            ring.opacity = 0
            root.addSublayer(ring)

            let sc = CABasicAnimation(keyPath: "transform.scale")
            sc.fromValue = 0.12
            sc.toValue = 1.0
            sc.duration = 0.46
            sc.beginTime = CACurrentMediaTime() + delay
            sc.timingFunction = CAMediaTimingFunction(name: .easeOut)

            let lw = CABasicAnimation(keyPath: "lineWidth")
            lw.fromValue = ring.lineWidth
            lw.toValue = 0.8
            lw.duration = 0.46
            lw.beginTime = CACurrentMediaTime() + delay

            let op = CAKeyframeAnimation(keyPath: "opacity")
            op.values = [0.0, 1.0, 0.0]
            op.keyTimes = [0.0, 0.15, 1.0]
            op.duration = 0.46
            op.beginTime = CACurrentMediaTime() + delay
            op.isRemovedOnCompletion = false
            op.fillMode = .forwards

            ring.add(sc, forKey: "sc")
            ring.add(lw, forKey: "lw")
            ring.add(op, forKey: "op")
        }

        // 5. Moldura fotográfica 4:3 (ícone Proposta 02!) a IMPLODIR fisicamente para uma miniatura!
        let cage = CAShapeLayer()
        let cageRect = CGRect(x: -82, y: -62, width: 164, height: 124)
        cage.path = CGPath(roundedRect: cageRect, cornerWidth: 10, cornerHeight: 10, transform: nil)
        cage.position = p1
        cage.fillColor = NSColor(calibratedRed: 0.95, green: 0.94, blue: 0.90, alpha: 0.14).cgColor
        cage.strokeColor = bone
        cage.lineWidth = 4.0
        cage.shadowColor = vermilion
        cage.shadowRadius = 12
        cage.shadowOpacity = 0.9
        cage.shadowOffset = .zero
        cage.opacity = 0
        root.addSublayer(cage)

        let cageScale = CABasicAnimation(keyPath: "transform.scale")
        cageScale.fromValue = 1.08
        cageScale.toValue = 0.18
        cageScale.duration = 0.44
        cageScale.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.95, 0.36, 1.0)
        cageScale.isRemovedOnCompletion = false
        cageScale.fillMode = .forwards

        let cageOp = CAKeyframeAnimation(keyPath: "opacity")
        cageOp.values = [0.0, 1.0, 0.95, 0.0]
        cageOp.keyTimes = [0.0, 0.12, 0.72, 1.0]
        cageOp.duration = 0.50
        cageOp.isRemovedOnCompletion = false
        cageOp.fillMode = .forwards

        cage.add(cageScale, forKey: "sc")
        cage.add(cageOp, forKey: "op")

        // 6. 12 faíscas radiais a saltar do impacto
        for i in 0..<12 {
            let angle = (Double(i) / 12.0) * .pi * 2.0 + 0.18
            let dist = CGFloat((i % 2 == 0) ? 92.0 : 64.0)
            let spark = CALayer()
            spark.bounds = CGRect(x: 0, y: 0, width: 14, height: 3.2)
            spark.cornerRadius = 1.6
            spark.backgroundColor = (i % 2 == 0) ? amber : hotWhite
            spark.position = p1
            spark.transform = CATransform3DMakeRotation(CGFloat(angle), 0, 0, 1)
            spark.opacity = 0
            root.addSublayer(spark)

            let endPt = CGPoint(x: p1.x + cos(angle) * dist, y: p1.y + sin(angle) * dist)
            let move = CABasicAnimation(keyPath: "position")
            move.fromValue = NSValue(point: p1)
            move.toValue = NSValue(point: endPt)
            move.duration = 0.38
            move.timingFunction = CAMediaTimingFunction(name: .easeOut)
            move.isRemovedOnCompletion = false
            move.fillMode = .forwards

            let sop = CAKeyframeAnimation(keyPath: "opacity")
            sop.values = [1.0, 0.9, 0.0]
            sop.keyTimes = [0.0, 0.45, 1.0]
            sop.duration = 0.38
            sop.isRemovedOnCompletion = false
            sop.fillMode = .forwards

            spark.add(move, forKey: "mv")
            spark.add(sop, forKey: "op")
        }

        dismiss(w, after: 0.65)
    }

    /// Pulso seco cinzento ao falhar alvo (visível acima da mira).
    static func fireMissPulse(at targetScreen: NSPoint) {
        let side: CGFloat = 140
        let frame = NSRect(x: targetScreen.x - side / 2, y: targetScreen.y - side / 2, width: side, height: side)
        let w = makeOverlayWindow(frame: frame)
        guard let root = w.contentView?.layer else { return }

        let center = CGPoint(x: side / 2, y: side / 2)
        let ring = CAShapeLayer()
        ring.path = CGPath(ellipseIn: CGRect(x: -44, y: -44, width: 88, height: 88), transform: nil)
        ring.position = center
        ring.fillColor = nil
        ring.strokeColor = NSColor(calibratedWhite: 0.72, alpha: 0.95).cgColor
        ring.lineWidth = 4.5
        ring.lineDashPattern = [6, 5]
        root.addSublayer(ring)

        let sc = CABasicAnimation(keyPath: "transform.scale")
        sc.fromValue = 1.0
        sc.toValue = 0.35
        sc.duration = 0.32
        sc.isRemovedOnCompletion = false
        sc.fillMode = .forwards

        let op = CABasicAnimation(keyPath: "opacity")
        op.fromValue = 0.95
        op.toValue = 0.0
        op.duration = 0.32
        op.isRemovedOnCompletion = false
        op.fillMode = .forwards

        ring.add(sc, forKey: "sc")
        ring.add(op, forKey: "op")

        dismiss(w, after: 0.40)
    }

    /// Pílula mate Braun flutuante com telemetria real (ex.: `5,4 MB → 180 KB · −97% · ⌘V`) desenhada acima da mira.
    static func showTelemetryPill(at targetScreen: NSPoint, text: String, keptOriginal: Bool) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor(calibratedRed: 0.95, green: 0.945, blue: 0.925, alpha: 1.0)
        ]
        let textSize = (text as NSString).size(withAttributes: attrs)
        let pillW = ceil(textSize.width) + 44
        let pillH: CGFloat = 32
        let winW = pillW + 24
        let winH = pillH + 72

        let frame = NSRect(x: targetScreen.x - winW / 2, y: targetScreen.y + 18, width: winW, height: winH)
        let w = makeOverlayWindow(frame: frame)
        guard let root = w.contentView?.layer else { return }

        let pill = CALayer()
        pill.bounds = CGRect(x: 0, y: 0, width: pillW, height: pillH)
        pill.position = CGPoint(x: winW / 2, y: 26)
        pill.cornerRadius = pillH / 2
        pill.backgroundColor = NSColor(calibratedRed: 0.13, green: 0.13, blue: 0.125, alpha: 0.95).cgColor
        pill.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.18).cgColor
        pill.borderWidth = 1.0
        pill.shadowColor = NSColor.black.cgColor
        pill.shadowOpacity = 0.42
        pill.shadowRadius = 12
        pill.shadowOffset = CGSize(width: 0, height: -4)

        // LED de estado
        let led = CALayer()
        led.bounds = CGRect(x: 0, y: 0, width: 7, height: 7)
        led.cornerRadius = 3.5
        led.position = CGPoint(x: 16, y: pillH / 2)
        led.backgroundColor = keptOriginal
            ? NSColor(calibratedRed: 0.88, green: 0.68, blue: 0.25, alpha: 1.0).cgColor
            : NSColor(calibratedRed: 0.28, green: 0.78, blue: 0.46, alpha: 1.0).cgColor
        pill.addSublayer(led)

        let label = CATextLayer()
        label.contentsScale = NSScreen.main?.backingScaleFactor ?? 2.0
        label.string = NSAttributedString(string: text, attributes: attrs)
        label.frame = CGRect(x: 28, y: (pillH - textSize.height) / 2 - 1, width: textSize.width + 6, height: textSize.height + 2)
        pill.addSublayer(label)

        root.addSublayer(pill)

        let rise = CABasicAnimation(keyPath: "position.y")
        rise.fromValue = 18.0
        rise.toValue = 48.0
        rise.duration = 0.34
        rise.timingFunction = CAMediaTimingFunction(name: .easeOut)
        rise.isRemovedOnCompletion = false
        rise.fillMode = .forwards

        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0.0, 1.0, 1.0, 0.0]
        fade.keyTimes = [0.0, 0.10, 0.80, 1.0]
        fade.duration = 1.85
        fade.isRemovedOnCompletion = false
        fade.fillMode = .forwards

        pill.add(rise, forKey: "rise")
        pill.add(fade, forKey: "fade")

        dismiss(w, after: 1.95)
    }
}
