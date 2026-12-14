import SwiftUI
import AppKit

@MainActor
final class SRAppDelegate: NSObject, NSApplicationDelegate {
    weak var vm: ShrinkRayViewModel?
    var pendingURLs: [URL] = []
    private var appearanceObservation: NSKeyValueObservation?

    func applicationDidFinishLaunching(_ notification: Notification) {
        applyOpenDockIcon()
        DesktopRayGun.shared.registerHotKey()
        appearanceObservation = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in
                self?.applyOpenDockIcon()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        appearanceObservation?.invalidate()
        appearanceObservation = nil
        NSApp.applicationIconImage = nil
    }

    private func applyOpenDockIcon() {
        let isDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let name = isDark ? "AppIconOpen_Dark" : "AppIconOpen_Light"
        if let url = Bundle.main.url(forResource: name, withExtension: "png")
            ?? Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "DockIcons"),
           let image = NSImage(contentsOf: url) {
            NSApp.applicationIconImage = image
        }
    }

    func attach(_ vm: ShrinkRayViewModel) {
        self.vm = vm
        DesktopRayGun.shared.viewModel = vm
        if !pendingURLs.isEmpty {
            let urls = pendingURLs
            pendingURLs = []
            vm.addImageURLs(urls)
        }
        DispatchQueue.main.async {
            for win in NSApp.windows where !(win is NSPanel) {
                win.backgroundColor = SRTheme.nsChassis
                win.titlebarAppearsTransparent = true
            }
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if let vm {
            vm.addImageURLs(urls)
        } else {
            pendingURLs.append(contentsOf: urls)
        }
        application.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
struct ShrinkRayApp: App {
    @NSApplicationDelegateAdaptor(SRAppDelegate.self) private var appDelegate
    @State private var vm = ShrinkRayViewModel()

    var body: some Scene {
        Window("Shrink Ray", id: "main") {
            ShrinkRayView(vm: vm)
                .onAppear {
                    appDelegate.attach(vm)
                }
                .onOpenURL { url in
                    vm.addImageURLs([url])
                }
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Pistola de Raios no Desktop") {
                    DesktopRayGun.shared.toggle()
                }
                .keyboardShortcut("s", modifiers: [.command, .option])

                Button("Escolher Fotos…") {
                    vm.openFilePicker()
                }
                .keyboardShortcut("o", modifiers: .command)

                Button("Disparar Shrink Ray (ZAP!)") {
                    vm.zapAll()
                }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(vm.items.isEmpty || vm.isZapping)

                Divider()

                Button("Limpar Câmara") {
                    vm.clearAll()
                }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(vm.items.isEmpty)
            }

            CommandGroup(replacing: .pasteboard) {
                Button("Colar Foto") {
                    vm.pasteFromClipboard()
                }
                .keyboardShortcut("v", modifiers: .command)

                Button("Copiar Fotos Encolhidas") {
                    vm.copyShrunkToClipboard()
                }
                .keyboardShortcut("c", modifiers: .command)
                .disabled(vm.shrunkURLs.isEmpty)
            }

            CommandMenu("Potência") {
                ForEach(Array(ShrinkPower.allCases.enumerated()), id: \.element.id) { idx, power in
                    Button("\(power.title) (\(power.pixelLabel) · \(power.roleLabel))") {
                        vm.customSizeEnabled = false
                        vm.selectedPower = power
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(idx + 1)")), modifiers: .command)
                }
                Divider()
                Button("Medida Custom (L×A)…") {
                    vm.showingCustomSheet = true
                }
                .keyboardShortcut("k", modifiers: .command)
                Toggle("Auto-Zap ao carregar", isOn: Binding(
                    get: { vm.autoZap },
                    set: { vm.autoZap = $0 }
                ))
            }

            CommandMenu("Dev") {
                Button(SRGridDebug.shared.isVisible ? "Esconder Grelha (DIN A6 · C1–C4)" : "Mostrar Grelha (DIN A6 · C1–C4)") {
                    SRGridDebug.shared.isVisible.toggle()
                }
                .keyboardShortcut("g", modifiers: [.command, .option])
            }
        }
    }
}
