import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import VisionKit

struct HomeView: View {
    @EnvironmentObject private var manager: PrinterManager
    @State private var photoSelection: [PhotosPickerItem] = []
    @State private var showFileImporter = false
    @State private var showScanner = false
    @State private var showWebSheet = false
    @State private var webURLInput = ""

    private let allowedTypes: [UTType] = [
        .pdf, .image, .plainText, .rtf, .html,
        UTType(filenameExtension: "docx") ?? .data,
        UTType(filenameExtension: "xlsx") ?? .data,
        UTType(filenameExtension: "pptx") ?? .data
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                EcoBackdrop()

                ScrollView {
                    VStack(spacing: 20) {
                        heroPrinterCard
                        quickActionsGrid
                        presetsCard
                        shareExtensionHint
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 32)
                }
            }
            .navigationTitle("EcoPrint L3250")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await manager.quickDiscoveryAndConnect(silent: false) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .onChange(of: photoSelection) { _, newItems in
                guard !newItems.isEmpty else { return }
                let copy = newItems
                photoSelection = []
                Task { await manager.addPhotos(from: copy) }
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: allowedTypes,
                allowsMultipleSelection: true
            ) { result in
                if case .success(let urls) = result {
                    Task { await manager.importFiles(urls: urls) }
                }
            }
            .sheet(isPresented: $showScanner) {
                if VNDocumentCameraViewController.isSupported {
                    DocumentScannerSheet { pages in
                        manager.importScannedPages(pages)
                    }
                } else {
                    Text("Сканер камеры недоступен на этом устройстве.")
                        .padding()
                }
            }
            .sheet(isPresented: $showWebSheet) {
                webPrintSheet
            }
        }
    }

    private var heroPrinterCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Epson EcoTank L3250")
                        .font(.title3.bold())
                    Text(printerSubtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                PrinterStatusBadge(
                    state: manager.connectionState,
                    isWiFiDirect: manager.activePrinter?.isWiFiDirect == true || manager.isOnWiFiDirectSubnet
                )
            }

            if case .printing(let progress, let status) = manager.connectionState {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: progress)
                        .tint(.blue)
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 10) {
                Button {
                    Task { await manager.quickDiscoveryAndConnect(silent: false) }
                } label: {
                    Label(manager.connectionState.isConnected ? "Перепроверить" : "Найти L3250", systemImage: "dot.radiowaves.left.and.right")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)

                Button {
                    manager.selectedTab = .connect
                } label: {
                    Label("Wi-Fi Direct", systemImage: "wifi")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.glass)
            }
        }
        .padding(18)
        .ecoGlassCard(cornerRadius: 28, tint: manager.connectionState.isConnected ? .blue.opacity(0.10) : nil)
    }

    private var printerSubtitle: String {
        if let p = manager.activePrinter {
            let ms = p.latencyMs.map { " • \($0) мс" } ?? ""
            return "\(p.host) • \(manager.transport.rawValue)\(ms)"
        }
        if manager.isOnWiFiDirectSubnet {
            return "Сеть Wi-Fi Direct обнаружена (\(manager.currentWiFiIP ?? ""))"
        }
        return "Нативный ESC/P-R без AirPrint • Wi-Fi Direct 192.168.223.1"
    }

    private var quickActionsGrid: some View {
        VStack(spacing: 12) {
            EcoSectionTitle(title: "Быстрая печать", icon: "sparkles")

            GlassEffectContainer(spacing: 14) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
                    PhotosPicker(selection: $photoSelection, maxSelectionCount: 25, matching: .images) {
                        actionTile(title: "Фотографии", subtitle: "Пакетно из галереи", icon: "photo.on.rectangle.angled", tint: .blue)
                    }
                    .buttonStyle(.plain)

                    Button { showFileImporter = true } label: {
                        actionTile(title: "Файлы", subtitle: "PDF, DOCX, XLSX, TXT", icon: "doc.fill", tint: .indigo)
                    }
                    .buttonStyle(.plain)

                    Button { showScanner = true } label: {
                        actionTile(title: "Скан камерой", subtitle: "Копирование на L3250", icon: "camera.viewfinder", tint: .teal)
                    }
                    .buttonStyle(.plain)

                    Button { manager.importFromClipboard() } label: {
                        actionTile(title: "Буфер обмена", subtitle: "Фото или текст", icon: "doc.on.clipboard.fill", tint: .cyan)
                    }
                    .buttonStyle(.plain)

                    Button { showWebSheet = true } label: {
                        actionTile(title: "Веб-страница", subtitle: "Печать по ссылке", icon: "globe", tint: .purple)
                    }
                    .buttonStyle(.plain)

                    Button { manager.addTestPageAndOpenStudio() } label: {
                        actionTile(title: "Тест CMYK", subtitle: "Проверка цвета L3250", icon: "paintpalette.fill", tint: .orange)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func actionTile(title: String, subtitle: String, icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: icon)
                .font(.title2.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 42, height: 42)
                .background(tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .ecoGlassCard(cornerRadius: 22, interactive: true)
    }

    private var presetsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            EcoSectionTitle(title: "Быстрые профили Epson L3250", icon: "slider.horizontal.3")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    presetChip("Документ A4", icon: "doc.text", preset: .fastDocument)
                    presetChip("Ч/Б экономия", icon: "circle.lefthalf.filled", preset: .monoDocument)
                    presetChip("Фото 10×15 без полей", icon: "photo", preset: .photo10x15)
                    presetChip("Фото на документы 3×4", icon: "person.crop.rectangle", preset: .idPhotoPreset)
                }
                .padding(.vertical, 2)
            }
        }
        .padding(16)
        .ecoGlassCard(cornerRadius: 24)
    }

    private func presetChip(_ title: String, icon: String, preset: PrintSettings) -> some View {
        Button {
            manager.applyPreset(preset, name: title)
        } label: {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
        }
        .buttonStyle(.glass)
    }

    private var shareExtensionHint: some View {
        HStack(spacing: 12) {
            Image(systemName: "square.and.arrow.up.circle.fill")
                .font(.title2)
                .foregroundStyle(.blue)
            Text("Печатайте напрямую из Telegram, WhatsApp и Файлов: нажмите «Поделиться» → «Открыть в EcoPrint L3250».")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .ecoGlassCard(cornerRadius: 20)
    }

    private var webPrintSheet: some View {
        NavigationStack {
            VStack(spacing: 16) {
                TextField("https://example.com", text: $webURLInput)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    .autocorrectionDisabled()
                    .padding(14)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))

                Button {
                    let target = webURLInput
                    showWebSheet = false
                    Task { await manager.importWebURL(target) }
                } label: {
                    Label("Подготовить страницу к печати", systemImage: "arrow.down.doc.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .disabled(webURLInput.trimmingCharacters(in: .whitespaces).isEmpty)

                Spacer()
            }
            .padding()
            .navigationTitle("Печать веб-страницы")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { showWebSheet = false }
                }
            }
        }
        .presentationDetents([.height(240)])
    }
}
