import Foundation
import NetworkExtension
import PDFKit
import PhotosUI
import SwiftUI

@MainActor
final class PrinterManager: ObservableObject {
    @Published var selectedTab: AppTab = .home
    @Published var connectionState: PrinterConnectionState = .disconnected
    @Published var activePrinter: DiscoveredPrinter?
    @Published var discoveredPrinters: [DiscoveredPrinter] = []
    @Published var transport: ConnectionTransport = .raw9100 {
        didSet { UserDefaults.standard.set(transport.rawValue, forKey: Keys.transport) }
    }
    @Published var wifiDirectConfig: WiFiDirectConfig = WiFiDirectConfig() {
        didSet { saveWiFiDirectConfig() }
    }
    @Published var manualIP: String = PrinterTransport.wifiDirectIP
    @Published var currentWiFiIP: String?
    @Published var items: [PrintableItem] = [] {
        didSet {
            clampPreviewIndex()
            schedulePreviewUpdate()
        }
    }
    @Published var settings: PrintSettings = PrintSettings() {
        didSet {
            clampPreviewIndex()
            schedulePreviewUpdate()
        }
    }
    @Published var previewImage: UIImage?
    @Published var previewSheetIndex: Int = 0 {
        didSet { schedulePreviewUpdate() }
    }
    @Published var isBusyConverting: Bool = false
    @Published var duplexPending: DuplexPendingState?
    @Published var logs: [PrintJobLog] = []
    @Published var alertTitle: String = "EcoPrint L3250"
    @Published var alertMessage: String?
    @Published var showOpenSettingsInAlert: Bool = false

    private var previewTask: Task<Void, Never>?
    private var printTask: Task<Void, Never>?
    private var activeSession: PrinterTransport.PrintSession?

    private enum Keys {
        static let lastHost = "ecoprint.lastHost"
        static let transport = "ecoprint.transport"
        static let wifiConfig = "ecoprint.wifiDirectConfig"
    }

    init() {
        if let rawT = UserDefaults.standard.string(forKey: Keys.transport),
           let t = ConnectionTransport(rawValue: rawT) {
            self.transport = t
        }
        if let savedHost = UserDefaults.standard.string(forKey: Keys.lastHost), !savedHost.isEmpty {
            self.manualIP = savedHost
        }
        if let data = UserDefaults.standard.data(forKey: Keys.wifiConfig),
           let cfg = try? JSONDecoder().decode(WiFiDirectConfig.self, from: data) {
            self.wifiDirectConfig = cfg
        }
        refreshWiFiStatus()
        log(.info, "EcoPrint L3250 готов. ESC/P-R (RAW 9100 / LPR 515) привязан к Wi-Fi.")
        Task { await quickDiscoveryAndConnect(silent: true) }
    }

    var isOnWiFiDirectSubnet: Bool {
        currentWiFiIP?.hasPrefix("192.168.223.") == true
    }

    var totalSelectedPages: Int {
        RasterRenderer.collectSelectedPages(items: items, settings: settings).count
    }

    var totalSheetsCount: Int {
        let pages = RasterRenderer.collectSelectedPages(items: items, settings: settings)
        return RasterRenderer.sheetCount(for: pages, settings: settings)
    }

    // MARK: - Lifecycle & Fast Auto-Reconnect

    func handleAppBecameActive() {
        refreshWiFiStatus()
        if !connectionState.isPrinting {
            Task { await quickDiscoveryAndConnect(silent: true) }
        }
    }

    func refreshWiFiStatus() {
        currentWiFiIP = PrinterTransport.currentWiFiNetworkInfo()?.ip
    }

    /// Parallel < 300ms probe for Wi-Fi Direct (192.168.223.1), saved IP, ENPC UDP 3289, and Bonjour.
    func quickDiscoveryAndConnect(silent: Bool = false) async {
        refreshWiFiStatus()
        if !silent {
            connectionState = .searching
            log(.info, "Поиск Epson L3250 (Wi-Fi Direct 192.168.223.1 + ENPC + Bonjour)...")
        }

        let savedHost = UserDefaults.standard.string(forKey: Keys.lastHost)

        // Fast lane: probe 192.168.223.1 and saved host immediately in parallel
        let fastFound: [DiscoveredPrinter] = await withTaskGroup(of: DiscoveredPrinter?.self) { group in
            group.addTask {
                if let ms = await PrinterTransport.probeTCP(host: PrinterTransport.wifiDirectIP, port: 9100, timeout: 0.75) {
                    return DiscoveredPrinter(
                        name: "Epson L3250 (Wi-Fi Direct)",
                        host: PrinterTransport.wifiDirectIP,
                        port: 9100,
                        isWiFiDirect: true,
                        source: "Wi-Fi Direct",
                        latencyMs: ms
                    )
                }
                return nil
            }
            if let savedHost, !savedHost.isEmpty, savedHost != PrinterTransport.wifiDirectIP {
                group.addTask {
                    if let ms = await PrinterTransport.probeTCP(host: savedHost, port: 9100, timeout: 0.75) {
                        return DiscoveredPrinter(
                            name: "Epson L3250 (\(savedHost))",
                            host: savedHost,
                            port: 9100,
                            isWiFiDirect: false,
                            source: "Сохранённый IP",
                            latencyMs: ms
                        )
                    }
                    return nil
                }
            }
            var res: [DiscoveredPrinter] = []
            for await item in group {
                if let item { res.append(item) }
            }
            return res
        }

        if let best = fastFound.sorted(by: { ($0.latencyMs ?? 9999) < ($1.latencyMs ?? 9999) }).first {
            mergeDiscovered(fastFound)
            selectPrinter(best)
            log(.ok, "Мгновенно подключён: \(best.name) (\(best.host), \(best.latencyMs ?? 1) мс)")
            if silent { return }
        }

        // Full network scan (ENPC + Bonjour)
        async let enpcTask = PrinterTransport.discoverENPC(timeout: 1.0)
        async let bonjourTask = PrinterTransport.discoverBonjour(timeout: 1.3)
        let combined = await (enpcTask + bonjourTask)

        var enriched: [DiscoveredPrinter] = []
        for var p in combined {
            if let ms = await PrinterTransport.probeTCP(host: p.host, port: p.port, timeout: 0.8) {
                p.latencyMs = ms
                enriched.append(p)
            }
        }
        mergeDiscovered(enriched)

        if let best = discoveredPrinters.first {
            selectPrinter(best)
            log(.ok, "Найден принтер: \(best.name) (\(best.host)) через \(best.source)")
        } else if !connectionState.isConnected {
            connectionState = .disconnected
            if !silent {
                log(.warn, "Принтер Epson L3250 не найден в текущей Wi-Fi сети.")
            }
        }
    }

    private func mergeDiscovered(_ incoming: [DiscoveredPrinter]) {
        for p in incoming {
            if let idx = discoveredPrinters.firstIndex(where: { $0.host == p.host }) {
                discoveredPrinters[idx] = p
            } else {
                discoveredPrinters.append(p)
            }
        }
        discoveredPrinters.sort { a, b in
            if a.isWiFiDirect != b.isWiFiDirect { return a.isWiFiDirect }
            return (a.latencyMs ?? 9999) < (b.latencyMs ?? 9999)
        }
    }

    func selectPrinter(_ printer: DiscoveredPrinter) {
        activePrinter = printer
        manualIP = printer.host
        UserDefaults.standard.set(printer.host, forKey: Keys.lastHost)
        connectionState = .connected
    }

    func connectManually(ip: String) async {
        let clean = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        connectionState = .connecting
        log(.info, "Проверка \(clean):\(transport.port) по Wi-Fi...")

        if let ms = await PrinterTransport.probeTCP(host: clean, port: transport.port, timeout: 2.2) {
            let p = DiscoveredPrinter(
                name: clean == PrinterTransport.wifiDirectIP ? "Epson L3250 (Wi-Fi Direct)" : "Epson L3250 (\(clean))",
                host: clean,
                port: transport.port,
                isWiFiDirect: clean == PrinterTransport.wifiDirectIP,
                source: "Ручной IP",
                latencyMs: ms
            )
            mergeDiscovered([p])
            selectPrinter(p)
            log(.ok, "Подключено к \(clean) за \(ms) мс")
        } else {
            connectionState = .error("Нет ответа от \(clean):\(transport.port)")
            log(.error, "Нет ответа от \(clean):\(transport.port). Убедитесь, что iPhone подключён к Wi-Fi принтера.")
            presentAlert(
                title: "Принтер не отвечает",
                message: "Не удалось подключиться к \(clean):\(transport.port). Проверьте, что вы подключены к Wi-Fi сети принтера L3250 (DIRECT-...-L3250 Series) или к тому же роутеру.",
                offerSettings: true
            )
        }
    }

    /// 1-Tap Wi-Fi Direct join (uses NEHotspotConfiguration when signed with entitlement, graceful fallback for sideloading).
    func connectWiFiDirectOneTap() {
        let ssid = wifiDirectConfig.ssid.trimmingCharacters(in: .whitespacesAndNewlines)
        let pass = wifiDirectConfig.password.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ssid.isEmpty else {
            presentAlert(title: "Укажите имя сети", message: "Введите SSID сети Epson L3250 (или отсканируйте QR-код с листа настроек принтера).")
            return
        }

        if !pass.isEmpty {
            UIPasteboard.general.string = pass
        }

        let hotspot = pass.isEmpty
            ? NEHotspotConfiguration(ssid: ssid)
            : NEHotspotConfiguration(ssid: ssid, passphrase: pass, isWEP: false)
        hotspot.joinOnce = false

        connectionState = .connecting
        log(.info, "Подключение к Wi-Fi Direct «\(ssid)»...")

        NEHotspotConfigurationManager.shared.apply(hotspot) { [weak self] error in
            Task { @MainActor in
                guard let self else { return }
                if let nsErr = error as NSError? {
                    // Code 13 = alreadyAssociated -> treat as success!
                    if nsErr.domain == NEHotspotConfigurationErrorDomain && nsErr.code == NEHotspotConfigurationError.alreadyAssociated.rawValue {
                        self.log(.ok, "iPhone уже подключён к «\(ssid)»")
                        await self.connectManually(ip: PrinterTransport.wifiDirectIP)
                    } else {
                        self.connectionState = .disconnected
                        self.log(.warn, "NEHotspot недоступен (\(nsErr.localizedDescription)). Пароль скопирован в буфер.")
                        self.presentAlert(
                            title: "Подключитесь в настройках Wi-Fi",
                            message: "Пароль Wi-Fi Direct скопирован в буфер обмена. Откройте Настройки → Wi-Fi, выберите «\(ssid)», вставьте пароль и вернитесь — приложение подключится мгновенно (4G/5G отключать не нужно!).",
                            offerSettings: true
                        )
                    }
                } else {
                    self.log(.ok, "Подключено к Wi-Fi сети «\(ssid)»! Подключаемся к 192.168.223.1...")
                    try? await Task.sleep(nanoseconds: 700_000_000)
                    await self.connectManually(ip: PrinterTransport.wifiDirectIP)
                }
            }
        }
    }

    func copyPasswordAndOpenWiFiSettings() {
        if !wifiDirectConfig.password.isEmpty {
            UIPasteboard.general.string = wifiDirectConfig.password
            log(.info, "Пароль Wi-Fi Direct скопирован в буфер обмена.")
        }
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    // MARK: - Importing Photos, Files, Scans, Web, Clipboard

    func addPhotos(from pickerItems: [PhotosPickerItem]) async {
        guard !pickerItems.isEmpty else { return }
        isBusyConverting = true
        defer { isBusyConverting = false }

        var added = 0
        for (idx, item) in pickerItems.enumerated() {
            if let data = try? await item.loadTransferable(type: Data.self),
               let img = UIImage(data: data) {
                items.append(PrintableItem(title: "Фото \(items.count + 1 + idx)", image: img))
                added += 1
            }
        }
        if added > 0 {
            log(.ok, "Добавлено фотографий: \(added)")
            selectedTab = .studio
        }
    }

    func importFiles(urls: [URL]) async {
        guard !urls.isEmpty else { return }
        isBusyConverting = true
        defer { isBusyConverting = false }

        for url in urls {
            do {
                let item = try await DocumentConverter.shared.convertFile(at: url)
                items.append(item)
                log(.ok, "Импортирован файл: \(item.title) (\(item.pageCount) стр.)")
            } catch {
                log(.error, error.localizedDescription)
                presentAlert(title: "Ошибка импорта", message: error.localizedDescription)
            }
        }
        if !items.isEmpty {
            selectedTab = .studio
        }
    }

    func importIncomingURL(_ url: URL) {
        Task { await importFiles(urls: [url]) }
    }

    func importScannedPages(_ images: [UIImage]) {
        guard !images.isEmpty else { return }
        for (i, img) in images.enumerated() {
            items.append(PrintableItem(title: "Скан \(i + 1)", image: img))
        }
        log(.ok, "Добавлено отсканированных страниц: \(images.count)")
        selectedTab = .studio
    }

    func importWebURL(_ urlString: String) async {
        isBusyConverting = true
        defer { isBusyConverting = false }
        do {
            let item = try await DocumentConverter.shared.convertWebPage(urlString: urlString)
            items.append(item)
            log(.ok, "Веб-страница подготовлена: \(item.title) (\(item.pageCount) стр.)")
            selectedTab = .studio
        } catch {
            log(.error, error.localizedDescription)
            presentAlert(title: "Ошибка веб-печати", message: error.localizedDescription)
        }
    }

    func importFromClipboard() {
        if let img = UIPasteboard.general.image {
            items.append(PrintableItem(title: "Из буфера (изображение)", image: img))
            log(.ok, "Добавлено изображение из буфера обмена")
            selectedTab = .studio
        } else if let str = UIPasteboard.general.string, !str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let doc = DocumentConverter.shared.renderPlainTextToPDF(title: "Буфер обмена", text: str)
            items.append(PrintableItem(title: "Текст из буфера", pdf: doc))
            log(.ok, "Добавлен текст из буфера обмена (\(doc.pageCount) стр.)")
            selectedTab = .studio
        } else {
            presentAlert(title: "Буфер обмена пуст", message: "Скопируйте картинку или текст в любом приложении и нажмите снова.")
        }
    }

    func addTestPageAndOpenStudio() {
        let img = RasterRenderer.makeTestPageImage()
        items.append(PrintableItem(title: "Тестовая страница CMYK", image: img))
        selectedTab = .studio
    }

    func removeItem(_ item: PrintableItem) {
        items.removeAll { $0.id == item.id }
    }

    func clearQueue() {
        items.removeAll()
        previewImage = nil
    }

    func applyPreset(_ preset: PrintSettings, name: String) {
        settings = preset
        log(.info, "Применён пресет: \(name)")
        if !items.isEmpty { selectedTab = .studio }
    }

    // MARK: - Live Debounced Preview

    private func clampPreviewIndex() {
        let count = totalSheetsCount
        if count == 0 {
            previewSheetIndex = 0
        } else if previewSheetIndex >= count {
            previewSheetIndex = count - 1
        }
    }

    private func schedulePreviewUpdate() {
        previewTask?.cancel()
        let currentItems = items
        let currentSettings = settings
        let sheetIdx = previewSheetIndex

        guard !currentItems.isEmpty else {
            previewImage = nil
            return
        }

        previewTask = Task {
            try? await Task.sleep(nanoseconds: 55_000_000)
            guard !Task.isCancelled else { return }
            let rendered: UIImage = await Task.detached(priority: .userInitiated) {
                let pages = RasterRenderer.collectSelectedPages(items: currentItems, settings: currentSettings)
                return RasterRenderer.renderPreviewSheet(sheetIndex: sheetIdx, allPages: pages, settings: currentSettings)
            }.value
            guard !Task.isCancelled else { return }
            self.previewImage = rendered
        }
    }

    // MARK: - ESC/P-R Print Engine Execution

    func startPrintJob() {
        guard !items.isEmpty else {
            presentAlert(title: "Очередь пуста", message: "Добавьте фото или документы для печати.")
            return
        }
        guard !connectionState.isPrinting else { return }

        let targetHost = activePrinter?.host ?? manualIP
        let snapshotSettings = settings
        let pages = RasterRenderer.collectSelectedPages(items: items, settings: snapshotSettings)
        let sheetCount = RasterRenderer.sheetCount(for: pages, settings: snapshotSettings)
        guard sheetCount > 0 else { return }

        // Manual duplex split for Epson L3250 (prints odd sheets first, then guides user to flip stack!)
        if snapshotSettings.manualDuplex && sheetCount > 1 {
            let oddIndices = stride(from: 0, to: sheetCount, by: 2).map { $0 }
            let evenIndices = stride(from: 1, to: sheetCount, by: 2).map { $0 }.reversed().map { $0 }
            launchPrintSheets(
                host: targetHost,
                allPages: pages,
                sheetIndices: oddIndices,
                settings: snapshotSettings,
                jobTitle: items.first?.title ?? "EcoPrint",
                onSuccess: { [weak self] in
                    self?.duplexPending = DuplexPendingState(
                        evenSheetIndices: evenIndices,
                        totalSheets: sheetCount,
                        settingsSnapshot: snapshotSettings
                    )
                }
            )
        } else {
            let allSheetIndices = Array(0..<sheetCount)
            launchPrintSheets(
                host: targetHost,
                allPages: pages,
                sheetIndices: allSheetIndices,
                settings: snapshotSettings,
                jobTitle: items.first?.title ?? "EcoPrint",
                onSuccess: nil
            )
        }
    }

    func continueManualDuplex() {
        guard let pending = duplexPending else { return }
        duplexPending = nil
        let targetHost = activePrinter?.host ?? manualIP
        let pages = RasterRenderer.collectSelectedPages(items: items, settings: pending.settingsSnapshot)
        launchPrintSheets(
            host: targetHost,
            allPages: pages,
            sheetIndices: pending.evenSheetIndices,
            settings: pending.settingsSnapshot,
            jobTitle: "Duplex-Back",
            onSuccess: nil
        )
    }

    func cancelPrintJob() {
        activeSession?.cancel()
        printTask?.cancel()
        connectionState = activePrinter != nil ? .connected : .disconnected
        log(.warn, "Задание печати отменено.")
    }

    private func launchPrintSheets(
        host: String,
        allPages: [SourcePage],
        sheetIndices: [Int],
        settings: PrintSettings,
        jobTitle: String,
        onSuccess: (() -> Void)?
    ) {
        let transportMode = self.transport
        printTask = Task {
            let session = PrinterTransport.PrintSession(host: host, transport: transportMode)
            self.activeSession = session
            defer { self.activeSession = nil }

            do {
                connectionState = .printing(progress: 0.02, status: "Подключение к \(host)...")
                log(.info, "Старт ESC/P-R: \(sheetIndices.count) лист(ов) × \(settings.copies) копий, \(settings.paperSize.shortName), \(settings.quality.shortName) -> \(host)")

                try await session.open()
                let geometry = ESCPRProtocol.computeGeometry(settings: settings)
                let startPacket = ESCPRProtocol.buildJobStart(jobName: jobTitle, settings: settings, geometry: geometry)
                try await session.send(startPacket)

                let totalPhysicalPages = sheetIndices.count * max(1, settings.copies)
                var currentPhysicalIndex = 0

                for copyIdx in 0..<max(1, settings.copies) {
                    for (idxInPass, sheetIndex) in sheetIndices.enumerated() {
                        try Task.checkCancellation()
                        currentPhysicalIndex += 1
                        let pagesRemaining = totalPhysicalPages - currentPhysicalIndex

                        try await session.send(ESCPRProtocol.buildPageStart(pageNumber: currentPhysicalIndex))

                        let pageLabel = "Лист \(currentPhysicalIndex) из \(totalPhysicalPages)" + (settings.copies > 1 ? " (копия \(copyIdx + 1))" : "")

                        try await RasterRenderer.encodeSheetBands(
                            sheetIndex: sheetIndex,
                            allPages: allPages,
                            settings: settings,
                            geometry: geometry,
                            bandHeight: 512
                        ) { bandData, bandFraction in
                            try Task.checkCancellation()
                            if !bandData.isEmpty {
                                try await session.send(bandData)
                            }
                            let overall = (Double(currentPhysicalIndex - 1) + bandFraction) / Double(max(1, totalPhysicalPages))
                            await MainActor.run {
                                self.connectionState = .printing(progress: min(0.98, max(0.03, overall)), status: pageLabel)
                            }
                        }

                        try await session.send(ESCPRProtocol.buildPageEnd(pagesRemaining: pagesRemaining))
                        log(.info, "Отправлен лист \(idxInPass + 1)/\(sheetIndices.count)")
                    }
                }

                connectionState = .printing(progress: 0.99, status: "Завершение задания...")
                try await session.send(ESCPRProtocol.buildJobEnd())
                try await session.finish(jobName: jobTitle)

                connectionState = .connected
                if activePrinter == nil {
                    selectPrinter(DiscoveredPrinter(name: "Epson L3250 (\(host))", host: host, port: transportMode.port, isWiFiDirect: host == PrinterTransport.wifiDirectIP))
                }
                log(.ok, "Печать успешно отправлена на Epson L3250!")
                onSuccess?()
            } catch is CancellationError {
                connectionState = activePrinter != nil ? .connected : .disconnected
            } catch {
                connectionState = .error(error.localizedDescription)
                log(.error, error.localizedDescription)
                presentAlert(
                    title: "Не удалось напечатать",
                    message: error.localizedDescription + "\n\nПроверьте подключение к Wi-Fi сети принтера L3250.",
                    offerSettings: true
                )
            }
        }
    }

    // MARK: - Maintenance Commands (Nozzle Check & Head Cleaning)

    func runNozzleCheck() {
        sendMaintenanceCommand(name: "Проверка дюз (NC)", data: ESCPRProtocol.buildNozzleCheck())
    }

    func runHeadCleaning() {
        sendMaintenanceCommand(name: "Прочистка головки (CH)", data: ESCPRProtocol.buildHeadCleaning())
    }

    func printTestPageDirectly() {
        let testItem = PrintableItem(title: "Тест CMYK L3250", image: RasterRenderer.makeTestPageImage())
        let host = activePrinter?.host ?? manualIP
        let pages = [SourcePage.image(RasterRenderer.makeTestPageImage())]
        var testSettings = PrintSettings.fastDocument
        testSettings.quality = .standard
        launchPrintSheets(host: host, allPages: pages, sheetIndices: [0], settings: testSettings, jobTitle: testItem.title, onSuccess: nil)
    }

    private func sendMaintenanceCommand(name: String, data: Data) {
        let host = activePrinter?.host ?? manualIP
        let transportMode = self.transport
        Task {
            let session = PrinterTransport.PrintSession(host: host, transport: transportMode)
            do {
                connectionState = .printing(progress: 0.4, status: name)
                log(.info, "Отправка сервисной команды «\(name)» -> \(host)...")
                try await session.open()
                try await session.send(data)
                try await session.finish(jobName: "Service")
                connectionState = .connected
                log(.ok, "Команда «\(name)» принята принтером Epson L3250.")
                presentAlert(title: name, message: "Команда успешно отправлена на Epson L3250. Дождитесь завершения операции на принтере.")
            } catch {
                connectionState = .error(error.localizedDescription)
                log(.error, error.localizedDescription)
                presentAlert(title: "Ошибка сервиса", message: error.localizedDescription, offerSettings: true)
            }
        }
    }

    // MARK: - Logging & Persistence

    func log(_ level: PrintJobLog.Level, _ message: String) {
        logs.insert(PrintJobLog(level: level, message: message), at: 0)
        if logs.count > 120 { logs.removeLast(logs.count - 120) }
    }

    func clearLogs() {
        logs.removeAll()
    }

    func presentAlert(title: String, message: String, offerSettings: Bool = false) {
        alertTitle = title
        alertMessage = message
        showOpenSettingsInAlert = offerSettings
    }

    private func saveWiFiDirectConfig() {
        if let data = try? JSONEncoder().encode(wifiDirectConfig) {
            UserDefaults.standard.set(data, forKey: Keys.wifiConfig)
        }
    }
}
