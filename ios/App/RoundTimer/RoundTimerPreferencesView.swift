import SwiftUI
import UIKit

struct RoundTimerPreferencesView: View {
    @Environment(RoundTimerController.self) private var timer
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var changingAlerts = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Звук", isOn: Binding(get: { timer.preferences.soundEnabled }, set: { timer.setSoundEnabled($0) }))
                    Toggle("Вибрация", isOn: Binding(get: { timer.preferences.hapticsEnabled }, set: { timer.setHapticsEnabled($0) }))
                    Toggle("Сигнал за 3 секунды", isOn: Binding(get: { timer.preferences.warningsEnabled }, set: { timer.setWarningsEnabled($0) }))
                } header: {
                    Text("Сигналы")
                } footer: {
                    Text("Предупреждение перед сменой этапа звучит и ощущается при открытом приложении.")
                }
                Section {
                    Toggle("Оставлять экран включённым",
                           isOn: Binding(get: { timer.preferences.keepAwakeEnabled }, set: { timer.setKeepAwakeEnabled($0) }))
                } footer: {
                    Text("Экран остаётся включённым, пока открыт работающий таймер.")
                }
                Section {
                    Toggle("Сигналы при блокировке", isOn: Binding(
                        get: { timer.preferences.lockScreenAlertsEnabled },
                        set: { enabled in
                            changingAlerts = true
                            Task {
                                _ = await timer.setLockScreenAlertsEnabled(enabled)
                                changingAlerts = false
                            }
                        }
                    ))
                    .disabled(changingAlerts)
                    if let issue = timer.lockScreenAlertsIssue {
                        Text(issue).font(.subheadline)
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                            Button("Настройки уведомлений iPhone") { openURL(url) }
                        }
                    }
                } footer: {
                    Text("Уведомления сообщают о смене этапа и финише. Звук и показ зависят от настроек iPhone и режима фокусирования.")
                }
            }
            .navigationTitle("Настройки таймера")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } } }
        }
        .presentationDragIndicator(.visible)
    }
}

struct RoundTimerRestoreView: View {
    var body: some View {
        VStack(spacing: 24) {
            ProgressView("Вход в Matori…")
            RoundTimerHomeEntry()
        }
        .padding(24)
        .frame(maxWidth: 480)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(TrainingStyle.canvas.ignoresSafeArea())
    }
}
