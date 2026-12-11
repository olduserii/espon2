import Foundation

struct ESCPRJobGeometry {
    let dpi: Int
    let paperWidthPx: Int
    let paperHeightPx: Int
    let marginTopPx: Int
    let marginLeftPx: Int
    let printableWidthPx: Int
    let printableHeightPx: Int
}

enum ESCPRProtocol {
    // IEEE 1284.4 exit packet mode header required by Epson EcoTank L3250
    private static let exitPacketModeHeader: Data = {
        var d = Data([0x00, 0x00, 0x00, 0x1B, 0x01])
        d.append(Data("@EJL 1284.4\n@EJL     \n".utf8))
        return d
    }()

    private static let initPrinter = Data([0x1B, 0x40]) // ESC @
    private static let enterRemote1: Data = {
        var d = Data([0x1B, 0x28, 0x52, 0x08, 0x00, 0x00])
        d.append(Data("REMOTE1".utf8))
        return d
    }()
    private static let exitRemote1 = Data([0x1B, 0x00, 0x00, 0x00])

    private static let enterESCPR: Data = {
        var d = Data([0x1B, 0x28, 0x52, 0x06, 0x00, 0x00])
        d.append(Data("ESCPR".utf8))
        return d
    }()

    static func computeGeometry(settings: PrintSettings) -> ESCPRJobGeometry {
        let dpi = settings.quality.dpi
        let mmToInch = 1.0 / 25.4
        let paperW = max(16, Int(ceil(settings.paperSize.widthMM * mmToInch * Double(dpi))))
        let paperH = max(16, Int(ceil(settings.paperSize.heightMM * mmToInch * Double(dpi))))

        let marginMM = settings.effectiveMarginMM
        let marginPx = Int(floor(marginMM * mmToInch * Double(dpi)))
        let printableW = max(16, paperW - marginPx * 2)
        let printableH = max(16, paperH - marginPx * 2)

        return ESCPRJobGeometry(
            dpi: dpi,
            paperWidthPx: paperW,
            paperHeightPx: paperH,
            marginTopPx: marginPx,
            marginLeftPx: marginPx,
            printableWidthPx: printableW,
            printableHeightPx: printableH
        )
    }

    // MARK: - ESC/P-R Print Job Packets

    static func buildJobStart(jobName: String, settings: PrintSettings, geometry: ESCPRJobGeometry) -> Data {
        var out = Data()
        out.append(exitPacketModeHeader)
        out.append(initPrinter)

        // REMOTE1 job prologue
        out.append(enterRemote1)
        out.append(remote1TimeInit())
        out.append(remote1Command("JS", payload: Data([0x00, 0x00, 0x00, 0x00])))

        let cleanName = String(jobName.unicodeScalars.filter { $0.isASCII }.prefix(32))
        var jh = Data([0x00, 0x00, 0x00, 0x00, 0x00, 0x00])
        jh.append(Data((cleanName.isEmpty ? "EcoPrintL3250" : cleanName).utf8))
        out.append(remote1Command("JH", payload: jh))

        out.append(remote1Command("HD", payload: Data([0x00, 0x00, 0x01])))
        // Rear sheet feeder (standard on EcoTank L3250)
        out.append(remote1Command("PP", payload: Data([0x00, 0x01, 0xFF])))
        out.append(remote1Command("DP", payload: Data([0x00, 0x00])))
        out.append(exitRemote1)

        // Enter ESC/P-R Raster Mode
        out.append(enterESCPR)

        // setq: mediaType, quality, colorMode, brightness(0), contrast(0), saturation(0), fullcolor(0), paletteLen(0)
        // Note: image brightness/contrast/saturation are already baked in WYSIWYG raster renderer
        var setq = Data()
        setq.append(settings.mediaType.escprMTID)
        setq.append(settings.quality.escprMQID)
        setq.append(settings.colorMode.escprCM)
        setq.append(0x00) // brightness
        setq.append(0x00) // contrast
        setq.append(0x00) // saturation
        setq.append(0x00) // CP_FULLCOLOR (24-bit RGB)
        setq.appendUInt16BE(0) // palette length = 0
        out.append(escprCommand(cmd: 0x71, code: "setq", payload: setq)) // 'q'

        // setj: >LLHHLLBB (paperW, paperH, marginTop, marginLeft, printableW, printableH, ir, pd)
        var setj = Data()
        setj.appendUInt32BE(UInt32(geometry.paperWidthPx))
        setj.appendUInt32BE(UInt32(geometry.paperHeightPx))
        setj.appendUInt16BE(UInt16(min(geometry.marginTopPx, Int(UInt16.max))))
        setj.appendUInt16BE(UInt16(min(geometry.marginLeftPx, Int(UInt16.max))))
        setj.appendUInt32BE(UInt32(geometry.printableWidthPx))
        setj.appendUInt32BE(UInt32(geometry.printableHeightPx))
        setj.append(settings.quality.escprIR)
        setj.append(settings.quality.escprPD)
        out.append(escprCommand(cmd: 0x6A, code: "setj", payload: setj)) // 'j'

        return out
    }

    static func buildPageStart(pageNumber: Int) -> Data {
        var out = Data()
        out.append(escprCommand(cmd: 0x70, code: "sttp", payload: Data())) // 'p'
        let clamped = UInt8(max(1, min(99, pageNumber)))
        out.append(escprCommand(cmd: 0x70, code: "setn", payload: Data([clamped])))
        return out
    }

    /// Encodes a single packed 24-bit RGB scanline into ESC/P-R `dsnd` packet.
    /// Returns `nil` for completely blank white lines so the L3250 skips whitespace at full speed.
    static func buildScanline(rgbLine: UnsafePointer<UInt8>, pixelCount: Int, y: Int) -> Data? {
        guard pixelCount > 0, y <= Int(UInt16.max) else { return nil }
        let rawByteCount = pixelCount * 3

        // Fast check for pure white line (skip white margins/empty areas)
        var hasInk = false
        for i in 0..<rawByteCount {
            if rgbLine[i] < 254 {
                hasInk = true
                break
            }
        }
        guard hasInk else { return nil }

        let compressed = packBitsRGB(rgbLine, pixelCount: pixelCount)
        let useCompression = compressed.count < rawByteCount && compressed.count <= Int(UInt16.max)

        let lineBytes: Data
        let cmode: UInt8
        if useCompression {
            lineBytes = compressed
            cmode = 1
        } else {
            let safeCount = min(rawByteCount, Int(UInt16.max))
            lineBytes = Data(bytes: rgbLine, count: safeCount)
            cmode = 0
        }

        var payload = Data(capacity: 7 + lineBytes.count)
        payload.appendUInt16BE(0) // xOffset
        payload.appendUInt16BE(UInt16(y))
        payload.append(cmode)
        payload.appendUInt16BE(UInt16(lineBytes.count))
        payload.append(lineBytes)

        return escprCommand(cmd: 0x64, code: "dsnd", payload: payload) // 'd'
    }

    static func buildPageEnd(pagesRemaining: Int) -> Data {
        let rem = UInt8(max(0, min(99, pagesRemaining)))
        return escprCommand(cmd: 0x70, code: "endp", payload: Data([rem]))
    }

    static func buildJobEnd() -> Data {
        var out = Data()
        out.append(escprCommand(cmd: 0x6A, code: "endj", payload: Data()))
        out.append(initPrinter)
        out.append(enterRemote1)
        out.append(remote1Command("LD", payload: Data()))
        out.append(remote1Command("JE", payload: Data([0x00])))
        out.append(exitRemote1)
        return out
    }

    // MARK: - Epson L3250 Maintenance Commands (REMOTE1)

    static func buildNozzleCheck() -> Data {
        var out = Data()
        out.append(exitPacketModeHeader)
        out.append(initPrinter)
        out.append(enterRemote1)
        out.append(remote1Command("NC", payload: Data([0x00, 0x00])))
        out.append(remote1Command("LD", payload: Data()))
        out.append(exitRemote1)
        return out
    }

    static func buildHeadCleaning() -> Data {
        var out = Data()
        out.append(exitPacketModeHeader)
        out.append(initPrinter)
        out.append(enterRemote1)
        out.append(remote1Command("CH", payload: Data([0x00, 0x00])))
        out.append(remote1Command("LD", payload: Data()))
        out.append(exitRemote1)
        return out
    }

    // MARK: - Helpers & 3-Byte PackBits RLE

    private static func escprCommand(cmd: UInt8, code: String, payload: Data) -> Data {
        var d = Data(capacity: 10 + payload.count)
        d.append(0x1B)
        d.append(cmd)
        d.appendUInt32LE(UInt32(payload.count))
        d.append(Data(code.utf8))
        d.append(payload)
        return d
    }

    private static func remote1Command(_ code: String, payload: Data) -> Data {
        var d = Data(capacity: 4 + payload.count)
        d.append(Data(code.utf8))
        d.appendUInt16LE(UInt16(payload.count))
        d.append(payload)
        return d
    }

    private static func remote1TimeInit() -> Data {
        let cal = Calendar.current
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: Date())
        let year = UInt16(c.year ?? 2026)
        var payload = Data()
        payload.append(0x00)
        payload.append(UInt8((year >> 8) & 0xFF))
        payload.append(UInt8(year & 0xFF))
        payload.append(UInt8(c.month ?? 1))
        payload.append(UInt8(c.day ?? 1))
        payload.append(UInt8(c.hour ?? 0))
        payload.append(UInt8(c.minute ?? 0))
        payload.append(UInt8(c.second ?? 0))
        return remote1Command("TI", payload: payload)
    }

    /// PackBits Run-Length Encoding on 3-byte RGB pixels (standard ESC/P-R cmode=1)
    private static func packBitsRGB(_ ptr: UnsafePointer<UInt8>, pixelCount: Int) -> Data {
        var out = Data()
        out.reserveCapacity(pixelCount)
        var i = 0

        @inline(__always)
        func pixelsEqual(_ a: Int, _ b: Int) -> Bool {
            let pa = a * 3
            let pb = b * 3
            return ptr[pa] == ptr[pb] && ptr[pa + 1] == ptr[pb + 1] && ptr[pa + 2] == ptr[pb + 2]
        }

        while i < pixelCount {
            // Check for run of identical 3-byte pixels
            var run = 1
            while i + run < pixelCount && run < 128 && pixelsEqual(i, i + run) {
                run += 1
            }

            if run >= 2 {
                let ctrl = UInt8(bitPattern: Int8(-(run - 1)))
                out.append(ctrl)
                let p = i * 3
                out.append(ptr[p])
                out.append(ptr[p + 1])
                out.append(ptr[p + 2])
                i += run
            } else {
                // Literal sequence
                let litStart = i
                var litCount = 1
                i += 1
                while i < pixelCount && litCount < 128 {
                    if i + 1 < pixelCount && pixelsEqual(i, i + 1) {
                        break
                    }
                    litCount += 1
                    i += 1
                }
                out.append(UInt8(litCount - 1))
                out.append(ptr.advanced(by: litStart * 3), count: litCount * 3)
            }
        }
        return out
    }
}

private extension Data {
    mutating func appendUInt16BE(_ v: UInt16) {
        var be = v.bigEndian
        Swift.withUnsafeBytes(of: &be) { append(contentsOf: $0) }
    }

    mutating func appendUInt16LE(_ v: UInt16) {
        var le = v.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }

    mutating func appendUInt32BE(_ v: UInt32) {
        var be = v.bigEndian
        Swift.withUnsafeBytes(of: &be) { append(contentsOf: $0) }
    }

    mutating func appendUInt32LE(_ v: UInt32) {
        var le = v.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }
}
