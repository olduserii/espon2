import Darwin
import Foundation
import Network

enum PrinterTransportError: LocalizedError {
    case connectionFailed(String)
    case timeout
    case cancelled
    case lprRejected(String)

    var errorDescription: String? {
        switch self {
        case .connectionFailed(let msg): return "Ошибка соединения с принтером: \(msg)"
        case .timeout: return "Принтер Epson L3250 не ответил вовремя. Проверьте Wi-Fi."
        case .cancelled: return "Печать отменена пользователем."
        case .lprRejected(let msg): return "LPR-сервер отклонил задание: \(msg)"
        }
    }
}

final class PrinterTransport {
    static let wifiDirectIP = "192.168.223.1"

    /// Forces traffic strictly over Wi-Fi so Epson Wi-Fi Direct works WITHOUT turning off 4G/5G cellular!
    static func makeWiFiTCPParameters() -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = 5
        tcp.noDelay = true
        let params = NWParameters(tls: nil, tcp: tcp)
        params.requiredInterfaceType = .wifi
        return params
    }

    /// Reads iPhone's active Wi-Fi (en0) IPv4 address & subnet broadcast address.
    static func currentWiFiNetworkInfo() -> (ip: String, broadcast: String)? {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else { return nil }
        defer { freeifaddrs(ifaddrPtr) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            let ifa = current.pointee
            let name = String(cString: ifa.ifa_name)
            if name == "en0", let addr = ifa.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                var ipAddr = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
                var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                inet_ntop(AF_INET, &ipAddr, &buf, socklen_t(INET_ADDRSTRLEN))
                let ipStr = String(cString: buf)

                var bcastStr = "255.255.255.255"
                if let mask = ifa.ifa_netmask {
                    let maskAddr = mask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
                    let bcastVal = (ipAddr.s_addr & maskAddr.s_addr) | (~maskAddr.s_addr)
                    var bcastIn = in_addr(s_addr: bcastVal)
                    var bbuf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                    inet_ntop(AF_INET, &bcastIn, &bbuf, socklen_t(INET_ADDRSTRLEN))
                    bcastStr = String(cString: bbuf)
                }
                return (ipStr, bcastStr)
            }
            ptr = ifa.ifa_next
        }
        return nil
    }

    /// Ultra-fast TCP probe over Wi-Fi interface. Returns round-trip latency in ms if reachable.
    static func probeTCP(host: String, port: UInt16 = 9100, timeout: TimeInterval = 0.9) async -> Int? {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return nil }
        let start = Date()
        let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: makeWiFiTCPParameters())

        return await withCheckedContinuation { continuation in
            let queue = DispatchQueue(label: "ecoprint.probe.\(host)")
            var finished = false

            let finish: (Int?) -> Void = { value in
                guard !finished else { return }
                finished = true
                conn.stateUpdateHandler = nil
                conn.cancel()
                continuation.resume(returning: value)
            }

            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
                    finish(ms)
                case .failed, .cancelled:
                    finish(nil)
                default:
                    break
                }
            }

            conn.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) {
                finish(nil)
            }
        }
    }

    /// Native Seiko Epson ENPC discovery on UDP port 3289 (bound to Wi-Fi interface).
    static func discoverENPC(timeout: TimeInterval = 1.0) async -> [DiscoveredPrinter] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                var results: [DiscoveredPrinter] = []
                let sock = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
                guard sock >= 0 else {
                    continuation.resume(returning: [])
                    return
                }
                defer { Darwin.close(sock) }

                var yes: Int32 = 1
                setsockopt(sock, SOL_SOCKET, SO_BROADCAST, &yes, socklen_t(MemoryLayout<Int32>.size))

                var tv = timeval(tv_sec: 0, tv_usec: 300_000)
                setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

                let wifiInfo = currentWiFiNetworkInfo()
                if let ip = wifiInfo?.ip {
                    var localAddr = sockaddr_in()
                    localAddr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                    localAddr.sin_family = sa_family_t(AF_INET)
                    localAddr.sin_port = 0
                    inet_pton(AF_INET, ip, &localAddr.sin_addr)
                    _ = withUnsafePointer(to: &localAddr) {
                        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                            Darwin.bind(sock, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                        }
                    }
                }

                // ENPC basic discovery packet: "EPSONQ\x03\x00\x00\x00\x00\x00\x00\x00"
                let query: [UInt8] = [0x45, 0x50, 0x53, 0x4F, 0x4E, 0x51, 0x03, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]
                var targets = [wifiDirectIP, "255.255.255.255"]
                if let bcast = wifiInfo?.broadcast, !targets.contains(bcast) {
                    targets.insert(bcast, at: 1)
                }

                for targetIP in targets {
                    var dest = sockaddr_in()
                    dest.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                    dest.sin_family = sa_family_t(AF_INET)
                    dest.sin_port = UInt16(3289).bigEndian
                    inet_pton(AF_INET, targetIP, &dest.sin_addr)
                    _ = query.withUnsafeBytes { bytes in
                        withUnsafePointer(to: &dest) {
                            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                                Darwin.sendto(sock, bytes.baseAddress, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                            }
                        }
                    }
                }

                let deadline = Date().addingTimeInterval(timeout)
                var seenHosts = Set<String>()
                var recvBuf = [UInt8](repeating: 0, count: 1024)

                while Date() < deadline {
                    var sender = sockaddr_in()
                    var senderLen = socklen_t(MemoryLayout<sockaddr_in>.size)
                    let received = withUnsafeMutablePointer(to: &sender) {
                        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                            Darwin.recvfrom(sock, &recvBuf, recvBuf.count, 0, $0, &senderLen)
                        }
                    }
                    if received <= 0 { continue }

                    var ipBuf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                    var addr = sender.sin_addr
                    inet_ntop(AF_INET, &addr, &ipBuf, socklen_t(INET_ADDRSTRLEN))
                    let host = String(cString: ipBuf)
                    guard !seenHosts.contains(host) else { continue }
                    seenHosts.insert(host)

                    let rawString = String(bytes: recvBuf[0..<received], encoding: .ascii) ?? ""
                    let cleanName = extractEpsonModelName(from: rawString) ?? "Epson L3250 Series"
                    results.append(
                        DiscoveredPrinter(
                            name: cleanName,
                            host: host,
                            port: 9100,
                            isWiFiDirect: host == wifiDirectIP,
                            source: "Epson ENPC"
                        )
                    )
                }
                continuation.resume(returning: results)
            }
        }
    }

    private static func extractEpsonModelName(from raw: String) -> String? {
        if raw.localizedCaseInsensitiveContains("L3250") { return "EPSON L3250 Series" }
        let parts = raw.components(separatedBy: CharacterSet.controlCharacters)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.count >= 5 && ($0.localizedCaseInsensitiveContains("EPSON") || $0.localizedCaseInsensitiveContains("L32")) }
        return parts.first
    }

    /// Bonjour discovery over Wi-Fi (`_pdl-datastream._tcp` and `_printer._tcp`).
    static func discoverBonjour(timeout: TimeInterval = 1.4) async -> [DiscoveredPrinter] {
        await withTaskGroup(of: [DiscoveredPrinter].self) { group in
            group.addTask { await browseService(type: "_pdl-datastream._tcp", timeout: timeout) }
            group.addTask { await browseService(type: "_printer._tcp", timeout: timeout) }
            var merged: [DiscoveredPrinter] = []
            for await batch in group {
                for p in batch where !merged.contains(where: { $0.host == p.host }) {
                    merged.append(p)
                }
            }
            return merged
        }
    }

    private static func browseService(type: String, timeout: TimeInterval) async -> [DiscoveredPrinter] {
        let params = NWParameters()
        params.requiredInterfaceType = .wifi
        params.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjour(type: type, domain: nil), using: params)

        let endpoints: [(String, NWEndpoint)] = await withCheckedContinuation { continuation in
            let queue = DispatchQueue(label: "ecoprint.bonjour.\(type)")
            var found: [(String, NWEndpoint)] = []
            var done = false

            browser.browseResultsChangedHandler = { results, _ in
                for res in results {
                    if case .service(let name, _, _, _) = res.endpoint {
                        if !found.contains(where: { $0.0 == name }) {
                            found.append((name, res.endpoint))
                        }
                    }
                }
            }

            browser.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) {
                guard !done else { return }
                done = true
                browser.cancel()
                continuation.resume(returning: found)
            }
        }

        var printers: [DiscoveredPrinter] = []
        for (name, ep) in endpoints {
            if let host = await resolveBonjourHost(endpoint: ep, timeout: 0.9) {
                printers.append(
                    DiscoveredPrinter(
                        name: name,
                        host: host,
                        port: 9100,
                        isWiFiDirect: host == wifiDirectIP,
                        source: "Bonjour"
                    )
                )
            }
        }
        return printers
    }

    private static func resolveBonjourHost(endpoint: NWEndpoint, timeout: TimeInterval) async -> String? {
        let conn = NWConnection(to: endpoint, using: makeWiFiTCPParameters())
        return await withCheckedContinuation { continuation in
            let queue = DispatchQueue(label: "ecoprint.resolve")
            var done = false
            let finish: (String?) -> Void = { value in
                guard !done else { return }
                done = true
                conn.stateUpdateHandler = nil
                conn.cancel()
                continuation.resume(returning: value)
            }
            conn.stateUpdateHandler = { state in
                if case .ready = state {
                    if case .hostPort(let host, _) = conn.currentPath?.remoteEndpoint {
                        let raw = "\(host)".components(separatedBy: "%").first ?? "\(host)"
                        finish(raw)
                    } else {
                        finish(nil)
                    }
                } else if case .failed = state {
                    finish(nil)
                }
            }
            conn.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { finish(nil) }
        }
    }

    // MARK: - Streaming Print Session (RAW 9100 & LPR 515)

    final class PrintSession {
        private let host: String
        private let transport: ConnectionTransport
        private var connection: NWConnection?
        private var lprBuffer = Data()
        private let queue = DispatchQueue(label: "ecoprint.print.stream")
        private var isCancelled = false

        init(host: String, transport: ConnectionTransport) {
            self.host = host
            self.transport = transport
        }

        func open() async throws {
            guard transport == .raw9100 else { return } // LPR sends on finish() after knowing total byte length
            try await connectTCP(port: 9100)
        }

        func send(_ data: Data) async throws {
            if isCancelled { throw PrinterTransportError.cancelled }
            guard !data.isEmpty else { return }
            switch transport {
            case .raw9100:
                try await sendChunks(data)
            case .lpr515:
                lprBuffer.append(data)
            }
        }

        func finish(jobName: String) async throws {
            if isCancelled { throw PrinterTransportError.cancelled }
            switch transport {
            case .raw9100:
                // Let TCP flush cleanly before closing
                try? await Task.sleep(nanoseconds: 250_000_000)
                connection?.cancel()
                connection = nil
            case .lpr515:
                try await sendViaLPR(jobName: jobName, payload: lprBuffer)
                lprBuffer.removeAll(keepingCapacity: false)
            }
        }

        func cancel() {
            isCancelled = true
            connection?.cancel()
            connection = nil
            lprBuffer.removeAll(keepingCapacity: false)
        }

        private func connectTCP(port: UInt16) async throws {
            guard let nwPort = NWEndpoint.Port(rawValue: port) else {
                throw PrinterTransportError.connectionFailed("Неверный порт \(port)")
            }
            let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: PrinterTransport.makeWiFiTCPParameters())
            self.connection = conn

            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                var resumed = false
                let finish: (Result<Void, Error>) -> Void = { res in
                    guard !resumed else { return }
                    resumed = true
                    conn.stateUpdateHandler = nil
                    continuation.resume(with: res)
                }

                conn.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        finish(.success(()))
                    case .failed(let err):
                        finish(.failure(PrinterTransportError.connectionFailed(err.localizedDescription)))
                    case .cancelled:
                        finish(.failure(PrinterTransportError.cancelled))
                    default:
                        break
                    }
                }
                conn.start(queue: queue)
                queue.asyncAfter(deadline: .now() + 8.0) {
                    if !resumed {
                        conn.cancel()
                        finish(.failure(PrinterTransportError.timeout))
                    }
                }
            }
        }

        private func sendChunks(_ data: Data) async throws {
            guard let conn = connection else {
                throw PrinterTransportError.connectionFailed("Соединение не открыто")
            }
            let chunkSize = 32_768
            var offset = 0
            while offset < data.count {
                if isCancelled { throw PrinterTransportError.cancelled }
                let end = min(offset + chunkSize, data.count)
                let slice = data.subdata(in: offset..<end)
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    conn.send(content: slice, completion: .contentProcessed { error in
                        if let error {
                            continuation.resume(throwing: PrinterTransportError.connectionFailed(error.localizedDescription))
                        } else {
                            continuation.resume(returning: ())
                        }
                    })
                }
                offset = end
            }
        }

        private func expectLPROK() async throws {
            guard let conn = connection else { throw PrinterTransportError.connectionFailed("Нет LPR соединения") }
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                conn.receive(minimumIncompleteLength: 1, maximumLength: 1) { data, _, _, error in
                    if let error {
                        continuation.resume(throwing: PrinterTransportError.lprRejected(error.localizedDescription))
                    } else if let byte = data?.first, byte == 0x00 {
                        continuation.resume(returning: ())
                    } else {
                        continuation.resume(throwing: PrinterTransportError.lprRejected("Код ответа принтера != 0"))
                    }
                }
            }
        }

        /// RFC 1179 LPR fallback on port 515
        private func sendViaLPR(jobName: String, payload: Data) async throws {
            try await connectTCP(port: 515)
            defer {
                connection?.cancel()
                connection = nil
            }
            let jobId = String(format: "%03d", Int.random(in: 1...999))
            let hostTag = "iphone"
            let cleanTitle = String(jobName.unicodeScalars.filter { $0.isASCII }.prefix(24))
            let dfName = "dfA\(jobId)\(hostTag)"
            let cfName = "cfA\(jobId)\(hostTag)"
            let controlFile = "H\(hostTag)\nPecoprint\nJ\(cleanTitle.isEmpty ? "EcoPrint" : cleanTitle)\nl\(dfName)\nU\(dfName)\nN\(cleanTitle)\n"
            let cfData = Data(controlFile.utf8)

            // 1. Receive job to queue "lp"
            try await sendChunks(Data([0x02]) + Data("lp\n".utf8))
            try await expectLPROK()

            // 2. Send control file
            try await sendChunks(Data([0x02]) + Data("\(cfData.count) \(cfName)\n".utf8))
            try await expectLPROK()
            try await sendChunks(cfData + Data([0x00]))
            try await expectLPROK()

            // 3. Send data file
            try await sendChunks(Data([0x03]) + Data("\(payload.count) \(dfName)\n".utf8))
            try await expectLPROK()
            try await sendChunks(payload + Data([0x00]))
            try await expectLPROK()
        }
    }
}
