import SwiftUI

struct MenuView: View {
    @Bindable var model: TactoController
    let stats: StatsStore

    private var selectedPack: PackInfo? { PackCatalog.info(model.profile) }
    private var accent: Color { Color(hex: selectedPack?.color ?? PackCatalog.info(PackCatalog.fallback)?.color ?? "808080") }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            header
            if model.inputStatus == .needsPermission || model.inputStatus == .unavailable { permissionCard }
            if model.audioUnavailable {
                notice("La salida de audio no está disponible. Prueba a cambiarla en Ajustes del Sistema.", icon: "speaker.slash")
            }
            volumeControl
            switchPicker
            Divider()
            footer
        }
        .padding(16)
        .frame(width: 368)
        .tint(accent)
        .onAppear { model.refreshInput() }
    }

    private var header: some View {
        HStack(spacing: 11) {
            Image(systemName: "keyboard")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 38, height: 38)
                .background(accent.opacity(0.16), in: .rect(cornerRadius: 11))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text("Clack")
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                Text(statusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if isActive {
                    TimelineView(.everyMinute) { _ in
                        Text("Hoy: \(stats.today.keys.formatted()) pulsaciones")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer()
            Toggle("Activar sonido de teclado", isOn: $model.enabled)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }

    private var isActive: Bool {
        model.enabled && model.inputStatus == .listening && model.pauseSummary == nil && model.volume > 0
    }

    private var statusText: String {
        if let reason = model.pauseSummary { return "En pausa · \(reason)" }
        if !model.enabled { return "Desactivado" }
        return switch model.inputStatus {
        case .listening: model.volume > 0 ? "Activo" : "Sin volumen"
        case .paused: "En pausa"
        case .needsPermission: "Permiso pendiente"
        case .unavailable: "Escucha interrumpida"
        }
    }

    private var permissionCard: some View {
        let authorized = model.inputStatus == .unavailable
        return VStack(alignment: .leading, spacing: 9) {
            Label(authorized ? "Escucha interrumpida" : "Monitorización de entrada", systemImage: "lock.shield")
                .font(.subheadline.weight(.semibold))
            Text(authorized
                 ? "macOS reconoce el permiso. Reintenta la escucha o vuelve a abrir Clack."
                 : "Activa esta copia de Clack en Ajustes. Si macOS ofrece salir y volver a abrir, acepta.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(authorized ? "Reintentar" : "Solicitar permiso") {
                    if authorized { model.retryInput() } else { model.requestAccess() }
                }
                    .buttonStyle(.borderedProminent)
                Button("Abrir Ajustes") { model.openInputSettings() }
                    .buttonStyle(.bordered)
            }
            .controlSize(.small)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.05), in: .rect(cornerRadius: 10))
    }

    private var switchPicker: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Switches")
                        .font(.subheadline.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    ForEach(PackCatalog.bundled) { pack in
                        SwitchRow(model: model, pack: pack).id(pack.id)
                    }
                }
            }
            .frame(height: 306)
            .onAppear { proxy.scrollTo(model.profile) }
        }
    }

    private var volumeControl: some View {
        let display = model.volume.formatted(.percent.precision(.fractionLength(0)))
        return VStack(spacing: 8) {
            Picker("Nivel de volumen", selection: Binding {
                VolumePreset.matching(model.volume)
            } set: { preset in
                if let preset { model.volume = preset.value }
            }) {
                ForEach(VolumePreset.allCases, id: \.self) { preset in
                    Text(preset.title).tag(Optional(preset))
                        .help(preset.value.formatted(.percent))
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            HStack(spacing: 10) {
                Text("Volumen")
                    .font(.caption)
                    .frame(width: 90, alignment: .leading)
                    .accessibilityHidden(true)
                Slider(value: Binding(get: { model.volume }, set: setSliderVolume), in: 0...1, step: 0.01) {
                    Text("Volumen")
                }
                .labelsHidden()
                .accessibilityValue(display)
                Text(display)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 48, alignment: .trailing)
                    .accessibilityHidden(true)
            }
        }
        .controlSize(.small)
    }

    private func setSliderVolume(_ volume: Double) {
        let previous = model.volume
        model.volume = volume
        let crossedMark = [0.0, 0.5, 1.0].contains { mark in
            (previous < mark && volume >= mark) || (previous > mark && volume <= mark)
        }
        if crossedMark {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
    }

    private var footer: some View {
        HStack {
            Toggle("Clics de ratón y trackpad", isOn: $model.clicks)
                .toggleStyle(.checkbox)
                .font(.caption)
            Spacer()
            SettingsLink { Text("Ajustes…") }
                .buttonStyle(ActivateSettingsButtonStyle())
                .font(.caption)
                .keyboardShortcut(",", modifiers: .command)
            Button("Salir") { NSApplication.shared.terminate(nil) }
                .buttonStyle(.borderless)
                .font(.caption)
                .keyboardShortcut("q", modifiers: .command)
        }
        .controlSize(.small)
    }

    private func notice(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(0.05), in: .rect(cornerRadius: 8))
    }
}

struct SwitchRow: View {
    let model: TactoController
    let pack: PackInfo

    var body: some View {
        let selected = model.profile == pack.id
        let playing = model.previewing == pack.id
        let color = Color(hex: pack.color)

        return HStack(spacing: 3) {
            Button {
                model.profile = pack.id
            } label: {
                HStack(spacing: 9) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(color.opacity(0.24))
                            .frame(width: 27, height: 27)
                        RoundedRectangle(cornerRadius: 4)
                            .strokeBorder(color, lineWidth: 1.4)
                            .frame(width: 15, height: 14)
                            .offset(y: -1)
                        Capsule()
                            .fill(color)
                            .frame(width: 9, height: 1.4)
                            .offset(y: 8)
                    }
                    .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(pack.title)
                            .font(.subheadline.weight(.semibold))
                        Text(pack.detail)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    if selected {
                        Image(systemName: "checkmark")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(color)
                            .accessibilityHidden(true)
                    }
                }
                .frame(minHeight: 34)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])

            Button {
                model.preview(pack.id)
            } label: {
                Image(systemName: playing ? "stop.fill" : "play.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .foregroundStyle(playing ? color : .secondary)
            .help(playing ? "Detener muestra" : "Escuchar muestra")
            .accessibilityLabel(playing ? "Detener muestra de \(pack.title)" : "Escuchar muestra de \(pack.title)")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(selected ? color.opacity(0.14) : .primary.opacity(0.035), in: .rect(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(selected ? color.opacity(0.45) : .clear, lineWidth: 1)
                .allowsHitTesting(false)
        }
    }
}

enum VolumePreset: CaseIterable {
    case soft, balanced, loud

    var value: Double {
        switch self {
        case .soft: 0.3
        case .balanced: 0.6
        case .loud: 0.9
        }
    }

    var title: String {
        switch self {
        case .soft: "Suave"
        case .balanced: "Equilibrado"
        case .loud: "Alto"
        }
    }

    static func matching(_ volume: Double) -> Self? {
        allCases.first { preset in
            let tolerance = 0.005
            return (preset.value - tolerance...preset.value + tolerance).contains(volume)
        }
    }
}

private struct ActivateSettingsButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            NSApp.activate()
            configuration.trigger()
        } label: {
            configuration.label
        }
        .buttonStyle(.borderless)
    }
}

private extension Color {
    /// `RRGGBB` hexadecimal, as stored in `pack.json`.
    init(hex: String) {
        let rgb = UInt32(hex, radix: 16) ?? 0x808080
        self.init(
            red: Double(rgb >> 16 & 0xFF) / 255,
            green: Double(rgb >> 8 & 0xFF) / 255,
            blue: Double(rgb & 0xFF) / 255
        )
    }
}
