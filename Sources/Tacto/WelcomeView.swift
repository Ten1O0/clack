import SwiftUI

// Use the State property wrapper with the Command Line Tools.
private typealias ViewState<Value> = SwiftUI.State<Value>

struct WelcomeView: View {
    private enum Step: Int, CaseIterable {
        case permission, sound, shortcuts

        var title: String {
            switch self {
            case .permission: "Monitorización de entrada"
            case .sound: "Elige tu switch"
            case .shortcuts: "Atajo y arranque"
            }
        }
    }

    let model: TactoController
    let services: AppServices
    let close: () -> Void
    @ViewState private var step: Step = .permission

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Paso \(step.rawValue + 1) de \(Step.allCases.count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(step.title)
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
            }

            Group {
                switch step {
                case .permission:
                    permissionStep
                case .sound:
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(PackCatalog.bundled.prefix(6)) { pack in
                                SwitchRow(model: model, pack: pack)
                            }
                        }
                    }
                case .shortcuts:
                    Form {
                        ShortcutAndLoginSection(services: services)
                    }
                    .formStyle(.grouped)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            HStack {
                if let previous = Step(rawValue: step.rawValue - 1) {
                    Button("Atrás") { step = previous }
                }
                Spacer()
                if let next = Step(rawValue: step.rawValue + 1) {
                    Button("Siguiente") { step = next }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Empezar") {
                        services.completeWelcome()
                        close()
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(24)
        .frame(width: 500, height: 440)
    }

    private var permissionStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Concede el permiso de monitorización de entrada para que Clack pueda reproducir sonidos mientras escribes.")
            Label(permissionStatus, systemImage: model.inputStatus == .listening ? "checkmark.circle" : "lock.shield")
                .foregroundStyle(.secondary)
            HStack {
                Button("Solicitar permiso") { model.requestAccess() }
                    .disabled(model.inputStatus == .listening)
                Button("Abrir Ajustes") { model.openInputSettings() }
            }
        }
    }

    private var permissionStatus: String {
        switch model.inputStatus {
        case .listening: "Permiso concedido"
        case .needsPermission: "Permiso pendiente"
        case .unavailable: "Escucha interrumpida"
        case .paused: "Escucha en pausa"
        }
    }
}
