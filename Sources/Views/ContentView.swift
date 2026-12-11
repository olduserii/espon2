import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var manager: PrinterManager

    var body: some View {
        TabView(selection: $manager.selectedTab) {
            Tab("Главная", systemImage: "printer.fill", value: AppTab.home) {
                HomeView()
            }

            Tab("Печать", systemImage: "doc.viewfinder.fill", value: AppTab.studio) {
                PrintStudioView()
            }
            .badge(manager.items.count)

            Tab("Принтер", systemImage: "wifi", value: AppTab.connect) {
                PrinterConnectView()
            }

            Tab("Сервис", systemImage: "wrench.and.screwdriver.fill", value: AppTab.maintenance) {
                MaintenanceView()
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .alert(
            manager.alertTitle,
            isPresented: Binding(
                get: { manager.alertMessage != nil },
                set: { if !$0 { manager.alertMessage = nil } }
            )
        ) {
            if manager.showOpenSettingsInAlert {
                Button("Открыть Wi-Fi") {
                    manager.copyPasswordAndOpenWiFiSettings()
                    manager.alertMessage = nil
                }
            }
            Button("ОК", role: .cancel) {
                manager.alertMessage = nil
            }
        } message: {
            Text(manager.alertMessage ?? "")
        }
        .sheet(item: $manager.duplexPending) { pending in
            ManualDuplexSheet(pending: pending)
                .environmentObject(manager)
                .presentationDetents([.medium])
        }
    }
}

private struct ManualDuplexSheet: View {
    @EnvironmentObject private var manager: PrinterManager
    let pending: DuplexPendingState

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Image(systemName: "arrow.triangle.2.circlepath.doc.on.clipboard")
                    .font(.system(size: 52))
                    .foregroundStyle(.blue)

                Text("Переверните стопку бумаги")
                    .font(.title2.bold())

                Text("Лицевые (нечётные) страницы напечатаны.\n\n1. Достаньте отпечатанные листы из выходного лотка Epson L3250.\n2. Не меняя порядок листов, переверните стопку чистой стороной к себе и вставьте в задний лоток подачи.\n3. Нажмите «Печатать оборот».")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)

                Spacer()

                HStack(spacing: 12) {
                    Button("Отмена") {
                        manager.duplexPending = nil
                    }
                    .buttonStyle(.glass)

                    Button {
                        manager.continueManualDuplex()
                    } label: {
                        Label("Печатать оборот (\(pending.evenSheetIndices.count) л.)", systemImage: "printer.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                }
                .padding(.horizontal)
            }
            .padding(.top, 28)
            .padding(.bottom, 20)
            .navigationTitle("Двусторонняя печать L3250")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
