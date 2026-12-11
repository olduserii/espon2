import CoreImage
import CoreImage.CIFilterBuiltins
import PDFKit
import UIKit

enum RasterRenderer {
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    /// Flattens all PrintableItems into individual pages, then applies page range / reverse order.
    static func collectSelectedPages(items: [PrintableItem], settings: PrintSettings) -> [SourcePage] {
        var all: [SourcePage] = []
        for item in items {
            switch item.kind {
            case .image(let img):
                all.append(.image(img))
            case .pdf(let doc):
                for i in 0..<doc.pageCount {
                    if let page = doc.page(at: i) {
                        all.append(.pdfPage(page))
                    }
                }
            }
        }
        let indices = settings.resolvedSourcePageIndices(totalPages: all.count)
        return indices.map { all[$0] }
    }

    static func sheetCount(for pages: [SourcePage], settings: PrintSettings) -> Int {
        guard !pages.isEmpty else { return 0 }
        let perSheet = settings.layout.pagesPerSheet
        return Int(ceil(Double(pages.count) / Double(perSheet)))
    }

    static func pagesForSheet(sheetIndex: Int, allPages: [SourcePage], settings: PrintSettings) -> [SourcePage] {
        guard !allPages.isEmpty else { return [] }
        let perSheet = settings.layout.pagesPerSheet
        let start = sheetIndex * perSheet
        guard start < allPages.count else { return [] }
        let end = min(start + perSheet, allPages.count)
        return Array(allPages[start..<end])
    }

    /// Generates a fast, accurate live preview of the physical paper sheet with margins & adjustments.
    static func renderPreviewSheet(
        sheetIndex: Int,
        allPages: [SourcePage],
        settings: PrintSettings,
        maxLongEdge: CGFloat = 680
    ) -> UIImage {
        let paperW = settings.paperSize.widthMM
        let paperH = settings.paperSize.heightMM
        let scale = maxLongEdge / CGFloat(max(paperW, paperH))
        let canvasW = max(80, floor(CGFloat(paperW) * scale))
        let canvasH = max(80, floor(CGFloat(paperH) * scale))
        let marginPx = CGFloat(settings.effectiveMarginMM) * scale
        let printableRect = CGRect(
            x: marginPx,
            y: marginPx,
            width: max(16, canvasW - marginPx * 2),
            height: max(16, canvasH - marginPx * 2)
        )

        let sheetPages = pagesForSheet(sheetIndex: sheetIndex, allPages: allPages, settings: settings)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true

        return UIGraphicsImageRenderer(size: CGSize(width: canvasW, height: canvasH), format: format).image { uiCtx in
            let ctx = uiCtx.cgContext
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: canvasW, height: canvasH))

            // Subtle printable-margin guide in preview when borders enabled
            if !settings.borderless && marginPx > 1 {
                ctx.saveGState()
                ctx.setStrokeColor(UIColor.systemGray4.withAlphaComponent(0.6).cgColor)
                ctx.setLineWidth(1)
                ctx.setLineDash(phase: 0, lengths: [4, 4])
                ctx.stroke(printableRect)
                ctx.restoreGState()
            }

            ctx.saveGState()
            ctx.clip(to: printableRect)
            ctx.translateBy(x: printableRect.minX, y: printableRect.minY)
            drawSheetContent(
                in: ctx,
                printableSize: printableRect.size,
                dpi: Double(scale * 25.4),
                pages: sheetPages,
                settings: settings,
                isPreview: true
            )
            ctx.restoreGState()
        }
    }

    /// Streams a full-resolution sheet in 512-line RGB bands so RAM stays low even at 720 dpi A4!
    static func encodeSheetBands(
        sheetIndex: Int,
        allPages: [SourcePage],
        settings: PrintSettings,
        geometry: ESCPRJobGeometry,
        bandHeight: Int = 512,
        onBandEncoded: (Data, Double) async throws -> Void
    ) async throws {
        let sheetPages = pagesForSheet(sheetIndex: sheetIndex, allPages: allPages, settings: settings)
        let width = geometry.printableWidthPx
        let totalHeight = geometry.printableHeightPx
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue

        // Reusable RGB line buffer for PackBits packing
        var rgbLine = [UInt8](repeating: 255, count: width * 3)
        var yStart = 0

        while yStart < totalHeight {
            let currentH = min(bandHeight, totalHeight - yStart)
            let bytesPerRow = width * 4
            var bandBuffer = [UInt8](repeating: 255, count: bytesPerRow * currentH)

            bandBuffer.withUnsafeMutableBytes { rawBuf in
                guard let base = rawBuf.baseAddress,
                      let ctx = CGContext(
                        data: base,
                        width: width,
                        height: currentH,
                        bitsPerComponent: 8,
                        bytesPerRow: bytesPerRow,
                        space: colorSpace,
                        bitmapInfo: bitmapInfo
                      ) else { return }

                ctx.interpolationQuality = .high
                ctx.setFillColor(UIColor.white.cgColor)
                ctx.fill(CGRect(x: 0, y: 0, width: width, height: currentH))

                // Map top-left sheet coordinates (0..width, 0..totalHeight) into this band slice
                ctx.translateBy(x: 0, y: CGFloat(currentH))
                ctx.scaleBy(x: 1, y: -1)
                ctx.translateBy(x: 0, y: -CGFloat(yStart))

                drawSheetContent(
                    in: ctx,
                    printableSize: CGSize(width: width, height: totalHeight),
                    dpi: Double(geometry.dpi),
                    pages: sheetPages,
                    settings: settings,
                    isPreview: false
                )
            }

            // Encode scanlines of this band into ESC/P-R `dsnd` packets
            var bandPackets = Data()
            bandPackets.reserveCapacity(width * currentH / 4)

            bandBuffer.withUnsafeBufferPointer { srcPtr in
                guard let srcBase = srcPtr.baseAddress else { return }
                rgbLine.withUnsafeMutableBufferPointer { dstPtr in
                    guard let dstBase = dstPtr.baseAddress else { return }
                    for localY in 0..<currentH {
                        let rowOffset = localY * bytesPerRow
                        var dstIdx = 0
                        for x in 0..<width {
                            let p = rowOffset + x * 4
                            dstBase[dstIdx] = srcBase[p]
                            dstBase[dstIdx + 1] = srcBase[p + 1]
                            dstBase[dstIdx + 2] = srcBase[p + 2]
                            dstIdx += 3
                        }
                        if let packet = ESCPRProtocol.buildScanline(
                            rgbLine: dstBase,
                            pixelCount: width,
                            y: yStart + localY
                        ) {
                            bandPackets.append(packet)
                        }
                    }
                }
            }

            yStart += currentH
            let progress = Double(yStart) / Double(max(1, totalHeight))
            try await onBandEncoded(bandPackets, progress)
        }
    }

    // MARK: - Sheet Layout Composition

    private static func drawSheetContent(
        in ctx: CGContext,
        printableSize: CGSize,
        dpi: Double,
        pages: [SourcePage],
        settings: PrintSettings,
        isPreview: Bool
    ) {
        guard !pages.isEmpty else { return }

        if settings.layout.isIDPhoto {
            drawIDPhotoGrid(in: ctx, printableSize: printableSize, dpi: dpi, page: pages[0], settings: settings)
            return
        }

        let slots: [CGRect]
        let gap = CGFloat(4.0 / 25.4 * dpi)
        switch settings.layout {
        case .single:
            slots = [CGRect(origin: .zero, size: printableSize)]
        case .twoUp:
            let h = (printableSize.height - gap) / 2.0
            slots = [
                CGRect(x: 0, y: 0, width: printableSize.width, height: h),
                CGRect(x: 0, y: h + gap, width: printableSize.width, height: h)
            ]
        case .fourUp:
            let w = (printableSize.width - gap) / 2.0
            let h = (printableSize.height - gap) / 2.0
            slots = [
                CGRect(x: 0, y: 0, width: w, height: h),
                CGRect(x: w + gap, y: 0, width: w, height: h),
                CGRect(x: 0, y: h + gap, width: w, height: h),
                CGRect(x: w + gap, y: h + gap, width: w, height: h)
            ]
        case .id3x4, .id35x45:
            slots = [CGRect(origin: .zero, size: printableSize)]
        }

        for (index, slot) in slots.enumerated() where index < pages.count {
            drawSourcePage(pages[index], in: slot, ctx: ctx, dpi: dpi, settings: settings, isPreview: isPreview)
        }
    }

    private static func drawIDPhotoGrid(
        in ctx: CGContext,
        printableSize: CGSize,
        dpi: Double,
        page: SourcePage,
        settings: PrintSettings
    ) {
        let cellWmm: Double = settings.layout == .id3x4 ? 30.0 : 35.0
        let cellHmm: Double = settings.layout == .id3x4 ? 40.0 : 45.0
        let gapMM = 3.5

        let cellW = CGFloat(cellWmm / 25.4 * dpi)
        let cellH = CGFloat(cellHmm / 25.4 * dpi)
        let gap = CGFloat(gapMM / 25.4 * dpi)

        let cols = max(1, Int(floor((printableSize.width + gap) / (cellW + gap))))
        let rows = max(1, Int(floor((printableSize.height + gap) / (cellH + gap))))

        let gridW = CGFloat(cols) * cellW + CGFloat(cols - 1) * gap
        let gridH = CGFloat(rows) * cellH + CGFloat(rows - 1) * gap
        let startX = (printableSize.width - gridW) / 2.0
        let startY = (printableSize.height - gridH) / 2.0

        var idSettings = settings
        idSettings.scaleMode = .fill
        idSettings.orientation = .portrait

        for r in 0..<rows {
            for c in 0..<cols {
                let rect = CGRect(
                    x: startX + CGFloat(c) * (cellW + gap),
                    y: startY + CGFloat(r) * (cellH + gap),
                    width: cellW,
                    height: cellH
                )
                drawSourcePage(page, in: rect, ctx: ctx, dpi: dpi, settings: idSettings, isPreview: false)

                // Subtle cut border for scissors
                ctx.saveGState()
                ctx.setStrokeColor(UIColor(white: 0.72, alpha: 1.0).cgColor)
                ctx.setLineWidth(max(1.0, CGFloat(dpi / 220.0)))
                ctx.stroke(rect)
                ctx.restoreGState()
            }
        }
    }

    private static func drawSourcePage(
        _ page: SourcePage,
        in slot: CGRect,
        ctx: CGContext,
        dpi: Double,
        settings: PrintSettings,
        isPreview: Bool
    ) {
        ctx.saveGState()
        ctx.clip(to: slot)

        let natural = page.naturalSize
        let needsAutoRotate: Bool = {
            switch settings.orientation {
            case .auto:
                let contentLandscape = natural.width > natural.height * 1.05
                let slotLandscape = slot.width > slot.height
                return contentLandscape != slotLandscape
            case .portrait:
                return false
            case .landscape:
                return true
            }
        }()

        let totalQuarterTurns = ((settings.rotationQuarterTurns % 4) + (needsAutoRotate ? 1 : 0)) % 4
        let rotated90 = (totalQuarterTurns % 2 == 1)
        let effectiveContentSize = rotated90 ? CGSize(width: natural.height, height: natural.width) : natural

        // Compute draw dimensions inside slot
        let drawSize: CGSize
        switch settings.scaleMode {
        case .fit:
            let s = min(slot.width / effectiveContentSize.width, slot.height / effectiveContentSize.height)
            drawSize = CGSize(width: effectiveContentSize.width * s, height: effectiveContentSize.height * s)
        case .fill:
            let s = max(slot.width / effectiveContentSize.width, slot.height / effectiveContentSize.height)
            drawSize = CGSize(width: effectiveContentSize.width * s, height: effectiveContentSize.height * s)
        case .actual100:
            if case .pdfPage = page {
                let scale = CGFloat(dpi / 72.0)
                drawSize = CGSize(width: effectiveContentSize.width * scale, height: effectiveContentSize.height * scale)
            } else {
                let scale = CGFloat(dpi / 300.0)
                drawSize = CGSize(width: effectiveContentSize.width * scale, height: effectiveContentSize.height * scale)
            }
        }

        // Move to slot center, apply mirror & rotation
        ctx.translateBy(x: slot.midX, y: slot.midY)
        if settings.mirrorHorizontal {
            ctx.scaleBy(x: -1, y: 1)
        }
        if totalQuarterTurns != 0 {
            ctx.rotate(by: CGFloat(totalQuarterTurns) * (.pi / 2.0))
        }

        let unrotatedTargetSize = rotated90 ? CGSize(width: drawSize.height, height: drawSize.width) : drawSize
        let targetRect = CGRect(
            x: -unrotatedTargetSize.width / 2.0,
            y: -unrotatedTargetSize.height / 2.0,
            width: unrotatedTargetSize.width,
            height: unrotatedTargetSize.height
        )

        switch page {
        case .image(let rawImg):
            let processed = applyFiltersIfNeeded(to: rawImg, settings: settings, isPreview: isPreview)
            UIGraphicsPushContext(ctx)
            processed.draw(in: targetRect)
            UIGraphicsPopContext()

        case .pdfPage(let pdfPage):
            let pdfBounds = pdfPage.bounds(for: .mediaBox)
            let needsFilter = settings.colorMode == .monochrome
                || abs(settings.brightness) > 0.5
                || abs(settings.contrast) > 0.5
                || abs(settings.saturation) > 0.5

            if needsFilter {
                // Rasterize PDF page once when color/mono filters are active
                let renderScale = min(CGFloat(isPreview ? 1.5 : 3.0), max(1.0, targetRect.width / max(1, pdfBounds.width)))
                let imgSize = CGSize(width: max(16, pdfBounds.width * renderScale), height: max(16, pdfBounds.height * renderScale))
                let rendered = pdfPage.thumbnail(of: imgSize, for: .mediaBox)
                let processed = applyFiltersIfNeeded(to: rendered, settings: settings, isPreview: isPreview)
                UIGraphicsPushContext(ctx)
                processed.draw(in: targetRect)
                UIGraphicsPopContext()
            } else {
                // Direct vector draw (crystal sharp text at 360/720 dpi!)
                ctx.saveGState()
                ctx.translateBy(x: targetRect.minX, y: targetRect.maxY)
                ctx.scaleBy(
                    x: targetRect.width / max(1, pdfBounds.width),
                    y: -targetRect.height / max(1, pdfBounds.height)
                )
                ctx.translateBy(x: -pdfBounds.minX, y: -pdfBounds.minY)
                pdfPage.draw(with: .mediaBox, to: ctx)
                ctx.restoreGState()
            }
        }

        ctx.restoreGState()
    }

    private static func applyFiltersIfNeeded(to image: UIImage, settings: PrintSettings, isPreview: Bool) -> UIImage {
        let hasColorAdjust = abs(settings.brightness) > 0.5
            || abs(settings.contrast) > 0.5
            || abs(settings.saturation) > 0.5
            || settings.autoEnhance
            || settings.colorMode == .monochrome

        guard hasColorAdjust, var ci = CIImage(image: image) else { return image }

        if settings.autoEnhance {
            for filter in ci.autoAdjustmentFilters() {
                filter.setValue(ci, forKey: kCIInputImageKey)
                if let out = filter.outputImage { ci = out }
            }
        }

        if abs(settings.brightness) > 0.5 || abs(settings.contrast) > 0.5 || abs(settings.saturation) > 0.5 {
            let controls = CIFilter.colorControls()
            controls.inputImage = ci
            controls.brightness = Float(settings.brightness / 120.0)
            controls.contrast = Float(1.0 + settings.contrast / 100.0)
            controls.saturation = Float(max(0.0, 1.0 + settings.saturation / 50.0))
            if let out = controls.outputImage { ci = out }
        }

        if settings.colorMode == .monochrome {
            let mono = CIFilter.photoEffectMono()
            mono.inputImage = ci
            if let out = mono.outputImage { ci = out }
        }

        guard let cg = ciContext.createCGImage(ci, from: ci.extent) else { return image }
        return UIImage(cgImage: cg, scale: image.scale, orientation: .up)
    }

    /// Built-in CMYK + Grayscale + Alignment diagnostic test page for Epson EcoTank L3250.
    static func makeTestPageImage() -> UIImage {
        let size = CGSize(width: 1240, height: 1754) // A4 @ 150 dpi
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true

        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))

            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 48, weight: .bold),
                .foregroundColor: UIColor.black
            ]
            "EcoPrint L3250 — Тест печати".draw(at: CGPoint(x: 80, y: 76), withAttributes: titleAttrs)

            let subAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedSystemFont(ofSize: 22, weight: .regular),
                .foregroundColor: UIColor.darkGray
            ]
            "Epson EcoTank L3250 • ESC/P-R Native Engine • \(Date().formatted())".draw(at: CGPoint(x: 80, y: 146), withAttributes: subAttrs)

            // CMYK solid blocks
            let blocks: [(String, UIColor)] = [
                ("CYAN (C)", UIColor(red: 0, green: 0.68, blue: 0.94, alpha: 1)),
                ("MAGENTA (M)", UIColor(red: 0.92, green: 0, blue: 0.55, alpha: 1)),
                ("YELLOW (Y)", UIColor(red: 1.0, green: 0.88, blue: 0, alpha: 1)),
                ("BLACK (K)", UIColor.black)
            ]
            for (idx, item) in blocks.enumerated() {
                let y = 230 + idx * 170
                item.1.setFill()
                UIBezierPath(roundedRect: CGRect(x: 80, y: y, width: 1080, height: 110), cornerRadius: 16).fill()
                let lbl: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 24, weight: .semibold),
                    .foregroundColor: idx == 2 ? UIColor.black : UIColor.white
                ]
                item.0.draw(at: CGPoint(x: 112, y: y + 40), withAttributes: lbl)
            }

            // 10-step grayscale ramp
            for i in 0..<10 {
                let gray = CGFloat(i) / 9.0
                UIColor(white: gray, alpha: 1).setFill()
                ctx.fill(CGRect(x: 80 + i * 108, y: 950, width: 104, height: 140))
            }

            // Fine line sharpness grid
            cg.setStrokeColor(UIColor.black.cgColor)
            cg.setLineWidth(1.5)
            for i in 0...20 {
                let y = CGFloat(1160 + i * 20)
                cg.move(to: CGPoint(x: 80, y: y))
                cg.addLine(to: CGPoint(x: 1160, y: y))
            }
            cg.strokePath()

            let footAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 24, weight: .medium),
                .foregroundColor: UIColor.black
            ]
            "Если на цветных полосах видны белые пропуски — запустите «Проверка дюз» и «Прочистка головки» во вкладке Сервис."
                .draw(in: CGRect(x: 80, y: 1600, width: 1080, height: 100), withAttributes: footAttrs)
        }
    }
}
