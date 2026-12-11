import Foundation

enum PaperSize: String, CaseIterable, Identifiable, Codable {
    case a4
    case a5
    case a6
    case b5
    case photo10x15
    case photo13x18
    case photo9x13
    case wide16x9
    case letter
    case legal
    case envDL
    case envC6
    case env10

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .a4: return "A4 (210 × 297 мм)"
        case .a5: return "A5 (148 × 210 мм)"
        case .a6: return "A6 (105 × 148 мм)"
        case .b5: return "B5 (182 × 257 мм)"
        case .photo10x15: return "10 × 15 см (4×6\")"
        case .photo13x18: return "13 × 18 см (5×7\")"
        case .photo9x13: return "9 × 13 см (3.5×5\")"
        case .wide16x9: return "16:9 Wide (102 × 181 мм)"
        case .letter: return "Letter (216 × 279 мм)"
        case .legal: return "Legal (216 × 356 мм)"
        case .envDL: return "Конверт DL (110 × 220 мм)"
        case .envC6: return "Конверт C6 (114 × 162 мм)"
        case .env10: return "Конверт #10 (105 × 241 мм)"
        }
    }

    var shortName: String {
        switch self {
        case .a4: return "A4"
        case .a5: return "A5"
        case .a6: return "A6"
        case .b5: return "B5"
        case .photo10x15: return "10×15"
        case .photo13x18: return "13×18"
        case .photo9x13: return "9×13"
        case .wide16x9: return "16:9"
        case .letter: return "Letter"
        case .legal: return "Legal"
        case .envDL: return "DL"
        case .envC6: return "C6"
        case .env10: return "#10"
        }
    }

    var widthMM: Double {
        switch self {
        case .a4: return 210.0
        case .a5: return 148.0
        case .a6: return 105.0
        case .b5: return 182.0
        case .photo10x15: return 101.6
        case .photo13x18: return 127.0
        case .photo9x13: return 89.0
        case .wide16x9: return 101.6
        case .letter: return 215.9
        case .legal: return 215.9
        case .envDL: return 110.0
        case .envC6: return 114.0
        case .env10: return 104.8
        }
    }

    var heightMM: Double {
        switch self {
        case .a4: return 297.0
        case .a5: return 210.0
        case .a6: return 148.0
        case .b5: return 257.0
        case .photo10x15: return 152.4
        case .photo13x18: return 177.8
        case .photo9x13: return 127.0
        case .wide16x9: return 180.6
        case .letter: return 279.4
        case .legal: return 355.6
        case .envDL: return 220.0
        case .envC6: return 162.0
        case .env10: return 241.3
        }
    }

    var recommendedBorderlessOnL3250: Bool {
        switch self {
        case .photo10x15, .photo9x13, .wide16x9: return true
        default: return false
        }
    }
}

enum MediaType: String, CaseIterable, Identifiable, Codable {
    case plain
    case matte
    case glossy
    case premiumGlossy
    case semiGloss
    case ultraGlossy
    case envelope

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .plain: return "Обычная бумага"
        case .matte: return "Матовая фотобумага"
        case .glossy: return "Глянцевая фотобумага"
        case .premiumGlossy: return "Премиум глянец (Epson)"
        case .semiGloss: return "Полуглянцевая"
        case .ultraGlossy: return "Ультраглянцевая"
        case .envelope: return "Конверт"
        }
    }

    /// Epson ESC/P-R MTID byte
    var escprMTID: UInt8 {
        switch self {
        case .plain: return 0x00
        case .matte: return 0x05
        case .glossy: return 0x06
        case .premiumGlossy: return 0x0B
        case .semiGloss: return 0x0C
        case .ultraGlossy: return 0x0D
        case .envelope: return 0x11
        }
    }
}

enum PrintQuality: String, CaseIterable, Identifiable, Codable {
    case draft
    case standard
    case high
    case photoMax

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .draft: return "Черновик (быстро)"
        case .standard: return "Стандарт (360 dpi)"
        case .high: return "Высокое (360 dpi)"
        case .photoMax: return "Фото Максимум (720 dpi)"
        }
    }

    var shortName: String {
        switch self {
        case .draft: return "Черновик"
        case .standard: return "Стандарт"
        case .high: return "Высокое"
        case .photoMax: return "720 dpi"
        }
    }

    var dpi: Int {
        switch self {
        case .draft, .standard, .high: return 360
        case .photoMax: return 720
        }
    }

    var escprMQID: UInt8 {
        switch self {
        case .draft: return 0
        case .standard: return 1
        case .high, .photoMax: return 2
        }
    }

    /// 0 = 360 dpi, 1 = 720 dpi
    var escprIR: UInt8 {
        dpi == 720 ? 1 : 0
    }

    /// 0 = Bidirectional (fast), 1 = Unidirectional (sharpest photo)
    var escprPD: UInt8 {
        self == .photoMax ? 1 : 0
    }
}

enum ColorMode: String, CaseIterable, Identifiable, Codable {
    case color
    case monochrome

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .color: return "Цветная"
        case .monochrome: return "Ч/Б (только чёрные чернила)"
        }
    }

    var escprCM: UInt8 {
        self == .color ? 0x00 : 0x01
    }
}

enum PaperOrientation: String, CaseIterable, Identifiable, Codable {
    case auto
    case portrait
    case landscape

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return "Авто"
        case .portrait: return "Книжная"
        case .landscape: return "Альбомная"
        }
    }
}

enum ScaleMode: String, CaseIterable, Identifiable, Codable {
    case fit
    case fill
    case actual100

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .fit: return "Вписать целиком"
        case .fill: return "Заполнить лист"
        case .actual100: return "Оригинал 100%"
        }
    }
}

enum PageLayout: String, CaseIterable, Identifiable, Codable {
    case single
    case twoUp
    case fourUp
    case id3x4
    case id35x45

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .single: return "1 на листе"
        case .twoUp: return "2 на листе"
        case .fourUp: return "4 на листе (коллаж)"
        case .id3x4: return "Фото на документы 3×4 см"
        case .id35x45: return "Фото на паспорт 3.5×4.5 см"
        }
    }

    var pagesPerSheet: Int {
        switch self {
        case .single, .id3x4, .id35x45: return 1
        case .twoUp: return 2
        case .fourUp: return 4
        }
    }

    var isIDPhoto: Bool {
        self == .id3x4 || self == .id35x45
    }
}

enum PageRangeMode: String, CaseIterable, Identifiable, Codable {
    case all
    case custom

    var id: String { rawValue }
    var displayName: String { self == .all ? "Все страницы" : "Выбранные" }
}

struct PrintSettings: Codable, Equatable {
    var paperSize: PaperSize = .a4
    var mediaType: MediaType = .plain
    var quality: PrintQuality = .standard
    var colorMode: ColorMode = .color
    var orientation: PaperOrientation = .auto
    var borderless: Bool = false
    var marginMM: Double = 3.0
    var scaleMode: ScaleMode = .fit
    var layout: PageLayout = .single
    var copies: Int = 1
    var pageRangeMode: PageRangeMode = .all
    var customPageRange: String = ""
    var reverseOrder: Bool = false
    var manualDuplex: Bool = false

    // Image adjustments
    var brightness: Double = 0.0   // -50 ... 50
    var contrast: Double = 0.0     // -50 ... 50
    var saturation: Double = 0.0   // -50 ... 50
    var autoEnhance: Bool = false
    var rotationQuarterTurns: Int = 0
    var mirrorHorizontal: Bool = false

    static var fastDocument: PrintSettings {
        var s = PrintSettings()
        s.paperSize = .a4
        s.mediaType = .plain
        s.quality = .standard
        s.colorMode = .color
        s.scaleMode = .fit
        return s
    }

    static var monoDocument: PrintSettings {
        var s = PrintSettings()
        s.paperSize = .a4
        s.mediaType = .plain
        s.quality = .standard
        s.colorMode = .monochrome
        s.scaleMode = .fit
        return s
    }

    static var photo10x15: PrintSettings {
        var s = PrintSettings()
        s.paperSize = .photo10x15
        s.mediaType = .premiumGlossy
        s.quality = .photoMax
        s.colorMode = .color
        s.borderless = true
        s.marginMM = 0
        s.scaleMode = .fill
        s.autoEnhance = true
        return s
    }

    static var idPhotoPreset: PrintSettings {
        var s = PrintSettings()
        s.paperSize = .photo10x15
        s.mediaType = .glossy
        s.quality = .photoMax
        s.colorMode = .color
        s.borderless = false
        s.marginMM = 4.0
        s.layout = .id3x4
        s.scaleMode = .fill
        return s
    }

    var effectiveMarginMM: Double {
        borderless ? 0.0 : max(0.0, min(25.0, marginMM))
    }

    func resolvedSourcePageIndices(totalPages: Int) -> [Int] {
        guard totalPages > 0 else { return [] }
        var indices: [Int]
        if pageRangeMode == .all || customPageRange.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            indices = Array(0..<totalPages)
        } else {
            var set = Set<Int>()
            let parts = customPageRange.split(separator: ",")
            for raw in parts {
                let token = raw.trimmingCharacters(in: .whitespaces)
                if token.contains("-") {
                    let bounds = token.split(separator: "-").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                    if bounds.count == 2 {
                        let lo = max(1, min(bounds[0], bounds[1]))
                        let hi = min(totalPages, max(bounds[0], bounds[1]))
                        if lo <= hi {
                            for p in lo...hi { set.insert(p - 1) }
                        }
                    }
                } else if let p = Int(token), p >= 1 && p <= totalPages {
                    set.insert(p - 1)
                }
            }
            indices = set.isEmpty ? Array(0..<totalPages) : set.sorted()
        }
        if reverseOrder {
            indices.reverse()
        }
        return indices
    }
}
