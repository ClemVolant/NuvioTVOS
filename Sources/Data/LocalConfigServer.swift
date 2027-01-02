import Foundation
import Network
import Observation
import OSLog
import Security

/// A one-page HTTP server the television runs so a phone on the same network can type into it.
///
/// tvOS has no web view and no keyboard worth the name. Android solves the same problem the same
/// way — `core/server/` there is four of these — and it is the only way to offer an editor for
/// something like a stream-name template, which is a line of expression syntax nobody is going
/// to enter on a remote control.
///
/// Deliberately minimal, and deliberately not a general web server. It binds to the local
/// network, serves exactly one page, accepts exactly one form post, and stops when the screen
/// that started it goes away. It has no routing table to get wrong and nothing to serve that it
/// was not handed.
@MainActor
@Observable
final class LocalConfigServer {
    /// Where a phone should point, once the listener is up.
    private(set) var address: String?
    private(set) var failure: String?

    /// Bumped whenever a post lands, so the screen showing the QR can reflect the new values
    /// without polling.
    private(set) var revision = 0

    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var connections: [ObjectIdentifier: NWConnection] = [:]
    @ObservationIgnored private var page: () -> String = { "" }
    @ObservationIgnored private var handler: ([String: String]) async -> Void = { _ in }
    /// The one raw upload a page may post — the subtitle font page's file — and its ceiling.
    @ObservationIgnored private var upload: Upload?
    @ObservationIgnored private var authorization: LocalConfigAuthorization?

    struct Upload {
        var path: String
        var maxBytes: Int
        /// The decoded file name and the bytes; true when the file was accepted.
        var handler: (String, Data) async -> Bool
    }
    @ObservationIgnored private let log = Logger(subsystem: "com.nuvio.tvos", category: "ConfigServer")

    /// Starts serving, replacing anything already running.
    ///
    /// - Parameters:
    ///   - page: builds the HTML on each request, so the form always shows the current values
    ///     rather than the ones captured when the screen opened.
    ///   - onSubmit: the decoded form fields. Awaited before the redirect goes out, so a
    ///     submission that has to reach the network — importing a badge pack from a URL — sends
    ///     the phone back to a page that already reflects what it did.
    func start(
        page: @escaping () -> String,
        onSubmit: @escaping ([String: String]) async -> Void = { _ in },
        upload: Upload? = nil
    ) {
        stop()
        guard let authorization = LocalConfigAuthorization.make() else {
            failure = "Unable to secure the local configuration session."
            return
        }
        self.authorization = authorization
        self.page = page
        self.handler = onSubmit
        self.upload = upload
        let currentGeneration = generation

        do {
            // Port 0 lets the system pick a free one, so a stale listener from a previous screen
            // can never make this fail with "address in use".
            let listener = try NWListener(using: .tcp, on: .any)
            listener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor in
                    guard let self, self.generation == currentGeneration else {
                        connection.cancel()
                        return
                    }
                    self.accept(connection, generation: currentGeneration)
                }
            }
            listener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    guard let self, self.generation == currentGeneration else { return }
                    self.apply(state)
                }
            }
            listener.start(queue: .main)
            self.listener = listener
        } catch {
            failure = error.localizedDescription
            log.error("listener failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func stop() {
        // Late callbacks from a previous listener must never act on the next session.
        generation = UUID()
        listener?.cancel()
        listener = nil
        connections.values.forEach { $0.cancel() }
        connections.removeAll()
        authorization = nil
        address = nil
        failure = nil
    }

    private func apply(_ state: NWListener.State) {
        switch state {
        case .ready:
            guard let port = listener?.port?.rawValue else { return }
            guard let host = LocalNetworkAddress.current() else {
                failure = "This Apple TV has no address on the local network."
                return
            }
            guard let authorization else { return }
            address = "http://\(host):\(port)\(authorization.pairingPath)"
        case .failed(let error):
            failure = error.localizedDescription
            log.error("listener failed: \(error.localizedDescription, privacy: .public)")
        case .cancelled:
            address = nil
        default:
            break
        }
    }

    private func accept(_ connection: NWConnection, generation: UUID) {
        let key = ObjectIdentifier(connection)
        connections[key] = connection
        connection.start(queue: .main)
        receive(connection, buffer: Data(), generation: generation)
    }

    /// A request arrives in as many pieces as the network feels like. Headers tell us how much
    /// body to expect, so the read continues until the whole of it is in hand — a form posted
    /// from a phone is small, but it is not guaranteed to be one packet.
    private func receive(_ connection: NWConnection, buffer: Data, generation: UUID) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            Task { @MainActor in
                guard let self else { return }
                guard self.generation == generation else { return self.close(connection) }
                guard error == nil else { return self.close(connection) }

                var buffer = buffer
                if let data { buffer.append(data) }
                // Forms — a pasted badge pack included — stay well under 2 MB, and an upload has
                // its own ceiling; anything larger is refused before it is held in memory.
                let ceiling = max(self.upload?.maxBytes ?? 0, 2 * 1024 * 1024) + 64 * 1024
                if buffer.count > ceiling {
                    return self.send(status: "413 Payload Too Large", headers: [:], body: "", on: connection)
                }

                guard let request = HTTPRequest(buffer) else {
                    if isComplete { self.close(connection) } else { self.receive(connection, buffer: buffer, generation: generation) }
                    return
                }
                await self.respond(to: request, on: connection)
            }
        }
    }

    private func respond(to request: HTTPRequest, on connection: NWConnection) async {
        guard let authorization else {
            return send(status: "403 Forbidden", headers: [:], body: "", on: connection)
        }
        switch authorization.access(method: request.method, path: request.path,
                                    cookieHeader: request.headers["cookie"]) {
        case .pair:
            return send(status: "303 See Other", headers: [
                "Location": "/",
                "Set-Cookie": authorization.cookieHeader
            ], body: "", on: connection)
        case .reject:
            return send(status: "403 Forbidden", headers: [:], body: "", on: connection)
        case .authorized:
            break
        }
        if request.method == "POST", let upload, request.path == upload.path {
            // Upstream's `/api/font`: the file as the body, its name in `X-File-Name`.
            let name = request.headers["x-file-name"]
                .flatMap { $0.removingPercentEncoding }
                .map { ($0 as NSString).lastPathComponent }?
                .nilIfBlank
            let accepted: Bool
            if let name, !request.body.isEmpty, request.body.count <= upload.maxBytes {
                accepted = await upload.handler(name, request.body)
            } else {
                accepted = false
            }
            if accepted { revision += 1 }
            send(
                status: accepted ? "200 OK" : "400 Bad Request",
                headers: ["Content-Type": "application/json; charset=utf-8"],
                body: accepted ? #"{"status":"added"}"# : #"{"error":"invalid"}"#,
                on: connection
            )
        } else if request.method == "POST", request.path == "/" {
            await handler(FormDecoder.decode(request.body))
            revision += 1
            // 303 rather than echoing the page: it turns the browser's reload into a GET, so a
            // viewer who refreshes does not re-post the form they already saved.
            send(status: "303 See Other", headers: ["Location": "/"], body: "", on: connection)
        } else if request.method == "GET", request.path == "/" {
            send(status: "200 OK", headers: ["Content-Type": "text/html; charset=utf-8"],
                 body: page(), on: connection)
        } else {
            send(status: "404 Not Found", headers: [:], body: "", on: connection)
        }
    }

    private func send(status: String, headers: [String: String], body: String, on connection: NWConnection) {
        let payload = Data(body.utf8)
        var head = "HTTP/1.1 \(status)\r\nContent-Length: \(payload.count)\r\nConnection: close\r\n"
        head += "Cache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nX-Frame-Options: DENY\r\n"
        for (key, value) in headers { head += "\(key): \(value)\r\n" }
        head += "\r\n"

        connection.send(content: Data(head.utf8) + payload, completion: .contentProcessed { [weak self] _ in
            Task { @MainActor in self?.close(connection) }
        })
    }

    private func close(_ connection: NWConnection) {
        connection.cancel()
        connections.removeValue(forKey: ObjectIdentifier(connection))
    }
}

/// A fresh capability per open settings screen. HTTP still exposes traffic to network observers.
struct LocalConfigAuthorization {
    enum Access: Equatable { case pair, authorized, reject }
    private let token: String
    init(token: String) { self.token = token }

    static func make() -> LocalConfigAuthorization? {
        var bytes = [UInt8](repeating: 0, count: 32)
        let result = bytes.withUnsafeMutableBytes { raw in
            SecRandomCopyBytes(kSecRandomDefault, raw.count, raw.baseAddress!)
        }
        guard result == errSecSuccess else { return nil }
        return LocalConfigAuthorization(token: bytes.map { String(format: "%02x", $0) }.joined())
    }

    var pairingPath: String { "/connect/\(token)" }
    var cookieHeader: String { "nuvio_config=\(token); Path=/; HttpOnly; SameSite=Strict" }

    func access(method: String, path: String, cookieHeader: String?) -> Access {
        if method == "GET", path == pairingPath { return .pair }
        return accepts(cookieHeader: cookieHeader) ? .authorized : .reject
    }

    func accepts(cookieHeader: String?) -> Bool {
        guard let cookieHeader else { return false }
        return cookieHeader.split(separator: ";").contains { part in
            let pair = part.trimmingCharacters(in: .whitespaces).split(separator: "=", maxSplits: 1)
            return pair.count == 2 && pair[0] == "nuvio_config" && pair[1] == token
        }
    }
}

/// Just enough of a request to tell a form post from a page load.
struct HTTPRequest {
    var method: String
    var path: String
    /// Header names lowercased.
    var headers: [String: String] = [:]
    var body: Data

    /// Returns `nil` while the request is still arriving, so the caller keeps reading.
    init?(_ buffer: Data) {
        let separator = Data("\r\n\r\n".utf8)
        guard let headerEnd = buffer.range(of: separator) else { return nil }

        let head = String(decoding: buffer[..<headerEnd.lowerBound], as: UTF8.self)
        var lines = head.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        lines.removeFirst()

        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else { return nil }
        method = String(parts[0])
        path = String(parts[1])
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            // Ambiguous framing can make clients and the server disagree about the request.
            guard name != "transfer-encoding", !(name == "content-length" && headers[name] != nil) else { return nil }
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }

        let declared: Int
        if let value = headers["content-length"] {
            guard !value.isEmpty, value.utf8.allSatisfy({ (48...57).contains($0) }),
                  let count = Int(value), count >= 0 else { return nil }
            declared = count
        } else {
            declared = 0
        }

        let available = buffer[headerEnd.upperBound...]
        guard available.count >= declared else { return nil }
        body = Data(available.prefix(declared))
    }
}

/// `application/x-www-form-urlencoded`, which is what a plain HTML form posts.
enum FormDecoder {
    static func decode(_ body: Data) -> [String: String] {
        var fields: [String: String] = [:]
        for pair in String(decoding: body, as: UTF8.self).split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard let name = parts.first.map(String.init) else { continue }
            let value = parts.count > 1 ? String(parts[1]) : ""
            fields[unescape(name)] = unescape(value)
        }
        return fields
    }

    /// `+` for space is the form encoding's own rule and predates percent-escaping, so
    /// `removingPercentEncoding` alone leaves every space as a plus.
    static func unescape(_ text: String) -> String {
        text.replacingOccurrences(of: "+", with: " ").removingPercentEncoding
            ?? text.replacingOccurrences(of: "+", with: " ")
    }
}

/// The Apple TV's address on the local network.
enum LocalNetworkAddress {
    /// `en0` first, then any other `en` interface. Which of Ethernet and Wi-Fi gets `en0` varies
    /// by Apple TV model, so this is a preference for the primary interface rather than a claim
    /// about which medium it is; an Apple TV with both up answers on either address anyway.
    static func current() -> String? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return nil }
        defer { freeifaddrs(head) }

        var wired: String?
        var wireless: String?

        for interface in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = Int32(interface.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0 else { continue }
            guard interface.pointee.ifa_addr?.pointee.sa_family == UInt8(AF_INET) else { continue }

            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(
                interface.pointee.ifa_addr,
                socklen_t(interface.pointee.ifa_addr.pointee.sa_len),
                &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST
            ) == 0 else { continue }

            let name = String(cString: interface.pointee.ifa_name)
            let address = String(cString: host)
            if name.hasPrefix("en0") { wired = wired ?? address }
            else if name.hasPrefix("en") { wireless = wireless ?? address }
        }
        return wired ?? wireless
    }
}
