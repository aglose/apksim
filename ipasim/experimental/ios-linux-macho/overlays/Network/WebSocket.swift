// NWProtocolWebSocket: what apps say about it, and the layer that turns the bytes of a connection into messages. The frames are read and
// written by runtime/websocket.c, which URLSession's web sockets use too.
import Dispatch
import Foundation

struct WSEvent {  // ApxWsEvent
    var opcode: Int32 = 0, code: Int32 = 0
    var data: UnsafePointer<UInt8>?
    var count = 0
}
@_silgen_name("apx_ws_new") private func wsNew(_ server: Int32, _ most: Int) -> OpaquePointer
@_silgen_name("apx_ws_free") private func wsFree(_ ws: OpaquePointer)
@_silgen_name("apx_ws_feed") private func wsFeed(_ ws: OpaquePointer, _ bytes: UnsafeRawPointer?, _ n: Int) -> Int32
@_silgen_name("apx_ws_next") private func wsNext(_ ws: OpaquePointer, _ event: UnsafeMutablePointer<WSEvent>) -> Int32
@_silgen_name("apx_ws_frame")
private func wsFrame(_ opcode: Int32, _ final: Int32, _ mask: Int32, _ bytes: UnsafeRawPointer?, _ n: Int, _ out: UnsafeMutableRawPointer?) -> Int
@_silgen_name("apx_ws_close_frame")
private func wsCloseFrame(_ code: Int32, _ mask: Int32, _ reason: UnsafeRawPointer?, _ n: Int, _ out: UnsafeMutableRawPointer?) -> Int
@_silgen_name("apx_ws_key") private func wsKey(_ out: UnsafeMutablePointer<CChar>)
@_silgen_name("apx_ws_accept") private func wsAccept(_ key: UnsafePointer<CChar>, _ out: UnsafeMutablePointer<CChar>)
@_silgen_name("apx_ws_header")
private func wsHeader(_ head: UnsafePointer<CChar>, _ name: UnsafePointer<CChar>, _ out: UnsafeMutablePointer<CChar>, _ cap: Int) -> Int
@_silgen_name("apx_ws_is_upgrade") private func wsIsUpgrade(_ head: UnsafePointer<CChar>) -> Int32

public class NWProtocolWebSocket: NWProtocol {
    public static let definition = NWProtocolDefinition(name: "websocket")

    public enum Version: Sendable { case version13 }
    // The numbers of RFC 6455, 5.2.  UNDOCUMENTED: that they are the raw values, and of which type.
    public enum Opcode: Int, Sendable { case cont = 0, text = 1, binary = 2, close = 8, ping = 9, pong = 10 }
    public enum CloseCode: Equatable, Sendable {
        public enum Defined: UInt16, Sendable {
            case normalClosure = 1000, goingAway, protocolError, unsupportedData
            case noStatusReceived = 1005, abnormalClosure, invalidFramePayloadData, policyViolation, messageTooBig, mandatoryExtension, internalServerError
            case tlsHandshake = 1015
        }
        case protocolCode(Defined), applicationCode(UInt16), privateCode(UInt16)
        // 3000 to 3999 are registered, for libraries and applications; 4000 to 4999 are private: RFC 6455, 7.4.2.
        public init(rawValue: UInt16) throws {
            guard Defined(rawValue: rawValue) != nil || (3000..<5000).contains(rawValue) else { throw NWError.posix(.EINVAL) }
            self.init(rawValue)
        }
        init(_ code: UInt16) { self = Defined(rawValue: code).map(Self.protocolCode) ?? (code < 4000 ? .applicationCode(code) : .privateCode(code)) }
        var raw: UInt16 {
            switch self {
            case .protocolCode(let c): return c.rawValue
            case .applicationCode(let c), .privateCode(let c): return c
            }
        }
    }

    public struct Response: Sendable {
        public enum Status: Sendable { case accept, reject }
        public var `subprotocol`: String? { selectedSubprotocol }
        public let status: Status, selectedSubprotocol: String?, additionalHeaders: [(name: String, value: String)]?
        public init(status: Status, subprotocol: String?, additionalHeaders: [(name: String, value: String)]? = nil) {
            (self.status, selectedSubprotocol, self.additionalHeaders) = (status, subprotocol, additionalHeaders)
        }
    }

    public class Options: NWProtocolOptions {
        public init(_ version: Version = .version13) {}
        /// Whether a pong goes out for each ping without the app's doing.
        public var autoReplyPing = false
        /// Both sides begin with frames at once.
        public var skipHandshake = false
        /// 0: no limit of the app's.
        public var maximumMessageSize = 0
        fileprivate(set) var headers: [(name: String, value: String)] = [], protocols: [String] = []
        fileprivate(set) var decide: (queue: DispatchQueue, handler: ([String], [(name: String, value: String)]) -> Response)?
        public func setAdditionalHeaders(_ headers: [(name: String, value: String)]) { self.headers = headers }
        public func setSubprotocols(_ subprotocols: [String]) { protocols = subprotocols }
        public func setClientRequestHandler(
            _ queue: DispatchQueue, handler: @escaping (_ subprotocols: [String], _ additionalHeaders: [(name: String, value: String)]) -> Response
        ) { decide = (queue, handler) }
        override func copy() -> NWProtocolOptions {
            let o = Options()
            (o.autoReplyPing, o.skipHandshake, o.maximumMessageSize) = (autoReplyPing, skipHandshake, maximumMessageSize)
            (o.headers, o.protocols, o.decide) = (headers, protocols, decide)
            return o
        }
    }

    public class Metadata: NWProtocolMetadata {
        override var of: NWProtocolDefinition? { definition }
        public let opcode: Opcode
        public var closeCode = CloseCode.protocolCode(.noStatusReceived)
        /// What the handshake of the message's connection ended with.
        public internal(set) var selectedSubprotocol: String?
        public internal(set) var additionalServerHeaders: [(String, String)]?
        fileprivate(set) var pong: (queue: DispatchQueue, handler: (NWError?) -> Void)?
        public init(opcode: Opcode) { self.opcode = opcode }
        /// For a ping: called when the other side has answered it.
        public func setPongHandler(_ queue: DispatchQueue, handler: @escaping (NWError?) -> Void) { pong = (queue, handler) }
    }
}

/// One connection's. All of it runs on the connection's own queue.
final class WebSocketLayer {
    enum Phase { case waiting, handshake, open, over }
    struct Message { let data: Data?, metadata: NWProtocolWebSocket.Metadata }

    let options: NWProtocolWebSocket.Options, server: Bool
    private(set) var phase = Phase.waiting
    private let frames: OpaquePointer
    private var head = Data(), key = ""
    private var subprotocol: String?, serverHeaders: [(name: String, value: String)] = []
    private var pongs: [(queue: DispatchQueue, handler: (NWError?) -> Void)] = []
    private(set) var inbox: [Message] = [], held = 0
    private var early: [() -> Void] = []  // sends from before the handshake's end
    private var fragmenting = false, closing = false
    private var end = NWError.posix(.ENOTCONN)  // why nothing more is sent

    // The connection's part
    var write: (Data, NWConnection.SendCompletion?, Int) -> Void = { _, _, _ in }
    var pong: (Data) -> Void = { _ in }
    var goOn: () -> Void = {}
    var refused: (NWConnection.SendCompletion, NWError) -> Void = { _, _ in }
    var opened: () -> Void = {}
    var failed: (NWError) -> Void = { _ in }

    init(_ options: NWProtocolWebSocket.Options, server: Bool) {
        self.options = options
        self.server = server
        frames = wsNew(server ? 1 : 0, max(0, options.maximumMessageSize))
    }
    deinit { wsFree(frames) }
    /// The app does not take what has arrived: nothing more is read for now.
    /// Each message counts, also an empty one.
    private static let each = 64
    var isFull: Bool { held > max(options.maximumMessageSize, 1 << 20) }
    func take() -> Message? {
        guard !inbox.isEmpty else { return nil }
        let m = inbox.removeFirst()
        held -= Self.each + (m.data?.count ?? 0)
        return m
    }

    /// The bytes can go: a client asks, a server waits to be asked.
    func begin(host: String, path: String) {
        guard !options.skipHandshake else { return open() }
        phase = .handshake
        guard !server else { return }
        var text = [CChar](repeating: 0, count: 25)
        wsKey(&text)
        key = String(cString: text)
        var lines = ["GET \(path) HTTP/1.1", "Host: \(host)", "Upgrade: websocket", "Connection: Upgrade", "Sec-WebSocket-Key: \(key)", "Sec-WebSocket-Version: 13"]
        if !options.protocols.isEmpty { lines.append("Sec-WebSocket-Protocol: " + options.protocols.joined(separator: ", ")) }
        write(Self.head(lines, options.headers), nil, 0)
    }
    private static func head(_ lines: [String], _ more: [(name: String, value: String)]) -> Data {
        // A line break in a value would begin a header of its own.
        let more = more.filter { !($0.name + $0.value).unicodeScalars.contains { $0 == "\r" || $0 == "\n" } }.map { "\($0.name): \($0.value)" }
        return Data((lines + more + ["", ""]).joined(separator: "\r\n").utf8)
    }
    private func open() {
        phase = .open
        opened()
        let waiting = early
        early = []
        waiting.forEach { $0() }
    }
    private func fail(_ error: NWError) {
        guard phase != .over else { return }
        phase = .over
        failed(error)
    }

    func feed(_ bytes: UnsafeRawBufferPointer) {
        if phase == .handshake {
            head.append(contentsOf: bytes)
            guard let end = head.range(of: Data("\r\n\r\n".utf8)) else {
                if head.count > 1 << 16 { fail(.posix(.EPROTO)) }
                return
            }
            let text = head[..<end.upperBound], rest = Data(head[end.upperBound...])
            head = Data()
            guard !text.contains(0) else { return fail(.posix(.EPROTO)) }
            shake(String(decoding: text, as: UTF8.self), rest)
        } else if phase == .open {
            _ = wsFeed(frames, bytes.baseAddress, bytes.count)
            pump()
        }
    }
    private func value(_ head: String, _ name: String) -> String? {
        var text = [CChar](repeating: 0, count: 4096)
        return wsHeader(head, name, &text, text.count) > 0 ? String(cString: text) : nil
    }
    private static let own: Set<String> = ["host", "upgrade", "connection", "sec-websocket-key", "sec-websocket-version", "sec-websocket-accept", "sec-websocket-protocol"]
    private func others(_ head: String) -> [(name: String, value: String)] {
        head.components(separatedBy: "\r\n").dropFirst().compactMap { line in
            guard let colon = line.firstIndex(of: ":"), !Self.own.contains(line[..<colon].lowercased()) else { return nil }
            return (String(line[..<colon]), line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces))
        }
    }
    private func accept(_ key: String) -> String {
        var text = [CChar](repeating: 0, count: 29)
        wsAccept(key, &text)
        return String(cString: text)
    }
    private func shake(_ head: String, _ rest: Data) {
        func go() {
            open()
            if !rest.isEmpty { rest.withUnsafeBytes { feed($0) } }
        }
        let asked = value(head, "Sec-WebSocket-Protocol")
        if !server {
            // UNDOCUMENTED: which error a refused handshake gives.
            let status = head.split(separator: " ", maxSplits: 2).dropFirst().first
            guard head.hasPrefix("HTTP/1.1 "), status == "101", wsIsUpgrade(head) == 1, value(head, "Sec-WebSocket-Accept") == accept(key),
                  value(head, "Sec-WebSocket-Extensions") == nil, asked.map(options.protocols.contains) ?? true else { return fail(.posix(.ECONNABORTED)) }
            subprotocol = asked
            serverHeaders = others(head)
            return go()
        }
        func refuse(_ status: String, _ more: [(name: String, value: String)] = []) {
            write(Self.head(["HTTP/1.1 \(status)", "Connection: close", "Content-Length: 0"], more), .contentProcessed { [weak self] _ in self?.fail(.posix(.ECONNABORTED)) }, 0)
        }
        guard head.hasPrefix("GET "), head.prefix(while: { $0 != "\r\n" }).hasSuffix(" HTTP/1.1"), wsIsUpgrade(head) == 1, let key = value(head, "Sec-WebSocket-Key"),
              Data(base64Encoded: key)?.count == 16 else { return refuse("400 Bad Request") }
        guard value(head, "Sec-WebSocket-Version") == "13" else { return refuse("426 Upgrade Required", [("Sec-WebSocket-Version", "13")]) }
        let wanted = asked?.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } ?? []
        func answer(_ r: NWProtocolWebSocket.Response) {
            guard r.status == .accept else { return refuse("403 Forbidden", r.additionalHeaders ?? []) }
            subprotocol = r.selectedSubprotocol
            var lines = ["HTTP/1.1 101 Switching Protocols", "Upgrade: websocket", "Connection: Upgrade", "Sec-WebSocket-Accept: \(accept(key))"]
            if let p = subprotocol { lines.append("Sec-WebSocket-Protocol: \(p)") }
            write(Self.head(lines, r.additionalHeaders ?? []), nil, 0)
            go()
        }
        guard let decide = options.decide else {
            return answer(.init(status: .accept, subprotocol: options.protocols.first(where: wanted.contains), additionalHeaders: options.headers))
        }
        let headers = others(head)
        decide.queue.async { [weak self] in
            let r = decide.handler(wanted, headers)
            self?.later { answer(r) }
        }
    }
    /// Back on the connection's queue.
    var later: (@escaping () -> Void) -> Void = { $0() }

    /// There may be frames that have arrived and were not looked at: `pump` takes some at a time, and asks to be called again.
    private(set) var hasMore = false
    func pump() {
        var e = WSEvent(), left = 256
        hasMore = false
        while phase == .open {
            if left == 0 { hasMore = true; return goOn() }
            left -= 1
            let r = wsNext(frames, &e)
            if r == 0 { return }
            if r < 0 {
                write(closing(-r, Data()), nil, 0)
                return fail(.posix(r == -1009 ? .EMSGSIZE : .EPROTO))  // UNDOCUMENTED: the latter
            }
            let data = Data(UnsafeBufferPointer(start: e.data, count: e.count))
            switch e.opcode {
            case 9:
                if options.autoReplyPing { pong(frame(10, true, data)) } else { got(.ping, data) }
            case 10:
                if pongs.isEmpty { got(.pong, data); break }
                let pong = pongs.removeFirst()
                pong.queue.async { pong.handler(nil) }
            case 8:
                // The app gets the close as a message; the answer that RFC 6455 wants goes out by itself, unless this is the answer.
                if !closing { write(closing(e.code == 1005 ? 0 : e.code, Data()), nil, 0) }
                closing = true
                got(.close, data) { $0.closeCode = .init(UInt16(e.code)) }
                phase = .over
                ended()
            default: got(e.opcode == 1 ? .text : .binary, data)
            }
        }
    }
    var ended: () -> Void = {}  // both sides have said all
    /// The connection's own: what the handshake ended with. UNDOCUMENTED: its opcode.
    func metadata(_ definition: NWProtocolDefinition) -> NWProtocolMetadata? {
        guard definition == NWProtocolWebSocket.definition else { return nil }
        let m = NWProtocolWebSocket.Metadata(opcode: .cont)
        m.selectedSubprotocol = subprotocol
        m.additionalServerHeaders = serverHeaders
        return m
    }
    private func got(_ opcode: NWProtocolWebSocket.Opcode, _ data: Data, _ set: (NWProtocolWebSocket.Metadata) -> Void = { _ in }) {
        let m = NWProtocolWebSocket.Metadata(opcode: opcode)
        m.selectedSubprotocol = subprotocol
        m.additionalServerHeaders = serverHeaders
        set(m)
        held += Self.each + data.count
        inbox.append(Message(data: data, metadata: m))
    }

    private func frame(_ opcode: Int32, _ final: Bool, _ data: Data) -> Data {
        var out = Data(count: data.count + 14)
        let n = out.withUnsafeMutableBytes { o in data.withUnsafeBytes { wsFrame(opcode, final ? 1 : 0, server ? 0 : 1, $0.baseAddress, $0.count, o.baseAddress) } }
        out.removeSubrange(n...)
        return out
    }
    private func closing(_ code: Int32, _ reason: Data) -> Data {
        var out = Data(count: 140)
        let n = out.withUnsafeMutableBytes { o in reason.withUnsafeBytes { wsCloseFrame(code, server ? 0 : 1, $0.baseAddress, $0.count, o.baseAddress) } }
        out.removeSubrange(n...)
        return out
    }
    func send(_ data: Data?, _ metadata: NWProtocolWebSocket.Metadata?, complete: Bool, _ completion: NWConnection.SendCompletion) {
        // Behind a close of either side nothing may follow: RFC 6455, 5.5.1.  UNDOCUMENTED: which error
        if phase == .over || closing { return refused(completion, end) }
        guard phase == .open else {
            early.append { self.send(data, metadata, complete: complete, completion) }
            return
        }
        let data = data ?? Data()
        switch metadata?.opcode {
        case .close:
            closing = true
            let code = metadata!.closeCode.raw
            write(closing(code == 1005 ? 0 : Int32(code), data), completion, data.count)
        case .ping:
            if let pong = metadata?.pong { pongs.append(pong) }
            write(frame(9, true, data.prefix(125)), completion, min(125, data.count))
        case .pong: write(frame(10, true, data.prefix(125)), completion, min(125, data.count))
        case let kind:  // UNDOCUMENTED: a message without metadata is binary
            write(frame(fragmenting || kind == .cont ? 0 : kind == .text ? 1 : 2, complete, data), completion, data.count)
            fragmenting = !complete
        }
    }
    func finish(_ error: NWError) {
        phase = .over
        end = error
        for p in pongs { p.queue.async { p.handler(error) } }
        pongs = []
        let waiting = early
        early = []
        waiting.forEach { $0() }
    }
}
