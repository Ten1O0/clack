import SwiftUI

struct SettingsView: View {
    let model: TactoController
    let services: AppServices

    var body: some View {
        TabView {
            Form {
                InputSettingsSection(model: model)
                ShortcutAndLoginSection(services: services)
                Section {
                    Button("Mostrar bienvenida") { services.showWelcome?() }
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("General", systemImage: "gearshape") }

            Form {
                SoundSettingsSection(model: model)
            }
            .formStyle(.grouped)
            .tabItem { Label("Sonido", systemImage: "slider.horizontal.3") }

            Form {
                SleepSettingsSection(model: model)
            }
            .formStyle(.grouped)
            .tabItem { Label("Suspensión", systemImage: "moon.zzz") }

            StatsView(store: services.stats)
                .tabItem { Label("Estadísticas", systemImage: "chart.bar") }
        }
        .frame(width: 550, height: 470)
        .onAppear { NSApp.activate() }
    }
}

struct ShortcutAndLoginSection: View {
    @Bindable var services: AppServices

    var body: some View {
        Section("Atajo y arranque") {
            Picker("Atajo para activar/desactivar", selection: $services.hotkey) {
                ForEach(HotkeyChoice.allCases, id: \.self) { choice in
                    Text(choice.title).tag(choice)
                }
            }
            if services.hotkeyUnavailable {
                Text("Ese atajo lo usa otra app")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Toggle("Abrir Clack al iniciar sesión", isOn: Binding {
                services.loginItemEnabled
            } set: { enabled in
                services.setLoginItemEnabled(enabled)
            })
            if services.loginItemUpdateFailed {
                Text("No se pudo actualizar el inicio de sesión.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if services.loginItemNeedsApproval {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Apruébalo en Ajustes del Sistema → General → Ítems de inicio")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Abrir Ajustes del Sistema") { LoginItem.openSettings() }
                }
            }
        }
        .onAppear { services.refreshLoginItem() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            services.refreshLoginItem()
        }
    }
}
