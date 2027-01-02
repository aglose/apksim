import Darwin
import Foundation

public enum NWError: Error, Equatable, CustomNSError, CustomDebugStringConvertible {
    case posix(POSIXErrorCode), dns(Int32), tls(Int32)
    public var debugDescription: String {
        switch self {
        case .posix(let code): return "\(code): \(String(cString: strerror(code.rawValue)))"
        case .dns(let code):
            let names: [Int32: String] = [-65540: "BadParam", -65548: "NameConflict", -65555: "NoAuth", -65570: "PolicyDenied"]
            return "\(code)" + (names[code].map { ": \($0)" } ?? "")
        case .tls(let code): return "\(code)"
        }
    }
    // UNDOCUMENTED: the domain. The number is the one that the case has.
    public static var errorDomain: String { "Network.NWError" }
    public var errorCode: Int {
        switch self {
        case .posix(let code): return Int(code.rawValue)
        case .dns(let code), .tls(let code): return Int(code)
        }
    }
    init(_ code: Int32) { self = .posix(POSIXErrorCode(rawValue: code) ?? .EIO) }
}

private func parseIP(_ text: String, family: Int32) -> Data? {
    guard !text.utf8.contains(0) else { return nil }
    var bytes = [UInt8](repeating: 0, count: family == AF_INET ? 4 : 16)
    guard inet_pton(family, text, &bytes) == 1 else { return nil }
    return Data(bytes)
}

private func formatIP(_ data: Data) -> String {
    var bytes = [CChar](repeating: 0, count: 46)
    data.withUnsafeBytes { (p: UnsafeRawBufferPointer) in
        _ = inet_ntop(data.count == 4 ? AF_INET : AF_INET6, p.baseAddress, &bytes, 46)
    }
    return String(cString: bytes)
}

public protocol IPAddress: Sendable {
    init?(_ string: String)
    init?(_ rawValue: Data, _ interface: NWInterface?)
    var rawValue: Data { get }
    var interface: NWInterface? { get }
    var isLoopback: Bool { get }
    var isLinkLocal: Bool { get }
    var isMulticast: Bool { get }
}

public struct IPv4Address: IPAddress, Hashable, CustomDebugStringConvertible {
    public let rawValue: Data
    public let interface: NWInterface?
    public init?(_ rawValue: Data, _ interface: NWInterface? = nil) {
        guard rawValue.count == 4 else { return nil }
        self.rawValue = Data(rawValue)
        self.interface = interface
    }
    public var isLoopback: Bool { rawValue[0] == 127 }
    public var isLinkLocal: Bool { rawValue[0] == 169 && rawValue[1] == 254 }
    public var isMulticast: Bool { rawValue[0] & 0xf0 == 224 }
    public init?(_ text: String) {
        guard let bytes = parseIP(text, family: AF_INET) else { return nil }
        rawValue = bytes
        interface = nil
    }
    public static let any = IPv4Address("0.0.0.0")!
    public static let broadcast = IPv4Address("255.255.255.255")!
    public static let allHostsGroup = IPv4Address("224.0.0.1")!
    public static let allRoutersGroup = IPv4Address("224.0.0.2")!
    public static let allReportsGroup = IPv4Address("224.0.0.22")!
    public static let mdnsGroup = IPv4Address("224.0.0.251")!
    public static let loopback = IPv4Address("127.0.0.1")!
    public var debugDescription: String { formatIP(rawValue) }
}

public struct IPv6Address: IPAddress, Hashable, CustomDebugStringConvertible {
    public let rawValue: Data
    public let interface: NWInterface?
    public init?(_ rawValue: Data, _ interface: NWInterface? = nil) {
        guard rawValue.count == 16 else { return nil }
        self.rawValue = Data(rawValue)
        self.interface = interface
    }
    public var isLoopback: Bool { rawValue == Self.loopback.rawValue }
    public var isLinkLocal: Bool { rawValue[0] == 0xfe && rawValue[1] & 0xc0 == 0x80 }
    public var isMulticast: Bool { rawValue[0] == 0xff }
    public init?(_ text: String) {
        guard let bytes = parseIP(text, family: AF_INET6) else { return nil }
        rawValue = bytes
        interface = nil
    }
    public var isAny: Bool { rawValue == Self.any.rawValue }
    public enum Scope: UInt8, Sendable { case nodeLocal = 1, linkLocal = 2, siteLocal = 5, organizationLocal = 8, global = 14 }
    public var multicastScope: Scope? { isMulticast ? Scope(rawValue: rawValue[1] & 15) : nil }
    public var is6to4: Bool { rawValue[0] == 0x20 && rawValue[1] == 0x02 }
    public var isUniqueLocal: Bool { rawValue[0] & 0xfe == 0xfc }
    public var isIPv4Mapped: Bool {
        rawValue[10] == 0xff && rawValue[11] == 0xff && rawValue.prefix(10).allSatisfy { $0 == 0 }
    }
    // This spelling is part of Network's public API. Neither :: nor ::1 is an embedded IPv4 address.
    public var isIPv4Compatabile: Bool {
        rawValue.prefix(12).allSatisfy { $0 == 0 } && !isAny && !isLoopback
    }
    public var asIPv4: IPv4Address? {
        guard isIPv4Mapped || isIPv4Compatabile else { return nil }
        return IPv4Address(Data(rawValue.suffix(4)), interface)
    }
    public static let any = IPv6Address("::")!
    public static let broadcast = any
    public static let nodeLocalNodes = IPv6Address("ff01::1")!
    public static let linkLocalNodes = IPv6Address("ff02::1")!
    public static let linkLocalRouters = IPv6Address("ff02::2")!
    public static let loopback = IPv6Address("::1")!
    public var debugDescription: String { formatIP(rawValue) }
}

public enum NWEndpoint: Hashable, CustomDebugStringConvertible, Sendable {
    // UNDOCUMENTED: the text. An address of IPv6 stands in brackets, as in a URL.
    public var debugDescription: String {
        switch self {
        case .hostPort(host: .ipv6(let ip), port: let port): return "[\(ip)]:\(port)"
        case .hostPort(host: let host, port: let port): return "\(host):\(port)"
        case .service(name: let name, type: let type, domain: let domain, interface: let interface):
            return ([name, type, domain].filter { !$0.isEmpty }.joined(separator: ".")) + (interface.map { "%\($0)" } ?? "")
        case .unix(path: let path): return path
        case .url(let url): return url.absoluteString
        }
    }
    case hostPort(host: Host, port: Port)
    case service(name: String, type: String, domain: String, interface: NWInterface?)
    case unix(path: String)
    case url(URL)

    public var interface: NWInterface? {
        switch self {
        case .hostPort(let host, _): return host.interface
        case .service(_, _, _, let interface): return interface
        default: return nil
        }
    }
    public init?(copying endpoint: NWEndpoint, newPort: Port) {
        guard case .hostPort(let host, _) = endpoint else { return nil }
        self = .hostPort(host: host, port: newPort)
    }

    public enum Host: Hashable, ExpressibleByStringLiteral, CustomDebugStringConvertible, Sendable {
        case name(String, NWInterface?)
        case ipv4(IPv4Address)
        case ipv6(IPv6Address)
        public init(_ name: String) {
            if let ip = IPv4Address(name) { self = .ipv4(ip) }
            else if let ip = IPv6Address(name) { self = .ipv6(ip) }
            else { self = .name(name, nil) }
        }
        public init(stringLiteral value: String) { self.init(value) }
        public var debugDescription: String {
            switch self {
            case .name(let name, _): return name
            case .ipv4(let ip): return ip.debugDescription
            case .ipv6(let ip): return ip.debugDescription
            }
        }
        public var interface: NWInterface? {
            switch self {
            case .name(_, let scope): return scope
            case .ipv4(let ip): return ip.interface
            case .ipv6(let ip): return ip.interface
            }
        }
        var isLoopback: Bool {
            switch self {
            case .name(let name, _): return name.lowercased() == "localhost"
            case .ipv4(let ip): return ip.rawValue.first == 127
            case .ipv6(let ip): return ip.isLoopback
            }
        }
    }

    public struct Port: RawRepresentable, Hashable, ExpressibleByIntegerLiteral, CustomDebugStringConvertible, Sendable {
        public let rawValue: UInt16
        public init?(rawValue: UInt16) { self.rawValue = rawValue }
        public init(integerLiteral value: UInt16) { rawValue = value }
        public init?(_ name: String) {
            if let value = UInt16(name) { rawValue = value }
            else {
                guard !name.utf8.contains(0), let service = getservbyname(name, "tcp") else { return nil }
                rawValue = UInt16(bigEndian: UInt16(truncatingIfNeeded: service.pointee.s_port))
            }
        }
        public static let any: Port = 0
        public static let ssh: Port = 22
        public static let smtp: Port = 25
        public static let pop: Port = 110
        public static let imap: Port = 143
        public static let imaps: Port = 993
        public static let socks: Port = 1080
        public static let http: Port = 80
        public static let https: Port = 443
        public var debugDescription: String { String(rawValue) }
    }
}
