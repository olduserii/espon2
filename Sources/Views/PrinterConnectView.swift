import SwiftUI

struct PrinterConnectView: View {
    @EnvironmentObject private var manager: PrinterManager
    @State private var showQRScanner = false
    @State private var showGuide = false

    var body: some View {
        NavigationStack {
            ZStack {
                EcoBackdrop()

                ScrollView {
                    VStack(spacing: 18) {
                        wifiDirectCard
                        discoveredPrintersCard
                        manualAndProtocolCard
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 32)
                }
            }
            .navigationTitle("Принтер L3250")
            .sheet(isPresented: $showQRScanner) {
                QRScannerSheet { payload in
                    if let parsed = WiFiDirectConfig.parseQRCode(payload) {
                        manager.wifiDirectConfig = parsed
                        manager.log(.ok, "QR распознан: SSID «\(parsed.ssid)»")
                        manager.connectWiFiDirectOneTap()
                    } else {
                        manager.presentAlert(title: "QR не распознан", message: "Отсканируйте именно QR-код подключения Wi-Fi с листа настроек Epson L3250.")
                    }
                }
            }
        }
    }

    private var wifiDirectCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                EcoSectionTitle(title: "Wi-Fi Direct (192.168.223.1)", icon: "wifi.router.fill")
                if manager.isOnWiFiDirectSubnet {
                    Text("Активно")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.green)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .ecoGlassCapsule(tint: .green.opacity(0.20))
                }
            }

            HStack(spacing: 8) {
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .foregroundStyle(.blue)
                Text("4G/5G отключать не нужно: все сокеты печати привязаны напрямую к Wi-Fi интерфейсу iPhone.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(10)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))

            VStack(spacing: 10) {
                TextField("SSID (DIRECT-xxxx-L3250 Series)", text: $manager.wifiDirectConfig.ssid)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(12)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))

                HStack {
                    TextField("Пароль Wi-Fi Direct (8 цифр)", text: $manager.wifiDirectConfig.password)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button {
                        showQRScanner = true
                    } label: {
                        Image(systemName: "qrcode.viewfinder")
                            .font(.title3)
                    }
                }
                .padding(12)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
            }

            HStack(spacing: 10) {
                Button {
                    manager.connectWiFiDirectOneTap()
                } label: {
                    Label("Подключиться", systemImage: "bolt.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)

                Button {
                    manager.copyPasswordAndOpenWiFiSettings()
                } label: {
                    Label("Настройки Wi-Fi", systemImage: "gear")
                }
                .buttonStyle(.glass)
            }

            DisclosureGroup("Как узнать пароль Wi-Fi Direct на Epson L3250", isExpanded: $showGuide) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("1. Включите принтер и положите лист A4 в задний лоток.")
                    Text("2. Если индикатор Wi-Fi Direct не горит — одновременно нажмите и удерживайте кнопки Wi-Fi и «i» (~3 сек).")
                    Text("3. Чтобы распечатать лист с паролем и QR-кодом — удерживайте кнопку «i» 7 секунд.")
                    Text("4. Отсканируйте QR-код кнопкой выше или введите SSID и пароль. После подключения к сети принтера адрес всегда 192.168.223.1.")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 6)
            }
            .font(.subheadline.weight(.medium))
        }
        .padding(16)
        .ecoGlassCard(cornerRadius: 24)
    }

    private var discoveredPrintersCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                EcoSectionTitle(title: "Найденные принтеры", icon: "magnifyingglass")
                Button {
                    Task { await manager.quickDiscoveryAndConnect(silent: false) }
                } label: {
                    if case .searching = manager.connectionState {
                        ProgressView()
                    } else {
                        Text("Сканировать")
                            .font(.caption.weight(.semibold))
                    }
                }
                .buttonStyle(.glass)
            }

            if manager.discoveredPrinters.isEmpty {
                Text("Принтеры пока не обнаружены. Подключитесь к сети Wi-Fi Direct принтера или к домашнему Wi-Fi роутеру и нажмите «Сканировать».")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(manager.discoveredPrinters) { printer in
                    Button {
                        manager.selectPrinter(printer)
                    } label: {
                        HStack {
                            Image(systemName: printer.isWiFiDirect ? "wifi.router" : "printer.fill")
                                .font(.title3)
                                .foregroundStyle(.blue)
                                .frame(width: 34)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(printer.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text("\(printer.host) • \(printer.source)" + (printer.latencyMs.map { " • \($0) мс" } ?? ""))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if manager.activePrinter?.host == printer.host {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                            }
                        }
                        .padding(12)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(16)
        .ecoGlassCard(cornerRadius: 24)
    }

    private var manualAndProtocolCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            EcoSectionTitle(title: "IP и протокол печати", icon: "network")

            HStack(spacing: 10) {
                TextField("192.168.223.1", text: $manager.manualIP)
                    .keyboardType(.numbersAndPunctuation)
                    .autocorrectionDisabled()
                    .padding(12)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))

                Button("Подключить") {
                    Task { await manager.connectManually(ip: manager.manualIP) }
                }
                .buttonStyle(.glassProminent)
            }

            Picker("Транспорт", selection: $manager.transport) {
                ForEach(ConnectionTransport.allCases) { t in
                    Text(t.rawValue).tag(t)
                }
            }
            .pickerStyle(.segmented)

            if let ip = manager.currentWiFiIP {
                Text("Текущий Wi-Fi IP iPhone: \(ip)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .ecoGlassCard(cornerRadius: 24)
    }
}
