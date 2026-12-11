import Foundation
import PDFKit
import UIKit

enum AppTab: Hashable {
    case home
    case studio
    case connect
    case maintenance
}

enum ConnectionTransport: String, Codable, CaseIterable, Identifiable {
    case raw9100 = "RAW TCP 9100"
    case lpr515 = "LPR 515"

    var id: String { rawValue }
    var port: UInt16 {
        switch self {
        case .raw9100: return 9100
        case .lpr515: return 515
        }
    }
}

enum PrinterConnectionState: Equatable {
    case disconnected
    case searching
    case connecting
    case connected
    case printing(progress: Double, status: String)
    case error(String)

    var isPrinting: Bool {
        if case .printing = self { return true }
        return false
    }

    var isConnected: Bool {
        switch self {
        case .connected, .printing: return true
        default: return false
        }
    }
}

struct DiscoveredPrinter: Identifiable, Hashable, Codable {
    let id: String
    var name: String
    var host: String
    var port: UInt16
    var isWiFiDirect: Bool
    var source: String
    var latencyMs: Int?

    init(
        name: String,
        host: String,
        port: UInt16 = 9100,
        isWiFiDirect: Bool = false,
        source: String = "Сеть",
        latencyMs: Int? = nil
    ) {
        self.id = "\(host):\(port)"
        self.name = name
        self.host = host
        self.port = port
        self.isWiFiDirect = isWiFiDirect
        self.source = source
        self.latencyMs = latencyMs
    }
}

struct WiFiDirectConfig: Codable, Equatable {
    var ssid: String = "DIRECT-XXXXXXXX-L3250 Series"
    var password: String = ""

    static func parseQRCode(_ payload: String) -> WiFiDirectConfig? {
        // Format: WIFI:T:WPA;S:DIRECT-12345678-L3250 Series;P:12345678;;
        guard payload.uppercased().hasPrefix("WIFI:") else { return nil }
        let body = String(payload.dropFirst(5))
        var ssid = ""
        var pass = ""
        for token in body.split(separator: ";") {
            if token.hasPrefix("S:") {
                ssid = String(token.dropFirst(2))
            } else if token.hasPrefix("P:") {
                pass = String(token.dropFirst(2))
            }
        }
        guard !ssid.isEmpty else { return nil }
        return WiFiDirectConfig(ssid: ssid, password: pass)
    }
}

struct PrintableItem: Identifiable {
    enum Kind {
        case image(UIImage)
        case pdf(PDFDocument)
    }

    let id = UUID()
    let title: String
    let kind: Kind
    let thumbnail: UIImage
    let pageCount: Int
    let sourceURL: URL?

    init(title: String, image: UIImage, sourceURL: URL? = nil) {
        let normalized = image.normalizedUp()
        self.title = title
        self.kind = .image(normalized)
        self.thumbnail = normalized.downscaledThumbnail(maxSide: 220)
        self.pageCount = 1
        self.sourceURL = sourceURL
    }

    init(title: String, pdf: PDFDocument, sourceURL: URL? = nil) {
        self.title = title
        self.kind = .pdf(pdf)
        self.pageCount = max(1, pdf.pageCount)
        self.sourceURL = sourceURL
        if let first = pdf.page(at: 0) {
            self.thumbnail = first.thumbnail(of: CGSize(width: 200, height: 260), for: .mediaBox)
        } else {
            self.thumbnail = UIImage(systemName: "doc.fill") ?? UIImage()
        }
    }
}

enum SourcePage {
    case image(UIImage)
    case pdfPage(PDFPage)

    var naturalSize: CGSize {
        switch self {
        case .image(let img):
            return CGSize(width: max(1, img.size.width * img.scale), height: max(1, img.size.height * img.scale))
        case .pdfPage(let page):
            let rect = page.bounds(for: .mediaBox)
            let rot = page.rotation % 360
            if rot == 90 || rot == 270 {
                return CGSize(width: max(1, rect.height), height: max(1, rect.width))
            }
            return CGSize(width: max(1, rect.width), height: max(1, rect.height))
        }
    }
}

struct PrintJobLog: Identifiable {
    enum Level: String {
        case info = "INFO"
        case ok = "OK"
        case warn = "WARN"
        case error = "ERR"
    }

    let id = UUID()
    let timestamp = Date()
    let level: Level
    let message: String
}

struct DuplexPendingState: Identifiable {
    let id = UUID()
    let evenSheetIndices: [Int]
    let totalSheets: Int
    let settingsSnapshot: PrintSettings
}

extension UIImage {
    func normalizedUp() -> UIImage {
        if imageOrientation == .up { return self }
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { _ in
            draw(in: CGRect(origin: .zero, size: size))
        }
    }

    func downscaledThumbnail(maxSide: CGFloat) -> UIImage {
        let ratio = min(maxSide / max(1, size.width), maxSide / max(1, size.height), 1.0)
        let target = CGSize(width: max(1, size.width * ratio), height: max(1, size.height * ratio))
        let renderer = UIGraphicsImageRenderer(size: target)
        return renderer.image { _ in
            draw(in: CGRect(origin: .zero, size: target))
        }
    }
}
