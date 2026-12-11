import Foundation
import PDFKit
import UIKit
import WebKit

enum DocumentConverterError: LocalizedError {
    case unsupportedFile(String)
    case conversionFailed(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedFile(let name): return "Формат файла «\(name)» не поддерживается."
        case .conversionFailed(let reason): return "Не удалось подготовить документ: \(reason)"
        }
    }
}

@MainActor
final class DocumentConverter {
    static let shared = DocumentConverter()
    private var activeLoader: WebPDFLoader?

    func convertFile(at url: URL) async throws -> PrintableItem {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        // Copy to app temp dir so document remains accessible reliably
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("EcoPrintImports", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let localURL = tempDir.appendingPathComponent("\(UUID().uuidString)_\(url.lastPathComponent)")
        try? FileManager.default.removeItem(at: localURL)
        try FileManager.default.copyItem(at: url, to: localURL)

        let ext = localURL.pathExtension.lowercased()
        let title = url.lastPathComponent

        if ext == "pdf" {
            guard let doc = PDFDocument(url: localURL) else {
                throw DocumentConverterError.conversionFailed("Повреждённый PDF-файл")
            }
            return PrintableItem(title: title, pdf: doc, sourceURL: localURL)
        }

        if ["jpg", "jpeg", "png", "heic", "heif", "webp", "bmp", "gif", "tif", "tiff"].contains(ext) {
            let data = try Data(contentsOf: localURL)
            guard let img = UIImage(data: data) else {
                throw DocumentConverterError.conversionFailed("Не удалось прочитать изображение")
            }
            return PrintableItem(title: title, image: img, sourceURL: localURL)
        }

        if ["txt", "md", "log", "json", "csv", "swift", "xml"].contains(ext) {
            let text = (try? String(contentsOf: localURL, encoding: .utf8))
                ?? (try? String(contentsOf: localURL, encoding: .windowsCP1251))
                ?? ""
            let doc = renderPlainTextToPDF(title: title, text: text)
            return PrintableItem(title: title, pdf: doc, sourceURL: localURL)
        }

        // DOCX, XLSX, PPTX, RTF, HTML -> render cleanly via WKWebView into multi-page PDF
        let loader = WebPDFLoader()
        self.activeLoader = loader
        defer { self.activeLoader = nil }
        let pdfData = try await loader.renderFileToPDF(fileURL: localURL)
        guard let doc = PDFDocument(data: pdfData) else {
            throw DocumentConverterError.conversionFailed("Ошибка конвертации \(title)")
        }
        return PrintableItem(title: title, pdf: doc, sourceURL: localURL)
    }

    func convertWebPage(urlString: String) async throws -> PrintableItem {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let url = URL(string: normalized) else {
            throw DocumentConverterError.conversionFailed("Некорректный URL")
        }

        let loader = WebPDFLoader()
        self.activeLoader = loader
        defer { self.activeLoader = nil }
        let pdfData = try await loader.renderWebURLToPDF(url: url)
        guard let doc = PDFDocument(data: pdfData) else {
            throw DocumentConverterError.conversionFailed("Не удалось сохранить веб-страницу как PDF")
        }
        return PrintableItem(title: url.host ?? "Веб-страница", pdf: doc, sourceURL: url)
    }

    func renderPlainTextToPDF(title: String, text: String) -> PDFDocument {
        let pageRect = CGRect(x: 0, y: 0, width: 595, height: 842) // A4 @ 72pt
        let margin: CGFloat = 42
        let textRect = pageRect.insetBy(dx: margin, dy: margin)

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 12),
            .foregroundColor: UIColor.black,
            .paragraphStyle: paragraph
        ]
        let attrStr = NSAttributedString(string: text, attributes: attrs)
        let framesetter = CTFramesetterCreateWithAttributedString(attrStr)

        let renderer = UIGraphicsPDFRenderer(bounds: pageRect)
        let data = renderer.pdfData { ctx in
            var currentIndex = 0
            let totalLen = attrStr.length
            repeat {
                ctx.beginPage()
                let cg = ctx.cgContext
                cg.saveGState()
                cg.textMatrix = .identity
                cg.translateBy(x: 0, y: pageRect.height)
                cg.scaleBy(x: 1, y: -1)

                let path = CGPath(rect: textRect, transform: nil)
                let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: currentIndex, length: 0), path, nil)
                CTFrameDraw(frame, cg)
                cg.restoreGState()

                let visibleRange = CTFrameGetVisibleStringRange(frame)
                if visibleRange.length <= 0 { break }
                currentIndex += visibleRange.length
            } while currentIndex < totalLen
        }
        return PDFDocument(data: data) ?? PDFDocument()
    }
}

@MainActor
private final class WebPDFLoader: NSObject, WKNavigationDelegate {
    private let webView: WKWebView
    private var continuation: CheckedContinuation<Void, Error>?

    override init() {
        let config = WKWebViewConfiguration()
        self.webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 595, height: 842), configuration: config)
        super.init()
        self.webView.navigationDelegate = self
    }

    func renderFileToPDF(fileURL: URL) async throws -> Data {
        try await withCheckedThrowingContinuation { cont in
            self.continuation = cont
            webView.loadFileURL(fileURL, allowingReadAccessTo: fileURL.deletingLastPathComponent())
        }
        try? await Task.sleep(nanoseconds: 250_000_000)
        return try await webView.pdf(configuration: WKPDFConfiguration())
    }

    func renderWebURLToPDF(url: URL) async throws -> Data {
        try await withCheckedThrowingContinuation { cont in
            self.continuation = cont
            webView.load(URLRequest(url: url, timeoutInterval: 15))
        }
        try? await Task.sleep(nanoseconds: 400_000_000)
        return try await webView.pdf(configuration: WKPDFConfiguration())
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        continuation?.resume(returning: ())
        continuation = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        continuation?.resume(throwing: error)
        continuation = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        continuation?.resume(throwing: error)
        continuation = nil
    }
}
