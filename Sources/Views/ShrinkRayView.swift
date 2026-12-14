import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ShrinkRayView: View {
    @Bindable var vm: ShrinkRayViewModel
    @State private var isDropTargeted = false

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                topDeck
                    .overlay(alignment: .bottom) { hairline }
                shrinkChamber
                    .overlay(alignment: .bottom) { hairline }
                powerSelectorDeck
                    .overlay(alignment: .bottom) { hairline }
                triggerDeck
            }
            .background(SRTheme.chassisGradient)

            // Textura física mate 1:1 Retina
            SRMatteGrainOverlay()

            // Grelha de desenvolvimento DIN A6 · C1–C4 (Dev › Mostrar Grelha · ⌥⌘G)
            SRDebugGridOverlay()
        }
        .frame(width: SRTheme.windowWidth, height: SRTheme.windowHeight)
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers)
        }
    }

    private var hairline: some View {
        Rectangle()
            .fill(SRTheme.hairline)
            .frame(height: 1)
    }

    // MARK: - Top Instrument Strip (40 pt)

    private var topDeck: some View {
        HStack(spacing: 6) {
            ZStack {
                Circle()
                    .fill(SRTheme.recess)
                    .frame(width: 10, height: 10)
                    .overlay(Circle().strokeBorder(SRTheme.hairlineStrong, lineWidth: 0.75))
                Circle()
                    .fill(
                        vm.isZapping ? SRTheme.rayVermilion :
                        (vm.allShrunk ? SRTheme.plasmaMint :
                         (!vm.items.isEmpty ? SRTheme.rayAmber : SRTheme.inkMuted.opacity(0.45)))
                    )
                    .frame(width: 5.5, height: 5.5)
            }

            Text("SHRINK RAY")
                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                .tracking(1.0)
                .foregroundColor(SRTheme.ink)
                .lineLimit(1)

            Spacer(minLength: 4)

            Button {
                DesktopRayGun.shared.toggle()
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "scope")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text("PISTOLA")
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                }
                .frame(width: 58)
            }
            .buttonStyle(SRKeycapButtonStyle(isActive: DesktopRayGun.shared.aiming, isCompact: true))
            .help("Disparar diretamente sobre fotos no Desktop e Finder (⌥⌘S)")

            Button {
                vm.isMuted.toggle()
                if !vm.isMuted {
                    RaySoundEngine.shared.playPowerClick(power: vm.selectedPower)
                }
            } label: {
                Image(systemName: vm.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 10))
                    .frame(width: 14)
            }
            .buttonStyle(SRKeycapButtonStyle(isCompact: true))
            .help(vm.isMuted ? "Ligar som do raio" : "Silenciar som do raio")
        }
        .padding(.horizontal, SRTheme.margin)
        .frame(height: 40)
    }

    // MARK: - Center Shrink Chamber

    private var shrinkChamber: some View {
        ZStack {
            SRTheme.chamberGradient

            if vm.items.isEmpty {
                emptyChamberView
            } else {
                VStack(spacing: 0) {
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            ForEach(vm.items) { item in
                                ShrinkTargetRow(item: item, power: vm.selectedPower) {
                                    vm.removeItem(item.id)
                                }
                            }
                        }
                        .padding(.horizontal, SRTheme.margin)
                        .padding(.vertical, 12)
                    }
                    .scrollContentBackground(.hidden)

                    // Barra de saída rápida (40 pt = 2×20 · C1–C4)
                    if !vm.shrunkURLs.isEmpty {
                        HStack(spacing: 6) {
                            MultiFileDragHandle(
                                urls: vm.shrunkURLs,
                                title: vm.shrunkURLs.count == 1
                                    ? "↗ Arrastar para Mail"
                                    : "↗ Arrastar \(vm.shrunkURLs.count) para Mail"
                            )
                            .frame(height: 24)

                            Button {
                                vm.copyShrunkToClipboard()
                            } label: {
                                Image(systemName: "doc.on.doc")
                            }
                            .buttonStyle(SRKeycapButtonStyle(isCompact: true))
                            .help("Copiar ficheiros (⌘C)")

                            Button {
                                vm.saveShrunkToFolder()
                            } label: {
                                Image(systemName: "folder.badge.plus")
                            }
                            .buttonStyle(SRKeycapButtonStyle(isCompact: true))
                            .help("Guardar numa pasta…")

                            Button {
                                vm.clearAll()
                            } label: {
                                Image(systemName: "xmark")
                            }
                            .buttonStyle(SRKeycapButtonStyle(isCompact: true))
                            .help("Limpar câmara")
                        }
                        .padding(.horizontal, SRTheme.margin)
                        .frame(height: 40)
                        .background(SRTheme.chassis.opacity(0.6))
                        .overlay(alignment: .top) { hairline }
                    }
                }
            }

            // Feixe óptico subtil de contorno quando arrastas fotos por cima (Target Lock!)
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(SRTheme.rayAmber, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .padding(10)
                    .allowsHitTesting(false)
            }

            // Flash óptico rápido da câmara no instante do disparo
            if vm.showChamberBeam {
                ChamberLaserOverlay()
                    .id(vm.beamFlashID)
                    .allowsHitTesting(false)
            }
        }
        .frame(height: 260)
    }

    private var emptyChamberView: some View {
        VStack(spacing: 14) {
            // Mira óptica retro-sci-fi Braun (84 × 84 pt — idêntica ao píxel nas 3 apps)
            ZStack {
                Circle()
                    .strokeBorder(
                        isDropTargeted ? SRTheme.rayAmber : SRTheme.hairlineStrong,
                        lineWidth: isDropTargeted ? 1.5 : 1
                    )
                    .frame(width: 82, height: 82)
                Circle()
                    .strokeBorder(SRTheme.hairline, lineWidth: 1)
                    .frame(width: 54, height: 54)
                Circle()
                    .strokeBorder(
                        isDropTargeted ? SRTheme.rayVermilion.opacity(0.75) : SRTheme.hairlineStrong,
                        style: StrokeStyle(lineWidth: 1, dash: [3, 3])
                    )
                    .frame(width: 26, height: 26)

                Rectangle().fill(SRTheme.hairlineStrong).frame(width: 84, height: 1)
                Rectangle().fill(SRTheme.hairlineStrong).frame(width: 1, height: 84)

                Circle()
                    .fill(isDropTargeted ? SRTheme.rayVermilion : SRTheme.inkMuted.opacity(0.55))
                    .frame(width: 6, height: 6)
            }
            .frame(width: 84, height: 84)
            .scaleEffect(isDropTargeted ? 1.06 : 1.0)
            .animation(.spring(response: 0.25, dampingFraction: 0.65), value: isDropTargeted)

            Text("HEIC · ProRAW · PNG · JPG → sRGB")
                .font(.system(size: 10, design: .monospaced))
                .foregroundColor(SRTheme.inkMuted)
                .frame(height: 14)

            HStack(spacing: 8) {
                Button {
                    DesktopRayGun.shared.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "scope")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("Pistola (⌥⌘S)")
                    }
                }
                .buttonStyle(SRKeycapButtonStyle(isActive: DesktopRayGun.shared.aiming, isCompact: true))

                Button("Escolher…") {
                    vm.openFilePicker()
                }
                .buttonStyle(SRKeycapButtonStyle(isCompact: true))

                Button("Colar (⌘V)") {
                    vm.pasteFromClipboard()
                }
                .buttonStyle(SRKeycapButtonStyle(isCompact: true))
            }
        }
        .padding(.horizontal, SRTheme.margin)
    }

    // MARK: - Control Bay (120 pt = 6×20 · alinhamento ao píxel com Error Gun e AutoMatte)
    // Row 1 (y = 314...346, 32 pt): 2 teclas C1–C2 (140 pt) + gutter (20 pt) + C3–C4 (140 pt)
    // Row 2 (y = 362...406, 44 pt): 3 teclas de potência (92 pt × 3 + 12 pt × 2 = 300 pt)

    private var powerSelectorDeck: some View {
        VStack(spacing: 0) {
            Spacer().frame(height: 14)

            HStack(spacing: SRTheme.gutter) {
                Button {
                    vm.stripMetadata.toggle()
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(vm.stripMetadata ? SRTheme.plasmaMint : SRTheme.rayAmber)
                            .frame(width: 5.5, height: 5.5)
                        Text(vm.stripMetadata ? "GPS OFF" : "EXIF ON")
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .tracking(0.5)
                            .foregroundColor(SRTheme.ink)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8)
                    .frame(width: SRTheme.twoColWidth, height: 32)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(vm.stripMetadata ? SRTheme.card : SRTheme.recess.opacity(0.7))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(vm.stripMetadata ? SRTheme.ink : SRTheme.hairlineStrong, lineWidth: vm.stripMetadata ? 1.15 : 0.75)
                    )
                }
                .buttonStyle(.plain)
                .help(vm.stripMetadata
                      ? "Metadados e GPS removidos por padrão (privacidade Proton Mail)"
                      : "A preservar metadados EXIF originais")

                Button {
                    vm.autoZap.toggle()
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(vm.autoZap ? SRTheme.rayVermilion : SRTheme.hairlineStrong)
                            .frame(width: 5.5, height: 5.5)
                        Text("AUTO-ZAP")
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .tracking(0.5)
                            .foregroundColor(vm.autoZap ? SRTheme.ink : SRTheme.inkSoft)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8)
                    .frame(width: SRTheme.twoColWidth, height: 32)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(vm.autoZap ? SRTheme.card : SRTheme.recess.opacity(0.7))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(vm.autoZap ? SRTheme.ink : SRTheme.hairlineStrong, lineWidth: vm.autoZap ? 1.15 : 0.75)
                    )
                }
                .buttonStyle(.plain)
                .help("Disparar automaticamente ao carregar fotos")
            }

            Spacer().frame(height: 16)

            HStack(spacing: 12) {
                ForEach(ShrinkPower.allCases) { power in
                    let isSelected = vm.selectedPower == power
                    Button {
                        vm.selectedPower = power
                    } label: {
                        VStack(spacing: 2) {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(isSelected ? SRTheme.rayVermilion : SRTheme.hairlineStrong)
                                    .frame(width: 5, height: 5)
                                Text(power.title.uppercased())
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .tracking(0.6)
                                    .foregroundColor(isSelected ? SRTheme.ink : SRTheme.inkSoft)
                            }
                            Text(power.pixelLabel)
                                .font(.system(size: 8.5, design: .monospaced))
                                .foregroundColor(SRTheme.inkMuted)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(isSelected ? SRTheme.card : SRTheme.recess.opacity(0.85))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(isSelected ? SRTheme.ink : SRTheme.hairlineStrong, lineWidth: isSelected ? 1.25 : 0.75)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer().frame(height: 14)
        }
        .padding(.horizontal, SRTheme.margin)
        .frame(height: 120)
    }

    // MARK: - Bottom Telemetry (C1–C2) + Vermilion ZAP! Trigger (C3–C4) · 60 pt = 3×20

    private var triggerDeck: some View {
        HStack(spacing: SRTheme.gutter) {
            VStack(alignment: .leading, spacing: 2) {
                if vm.items.isEmpty {
                    Text("VAPORIZADO")
                        .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                        .tracking(0.9)
                        .foregroundColor(SRTheme.inkMuted)
                    Text(vm.lifetimePhotosZapped == 0
                         ? "Pronto"
                         : "\(ByteFormat.string(vm.lifetimeBytesSaved)) · \(vm.lifetimePhotosZapped)")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundColor(SRTheme.ink)
                        .lineLimit(1)
                } else {
                    let origStr = ByteFormat.string(vm.originalTotalBytes)
                    let outStr = ByteFormat.string(vm.currentOutputTotalBytes)
                    Text(vm.allShrunk ? "RESULTADO" : "PREVISÃO")
                        .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                        .tracking(0.9)
                        .foregroundColor(vm.allShrunk ? SRTheme.plasmaMint : SRTheme.inkMuted)
                    HStack(spacing: 4) {
                        Text(origStr)
                            .foregroundColor(SRTheme.inkMuted)
                            .strikethrough(vm.allShrunk)
                        Text("→")
                            .foregroundColor(SRTheme.rayVermilion)
                        Text(vm.allShrunk ? outStr : "~\(outStr)")
                            .foregroundColor(SRTheme.ink)
                            .fontWeight(.bold)
                    }
                    .font(.system(size: 10.5, design: .monospaced))
                    .monospacedDigit()
                    .lineLimit(1)
                }
            }
            .frame(width: SRTheme.twoColWidth, alignment: .leading)

            HStack(spacing: 6) {
                if !vm.items.isEmpty && !vm.allShrunk {
                    Button {
                        vm.clearAll()
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(SRKeycapButtonStyle(isCompact: true))
                    .disabled(vm.isZapping)
                    .help("Limpar lista")
                }

                Button {
                    vm.zapAll()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: vm.isZapping ? "sparkles" : "bolt.fill")
                            .font(.system(size: 11, weight: .bold))
                        Text(vm.isZapping ? "ZAP…" : (vm.allShrunk ? "RE-ZAP!" : "ZAP!"))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(SRZapTriggerButtonStyle())
                .disabled(vm.items.isEmpty || vm.isZapping)
                .keyboardShortcut(.return, modifiers: .command)
                .help("Disparar o Shrink Ray (⌘↩)")
            }
            .frame(width: SRTheme.twoColWidth)
        }
        .padding(.horizontal, SRTheme.margin)
        .frame(height: 60)
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        let group = DispatchGroup()
        let lock = NSLock()
        var urls: [URL] = []

        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    lock.lock(); urls.append(url); lock.unlock()
                } else if let url = item as? URL {
                    lock.lock(); urls.append(url); lock.unlock()
                }
            }
        }
        group.notify(queue: .main) {
            vm.addImageURLs(urls)
        }
        return true
    }
}

// MARK: - Individual Target Row with Laser Sweep & Physical Shrink Bounce

private struct ShrinkTargetRow: View {
    let item: ShrinkItem
    let power: ShrinkPower
    let onRemove: () -> Void
    @State private var sweepProgress: CGFloat = -0.2

    var body: some View {
        let rowContent = HStack(spacing: 10) {
            // Miniatura com encolhimento físico real quando atingida pelo raio!
            ZStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(SRTheme.recess)
                    .frame(width: 44, height: 44)
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(SRTheme.hairlineStrong, lineWidth: 0.75)
                    )

                if let img = item.previewImage {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 42, height: 42)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .scaleEffect(item.status == .shrunk ? 0.78 : (item.status == .zapping ? 0.62 : 1.0))
                        .animation(.spring(response: 0.34, dampingFraction: 0.56), value: item.status)
                } else {
                    Image(systemName: "photo")
                        .foregroundColor(SRTheme.inkMuted)
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(item.fileName)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(SRTheme.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)

                HStack(spacing: 6) {
                    Text(ByteFormat.string(item.originalBytes))
                        .foregroundColor(SRTheme.inkMuted)
                        .strikethrough(item.status == .shrunk && !item.keptOriginal)

                    if item.status == .shrunk, let outBytes = item.outputBytes, let w = item.outputWidth, let h = item.outputHeight {
                        if item.keptOriginal {
                            Text("· já leve (mantida)")
                                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                .foregroundColor(SRTheme.rayAmber)
                            Text("· \(w)×\(h)")
                                .foregroundColor(SRTheme.inkMuted)
                        } else {
                            Text("→")
                                .foregroundColor(SRTheme.rayVermilion)
                            Text(ByteFormat.string(outBytes))
                                .foregroundColor(SRTheme.ink)
                                .fontWeight(.semibold)
                            if let pct = item.reductionPercent, pct > 0 {
                                Text("−\(pct)%")
                                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                    .foregroundColor(SRTheme.plasmaMint)
                            }
                            Text("· \(w)×\(h)")
                                .foregroundColor(SRTheme.inkMuted)
                        }
                    } else if case .failed(let msg) = item.status {
                        Text(msg)
                            .foregroundColor(SRTheme.rayVermilion)
                            .lineLimit(1)
                    } else {
                        Text("· \(item.originalWidth)×\(item.originalHeight)")
                            .foregroundColor(SRTheme.inkMuted)
                        if item.isAlreadySmall(for: power) {
                            Text("· já leve")
                                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                .foregroundColor(SRTheme.rayAmber)
                        }
                    }
                }
                .font(.system(size: 10.5, design: .monospaced))
                .monospacedDigit()
                .lineLimit(1)
            }

            Spacer(minLength: 4)

            if item.status == .shrunk {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 14))
                    .foregroundColor(SRTheme.plasmaMint)
                    .help("Pronta — arrasta esta linha para o Proton Mail")
            } else if item.status == .zapping {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 13))
                    .foregroundColor(SRTheme.rayVermilion)
            } else {
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundColor(SRTheme.inkMuted)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(SRTheme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    item.status == .zapping ? SRTheme.rayVermilion : SRTheme.hairlineStrong,
                    lineWidth: item.status == .zapping ? 1.25 : 0.75
                )
        )
        .overlay {
            // Feixe laser horizontal a varrer a linha durante o disparo!
            if item.status == .zapping {
                GeometryReader { geo in
                    LinearGradient(
                        colors: [.clear, SRTheme.rayAmber.opacity(0.65), SRTheme.rayVermilion, .white, SRTheme.rayVermilion, .clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: 52)
                    .offset(x: sweepProgress * geo.size.width)
                    .onAppear {
                        sweepProgress = -0.2
                        withAnimation(.easeInOut(duration: 0.22)) {
                            sweepProgress = 1.05
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .allowsHitTesting(false)
            }
        }

        if let outputURL = item.outputURL, item.status == .shrunk {
            rowContent
                .draggable(outputURL)
        } else {
            rowContent
        }
    }
}

/// Relâmpago óptico breve que percorre a câmara no disparo do raio.
private struct ChamberLaserOverlay: View {
    @State private var flashOpacity: Double = 0.32

    var body: some View {
        Rectangle()
            .fill(
                RadialGradient(
                    colors: [SRTheme.rayVermilion.opacity(0.35), SRTheme.rayAmber.opacity(0.12), .clear],
                    center: .center,
                    startRadius: 10,
                    endRadius: 240
                )
            )
            .opacity(flashOpacity)
            .onAppear {
                withAnimation(.easeOut(duration: 0.24)) {
                    flashOpacity = 0.0
                }
            }
    }
}
