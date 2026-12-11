import SwiftUI

struct MaintenanceView: View {
    @EnvironmentObject private var manager: PrinterManager
    @State private var showWebConfig = false
    @State private var confirmCleaning = false

    var body: some View {
        NavigationStack {
            ZStack {
                EcoBackdrop()

                ScrollView {
                    VStack(spacing: 18) {
                        serviceToolsCard
                        logsCard
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 32)
                }
            }
            .navigationTitle("Сервис L3250")
            .sheet(isPresented: $showWebConfig) {
                WebConfigSheet(host: manager.activePrinter?.host ?? manager.manualIP)
            }
            .confirmationDialog(
                "Запустить прочистку печатающей головки Epson L3250?",
                isPresented: $confirmCleaning,
                titleVisibility: .visible
            ) {
                Button("Запустить прочистку (CH)") {
                    manager.runHeadCleaning()
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Операция расходует немного чернил и занимает ~1–2 минуты. Не выключайте принтер во время прочистки.")
            }
        }
    }

    private var serviceToolsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            EcoSectionTitle(title: "Обслуживание EcoTank L3250", icon: "wrench.and.screwdriver.fill")

            serviceRow(
                title: "Проверка дюз (Nozzle Check)",
                subtitle: "Нативная команда ESC/P REMOTE1 `NC`",
                icon: "waveform.path.ecg",
                tint: .blue
            ) {
                manager.runNozzleCheck()
            }

            serviceRow(
                title: "Прочистка головки (Head Cleaning)",
                subtitle: "Нативная команда ESC/P REMOTE1 `CH`",
                icon: "drop.triangle.fill",
                tint: .cyan
            ) {
                confirmCleaning = true
            }

            serviceRow(
                title: "Тестовая страница CMYK",
                subtitle: "Проверка цветных каналов и чёткости",
                icon: "paintpalette.fill",
                tint: .orange
            ) {
                manager.printTestPageDirectly()
            }

            serviceRow(
                title: "WebConfig принтера (браузер)",
                subtitle: "Статус, прошивка, Wi-Fi настройки (\(manager.activePrinter?.host ?? manager.manualIP))",
                icon: "safari.fill",
                tint: .indigo
            ) {
                showWebConfig = true
            }
        }
        .padding(16)
        .ecoGlassCard(cornerRadius: 24)
    }

    private func serviceRow(title: String, subtitle: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(tint)
                    .frame(width: 40, height: 40)
                    .background(tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.tertiary)
            }
            .padding(12)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }

    private var logsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                EcoSectionTitle(title: "Журнал протокола", icon: "terminal.fill")
                Button {
                    let dump = manager.logs.map { "[\($0.timestamp.formatted(date: .omitted, time: .standard))] [\($0.level.rawValue)] \($0.message)" }.joined(separator: "\n")
                    UIPasteboard.general.string = dump
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(.glass)

                Button {
                    manager.clearLogs()
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.glass)
            }

            if manager.logs.isEmpty {
                Text("Журнал пуст.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(manager.logs.prefix(40)) { entry in
                        HStack(alignment: .top, spacing: 6) {
                            Text(entry.level.rawValue)
                                .font(.caption2.monospaced().bold())
                                .foregroundStyle(logColor(entry.level))
                                .frame(width: 34, alignment: .leading)
                            Text(entry.message)
                                .font(.caption.monospaced())
                                .foregroundStyle(.primary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(12)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
            }
        }
        .padding(16)
        .ecoGlassCard(cornerRadius: 24)
    }

    private func logColor(_ level: PrintJobLog.Level) -> Color {
        switch level {
        case .ok: return .green
        case .warn: return .orange
        case .error: return .red
        case .info: return .blue
        }
    }
}
