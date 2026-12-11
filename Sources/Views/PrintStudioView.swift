import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct PrintStudioView: View {
    @EnvironmentObject private var manager: PrinterManager
    @State private var photoPickerItems: [PhotosPickerItem] = []
    @State private var showFileImporter = false
    @State private var expandedSection: SettingsTab = .paper

    private enum SettingsTab: String, CaseIterable {
        case paper = "Бумага"
        case layout = "Макет"
        case color = "Цвет"
    }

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

                if manager.items.isEmpty {
                    emptyStateView
                } else {
                    ScrollView {
                        VStack(spacing: 16) {
                            livePreviewCard
                            queueStripCard
                            settingsCard
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .padding(.bottom, 120)
                    }
                    .overlay(alignment: .bottom) {
                        floatingPrintBar
                    }
                }
            }
            .navigationTitle("Студия печати")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !manager.items.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Очистить", role: .destructive) {
                            manager.clearQueue()
                        }
                    }
                }
            }
            .onChange(of: photoPickerItems) { _, items in
                guard !items.isEmpty else { return }
                let copy = items
                photoPickerItems = []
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
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: 18) {
            Image(systemName: "doc.viewfinder")
                .font(.system(size: 54))
                .foregroundStyle(.blue)
            Text("Очередь печати пуста")
                .font(.title3.bold())
            Text("Выберите фотографии или документы, чтобы настроить формат, поля, коллаж и цветокоррекцию.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)

            HStack(spacing: 12) {
                PhotosPicker(selection: $photoPickerItems, maxSelectionCount: 25, matching: .images) {
                    Label("Фото", systemImage: "photo.fill")
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.glassProminent)

                Button { showFileImporter = true } label: {
                    Label("Файлы", systemImage: "folder.fill")
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.glass)
            }
        }
        .padding(24)
        .ecoGlassCard(cornerRadius: 28)
        .padding(.horizontal, 24)
    }

    private var livePreviewCard: some View {
        VStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.black.opacity(0.06))
                    .frame(height: 290)

                if let img = manager.previewImage {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 266)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .shadow(color: .black.opacity(0.22), radius: 10, y: 5)
                } else {
                    ProgressView("Рендер листа...")
                }

                // Floating quick transform pills
                VStack {
                    HStack {
                        Text("\(manager.settings.paperSize.shortName) • \(manager.settings.quality.shortName)")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .ecoGlassCapsule()
                        Spacer()
                        HStack(spacing: 6) {
                            Button {
                                manager.settings.rotationQuarterTurns = (manager.settings.rotationQuarterTurns + 1) % 4
                            } label: {
                                Image(systemName: "rotate.right")
                                    .font(.caption.weight(.bold))
                                    .padding(8)
                            }
                            .ecoGlassCapsule(interactive: true)

                            Button {
                                manager.settings.mirrorHorizontal.toggle()
                            } label: {
                                Image(systemName: "arrow.left.and.right.righttriangle.left.righttriangle.right")
                                    .font(.caption.weight(.bold))
                                    .padding(8)
                            }
                            .ecoGlassCapsule(tint: manager.settings.mirrorHorizontal ? .blue.opacity(0.25) : nil, interactive: true)
                        }
                    }
                    Spacer()
                }
                .padding(10)
            }

            if manager.totalSheetsCount > 1 {
                HStack {
                    Button {
                        manager.previewSheetIndex = max(0, manager.previewSheetIndex - 1)
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .buttonStyle(.glass)
                    .disabled(manager.previewSheetIndex == 0)

                    Spacer()
                    Text("Лист \(manager.previewSheetIndex + 1) из \(manager.totalSheetsCount)")
                        .font(.subheadline.weight(.semibold))
                    Spacer()

                    Button {
                        manager.previewSheetIndex = min(manager.totalSheetsCount - 1, manager.previewSheetIndex + 1)
                    } label: {
                        Image(systemName: "chevron.right")
                    }
                    .buttonStyle(.glass)
                    .disabled(manager.previewSheetIndex >= manager.totalSheetsCount - 1)
                }
            }
        }
        .padding(14)
        .ecoGlassCard(cornerRadius: 24)
    }

    private var queueStripCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Документы (\(manager.items.count)) • \(manager.totalSelectedPages) стр.")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                PhotosPicker(selection: $photoPickerItems, maxSelectionCount: 25, matching: .images) {
                    Label("Фото", systemImage: "plus")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.glass)

                Button { showFileImporter = true } label: {
                    Label("Файл", systemImage: "doc.badge.plus")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.glass)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(manager.items) { item in
                        ZStack(alignment: .topTrailing) {
                            VStack(spacing: 4) {
                                Image(uiImage: item.thumbnail)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 62, height: 74)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                Text(item.pageCount > 1 ? "\(item.pageCount) стр." : item.title)
                                    .font(.caption2)
                                    .lineLimit(1)
                                    .frame(width: 64)
                            }
                            Button {
                                manager.removeItem(item)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.white, .red)
                            }
                            .offset(x: 4, y: -4)
                        }
                    }
                }
                .padding(.top, 4)
            }
        }
        .padding(14)
        .ecoGlassCard(cornerRadius: 22)
    }

    private var settingsCard: some View {
        VStack(spacing: 14) {
            Picker("Раздел настроек", selection: $expandedSection) {
                ForEach(SettingsTab.allCases, id: \.self) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)

            switch expandedSection {
            case .paper:
                paperSettingsSection
            case .layout:
                layoutSettingsSection
            case .color:
                colorSettingsSection
            }
        }
        .padding(16)
        .ecoGlassCard(cornerRadius: 24)
    }

    private var paperSettingsSection: some View {
        VStack(spacing: 12) {
            Stepper(value: $manager.settings.copies, in: 1...99) {
                HStack {
                    Text("Копии")
                    Spacer()
                    Text("\(manager.settings.copies)")
                        .font(.headline)
                        .foregroundStyle(.blue)
                }
            }

            Divider()

            HStack {
                Text("Формат бумаги")
                Spacer()
                Picker("Формат", selection: $manager.settings.paperSize) {
                    ForEach(PaperSize.allCases) { size in
                        Text(size.displayName).tag(size)
                    }
                }
                .pickerStyle(.menu)
            }

            HStack {
                Text("Тип бумаги")
                Spacer()
                Picker("Носитель", selection: $manager.settings.mediaType) {
                    ForEach(MediaType.allCases) { m in
                        Text(m.displayName).tag(m)
                    }
                }
                .pickerStyle(.menu)
            }

            HStack {
                Text("Качество печати")
                Spacer()
                Picker("Качество", selection: $manager.settings.quality) {
                    ForEach(PrintQuality.allCases) { q in
                        Text(q.displayName).tag(q)
                    }
                }
                .pickerStyle(.menu)
            }

            HStack {
                Text("Цветность")
                Spacer()
                Picker("Цвет", selection: $manager.settings.colorMode) {
                    ForEach(ColorMode.allCases) { c in
                        Text(c.displayName).tag(c)
                    }
                }
                .pickerStyle(.menu)
            }

            Divider()

            Toggle("Печать без полей (Borderless)", isOn: $manager.settings.borderless)

            if !manager.settings.borderless {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Поля листа")
                        Spacer()
                        Text("\(Int(manager.settings.marginMM)) мм")
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $manager.settings.marginMM, in: 0...20, step: 1)
                }
            } else if !manager.settings.paperSize.recommendedBorderlessOnL3250 {
                Text("Совет для L3250: аппаратная печать без полей поддерживается лучше всего для 10×15, 9×13 и 16:9.")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var layoutSettingsSection: some View {
        VStack(spacing: 12) {
            HStack {
                Text("Раскладка")
                Spacer()
                Picker("Раскладка", selection: $manager.settings.layout) {
                    ForEach(PageLayout.allCases) { l in
                        Text(l.displayName).tag(l)
                    }
                }
                .pickerStyle(.menu)
            }

            HStack {
                Text("Ориентация")
                Spacer()
                Picker("Ориентация", selection: $manager.settings.orientation) {
                    ForEach(PaperOrientation.allCases) { o in
                        Text(o.displayName).tag(o)
                    }
                }
                .pickerStyle(.menu)
            }

            HStack {
                Text("Масштабирование")
                Spacer()
                Picker("Масштаб", selection: $manager.settings.scaleMode) {
                    ForEach(ScaleMode.allCases) { s in
                        Text(s.displayName).tag(s)
                    }
                }
                .pickerStyle(.menu)
            }

            Divider()

            Picker("Страницы", selection: $manager.settings.pageRangeMode) {
                ForEach(PageRangeMode.allCases) { m in
                    Text(m.displayName).tag(m)
                }
            }
            .pickerStyle(.segmented)

            if manager.settings.pageRangeMode == .custom {
                TextField("Например: 1-3, 5, 8", text: $manager.settings.customPageRange)
                    .padding(10)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
            }

            Toggle("Обратный порядок страниц", isOn: $manager.settings.reverseOrder)
            Toggle("Двусторонняя печать (мастер L3250)", isOn: $manager.settings.manualDuplex)
        }
    }

    private var colorSettingsSection: some View {
        VStack(spacing: 14) {
            Toggle("Автоулучшение фото (CoreImage)", isOn: $manager.settings.autoEnhance)

            sliderRow("Яркость", value: $manager.settings.brightness)
            sliderRow("Контраст", value: $manager.settings.contrast)
            sliderRow("Насыщенность", value: $manager.settings.saturation)

            Button("Сбросить цветокоррекцию") {
                manager.settings.brightness = 0
                manager.settings.contrast = 0
                manager.settings.saturation = 0
                manager.settings.autoEnhance = false
                manager.settings.rotationQuarterTurns = 0
                manager.settings.mirrorHorizontal = false
            }
            .buttonStyle(.glass)
        }
    }

    private func sliderRow(_ title: String, value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(String(format: "%+.0f", value.wrappedValue))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: -50...50, step: 1)
        }
    }

    private var floatingPrintBar: some View {
        VStack(spacing: 8) {
            if case .printing(let progress, let status) = manager.connectionState {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(status)
                            .font(.subheadline.weight(.semibold))
                        ProgressView(value: progress)
                            .tint(.blue)
                    }
                    Button("Стоп", role: .destructive) {
                        manager.cancelPrintJob()
                    }
                    .buttonStyle(.glass)
                }
            } else {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(manager.activePrinter?.name ?? "IP: \(manager.manualIP)")
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                        Text("\(manager.totalSheetsCount) л. × \(manager.settings.copies) • \(manager.settings.paperSize.shortName)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        manager.startPrintJob()
                    } label: {
                        Label("Печатать", systemImage: "printer.fill")
                            .font(.headline)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.glassProminent)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .ecoGlassCard(cornerRadius: 26, tint: .blue.opacity(0.08))
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }
}
