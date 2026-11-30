import SwiftUI

/// Kind of sound reported by `TactoController.onPlayed`.
enum PlayedSound: Sendable, Equatable {
    case key, click, ding, scroll
}

// Settings sections owned by the audio/input side of the app. The settings window lists them
// inside its tabs; each returns `Section`s meant for a grouped `Form`.

/// "Sonido" tab: volume, EQ, stereo/spatial, output device and per-pack tuning.
struct SoundSettingsSection: View {
    @Bindable var model: TactoController

    private var packTitle: String { PackCatalog.info(model.profile)?.title ?? model.profile }

    var body: some View {
        let outputs = model.outputDevices
        Section("Salida") {
            Picker("Salida", selection: $model.outputDeviceUID) {
                Text("Sistema").tag(String?.none)
                if let uid = model.outputDeviceUID, AudioDevices.resolve(uid: uid, in: outputs) == nil {
                    Text("Dispositivo desconectado (se usa el del sistema)").tag(String?.some(uid))
                }
                ForEach(outputs) { device in
                    Text(device.name).tag(String?.some(device.uid))
                }
            }
            .help("Elige por dónde suena Clack. Si el dispositivo se desconecta, Clack usa la salida del sistema y vuelve a él cuando reaparece.")
        }
        .onAppear { model.refreshOutputDevices() }

        Section("Mezcla") {
            SettingSlider("Volumen", value: $model.volume, step: 0.01, format: .percent)
            SettingSlider("Graves", value: $model.bass, range: -6...6, step: 1, format: .decibels)
            SettingSlider("Brillo", value: $model.treble, range: -6...6, step: 1, format: .decibels)
        }

        Section("Espacio") {
            SettingSlider("Amplitud estéreo", value: $model.stereoWidth, format: .percent)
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
        }

        Section {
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
            SettingSlider("Espuma", value: $model.tuning.foam, format: .percent)
                .help("Reduce el volumen y las resonancias de la caja.")
            Toggle("Cinta en la PCB (tape mod)", isOn: $model.tuning.tape)
                .help("Da más presencia a los medios para un golpe más definido.")
            SettingSlider("Topes de goma", value: $model.tuning.stops, format: .percent)
                .help("Reduce el volumen del golpe al pulsar. La liberación conserva su nivel.")
            SettingSlider("Estabilizadores", value: $model.tuning.stabilizers, format: .percent)
                .help("Atenúa la barra espaciadora, Retorno y Borrar.")
        } header: {
            HStack {
                Text("Afinado de \(packTitle)")
                Spacer()
                Button(model.previewing == model.profile ? "Detener" : "Escuchar",
                       systemImage: model.previewing == model.profile ? "stop.fill" : "play.fill") {
                    model.preview(model.profile)
                }
                .controlSize(.small)
            }
        } footer: {
            HStack {
                Text("Cada switch guarda su propio afinado.")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Aplicar a todos") { model.applyTuningToAllPacks() }
                    .help("Copia este afinado a todos los switches.")
                Button("Restablecer") { model.tuning = KeyboardTuning() }
                    .disabled(model.tuning == KeyboardTuning())
            }
            .controlSize(.small)
        }
    }
}

/// "General" tab, input part: synthetic input, modifier keys, Return bell and scroll sounds.
struct InputSettingsSection: View {
    @Bindable var model: TactoController

    var body: some View {
        Section("Teclado") {
            Toggle("Sonido en teclas modificadoras", isOn: $model.modifierSounds)
                .help("Shift, Control, Opción, Comando, Fn y Bloq Mayús.")
            Toggle("Ignorar pulsaciones simuladas por otras apps", isOn: $model.ignoreSynthetic)
                .help("Expansores de texto, macros o control remoto no hacen sonar el teclado.")
            Toggle("Campanilla al pulsar Retorno", isOn: $model.returnDing)
                .help("Suena una campanilla de máquina de escribir además del switch.")
        }
        Section("Ratón y trackpad") {
            Toggle("Clics de ratón y trackpad", isOn: $model.clicks)
            Toggle("Sonido al desplazar", isOn: $model.scrollSounds)
                .help("Un tic suave por cada paso de la rueda o del desplazamiento en el trackpad.")
        }
    }
}

/// "Suspensión" tab: automatic pause triggers.
struct SleepSettingsSection: View {
    @Bindable var model: TactoController

    var body: some View {
        Section {
            Toggle("Cuando el Mac está silenciado", isOn: $model.triggerSettings.muted)
            Toggle("Mientras el micrófono está en uso", isOn: $model.triggerSettings.microphone)
                .help("Llamadas, videoconferencias o dictado.")
            Toggle("En apps a pantalla completa", isOn: $model.triggerSettings.fullScreen)
                .help("Juegos, vídeos o presentaciones.")
            Toggle("Con un modo de Concentración", isOn: focusBinding)
                .disabled(!FocusStatus.canRequest)
                .help(FocusStatus.canRequest
                    ? "Clack necesita tu permiso para saber si hay un modo de Concentración activo."
                    : "Esta versión de Clack no puede leer el modo de Concentración.")
            if model.focusUnavailable {
                Text("macOS no ha permitido a Clack leer el modo de Concentración. Puedes concederlo en Ajustes del Sistema → Privacidad y seguridad → Concentración.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Pausar automáticamente")
        } footer: {
            if let reason = model.pauseSummary {
                Text("Ahora en pausa: \(reason).")
                    .foregroundStyle(.secondary)
            }
        }

        Section {
            if model.triggerSettings.excludedApps.isEmpty {
                Text("Ninguna app excluida.")
                    .foregroundStyle(.secondary)
            }
            ForEach(model.triggerSettings.excludedApps, id: \.self) { bundleID in
                HStack {
                    Text(Self.appName(bundleID))
                    Spacer()
                    Button("Quitar", systemImage: "minus.circle") { model.removeExcludedApp(bundleID: bundleID) }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("Quitar \(Self.appName(bundleID)) de la lista")
                }
            }
            Button("Añadir app…", systemImage: "plus") { chooseApps() }
        } header: {
            Text("Silencio en estas apps")
        } footer: {
            Text("Clack no suena mientras una de estas apps está en primer plano.")
                .foregroundStyle(.secondary)
        }
    }

    private var focusBinding: Binding<Bool> {
        Binding(
            get: { model.triggerSettings.focus },
            set: { on in
                if on { model.enableFocusTrigger() } else { model.triggerSettings.focus = false }
            }
        )
    }

    private func chooseApps() {
        let panel = NSOpenPanel()
        panel.title = "Elige las apps en las que Clack no debe sonar"
        panel.prompt = "Añadir"
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            if let bundleID = Bundle(url: url)?.bundleIdentifier { model.addExcludedApp(bundleID: bundleID) }
        }
    }

    static func appName(_ bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }
}

/// A labelled slider with its value shown at the trailing edge.
struct SettingSlider: View {
    enum ValueFormat { case percent, decibels }

    let title: String
    @Binding var value: Double
    var range: ClosedRange<Double> = 0...1
    var step: Double = 0.05
    let format: ValueFormat

    init(
        _ title: String, value: Binding<Double>, range: ClosedRange<Double> = 0...1,
        step: Double = 0.05, format: ValueFormat
    ) {
        self.title = title
        _value = value
        self.range = range
        self.step = step
        self.format = format
    }

    private var display: String {
        switch format {
        case .percent:
            return value.formatted(.percent.precision(.fractionLength(0)))
        case .decibels:
            let rounded = Int(value.rounded())
            return "\(rounded > 0 ? "+" : "")\(rounded) dB"
        }
    }

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 10) {
                Slider(value: $value, in: range, step: step) { Text(title) }
                    .labelsHidden()
                    .accessibilityValue(display)
                Text(display)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 48, alignment: .trailing)
                    .accessibilityHidden(true)
            }
        }
    }
}
