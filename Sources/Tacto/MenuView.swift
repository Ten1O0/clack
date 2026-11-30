import SwiftUI

struct MenuView: View {
    @Bindable var model: TactoController

    private var selectedPack: PackInfo? { PackCatalog.info(model.profile) }
    private var accent: Color { Color(hex: selectedPack?.color ?? PackCatalog.info(PackCatalog.fallback)?.color ?? "808080") }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            header
            if model.inputStatus == .needsPermission || model.inputStatus == .unavailable { permissionCard }
            if model.audioUnavailable {
                notice("La salida de audio no está disponible. Prueba a cambiarla en Ajustes del Sistema.", icon: "speaker.slash")
            }
            Picker("Vista de Clack", selection: $model.showsSoundSettings) {
                Text("Perfiles").tag(false)
                Text("Ajustes de sonido").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if !model.showsSoundSettings {
                volumeControl
                switchPicker
            } else {
                soundControls
            }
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
            }
            Spacer()
            Toggle("Activar sonido de teclado", isOn: $model.enabled)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }

    private var statusText: String {
        switch model.inputStatus {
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
                        switchRow(pack).id(pack.id)
                    }
                }
            }
            .frame(height: 306)
            .onAppear { proxy.scrollTo(model.profile) }
        }
    }

    private func switchRow(_ pack: PackInfo) -> some View {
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

    private var soundControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(selectedPack?.title ?? "")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button(model.previewing == model.profile ? "Detener" : "Escuchar ajuste",
                       systemImage: model.previewing == model.profile ? "stop.fill" : "play.fill") {
                    model.preview(model.profile)
                }
                .controlSize(.small)
            }
            volumeControl
            soundSlider("Graves", value: $model.bass, range: -6...6, step: 1, display: decibels(model.bass))
            soundSlider("Brillo", value: $model.treble, range: -6...6, step: 1, display: decibels(model.treble))
            percentSlider("Amplitud estéreo", value: $model.stereoWidth)
                .disabled(model.spatialActive)
                .help(model.spatialActive
                    ? "Con el audio espacial activo, cada tecla ya ocupa su sitio en 3D y la amplitud no se aplica."
                    : "Coloca cada tecla a la izquierda o a la derecha según su posición en el teclado.")
            Picker("Audio espacial", selection: $model.spatialMode) {
                ForEach(SpatialMode.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .help("Sitúa el teclado delante de ti en 3D. En automático, solo con auriculares.")

            Divider().padding(.vertical, 2)

            Picker("Keycaps", selection: $model.tuning.keycaps) {
                ForEach(KeycapWeight.allCases, id: \.self) { weight in
                    Text(weight.title).tag(weight)
                }
            }
            .help("Las teclas gruesas dan más cuerpo al golpe. Las ligeras resaltan el ataque.")

            Picker("Montaje", selection: $model.tuning.mount) {
                ForEach(PlateMount.allCases, id: \.self) { mount in
                    Text(mount.title).tag(mount)
                }
            }
            .help("Las juntas suavizan el golpe. El montaje rígido resalta su nitidez.")

            percentSlider("Espuma", value: $model.tuning.foam)
                .help("Reduce el volumen y las resonancias de la caja.")
            Toggle("Cinta en la PCB (tape mod)", isOn: $model.tuning.tape)
                .toggleStyle(.checkbox)
                .help("Da más presencia a los medios para un golpe más definido.")
            percentSlider("Topes de goma", value: $model.tuning.stops)
                .help("Reduce el volumen del golpe al pulsar. La liberación conserva su nivel.")
            percentSlider("Estabilizadores", value: $model.tuning.stabilizers)
                .help("Atenúa la barra espaciadora, Retorno y Borrar.")

            HStack {
                Text("Ajustes de teclado compartidos")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Restablecer") { model.tuning = KeyboardTuning() }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .disabled(model.tuning == KeyboardTuning())
            }
        }
        .controlSize(.small)
    }

    private var volumeControl: some View {
        percentSlider("Volumen", value: $model.volume, step: 0.01)
    }

    private func percentSlider(_ title: String, value: Binding<Double>, step: Double = 0.05) -> some View {
        soundSlider(title, value: value, range: 0...1, step: step,
                    display: value.wrappedValue.formatted(.percent.precision(.fractionLength(0))))
    }

    private func soundSlider(
        _ title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double, display: String
    ) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.caption)
                .frame(width: 90, alignment: .leading)
                .accessibilityHidden(true)
            Slider(value: value, in: range, step: step) { Text(title) }
                .labelsHidden()
                .accessibilityLabel(title)
                .accessibilityValue(display)
            Text(display)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 48, alignment: .trailing)
                .accessibilityHidden(true)
        }
        .controlSize(.small)
    }

    private func decibels(_ value: Double) -> String {
        let rounded = Int(value.rounded())
        return "\(rounded > 0 ? "+" : "")\(rounded) dB"
    }

    private var footer: some View {
        HStack {
            Toggle("Clics de ratón y trackpad", isOn: $model.clicks)
                .toggleStyle(.checkbox)
                .font(.caption)
            Spacer()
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
