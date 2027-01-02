// The protocols under a connection: their options, and what is known of them on a connection or with a message.
// UNDOCUMENTED: what the options are by default (nothing asked for, the system's way), and the names of the definitions.
// Not here: QUIC, and the security API's functions for TLS.
import Darwin
import Foundation
import Network

public class NWProtocolOptions: @unchecked Sendable {
    func copy() -> NWProtocolOptions { self }
}
public class NWProtocolDefinition: Equatable, CustomDebugStringConvertible, @unchecked Sendable {
    public final let name: String
    init(name: String) { self.name = name }
    public static func == (a: NWProtocolDefinition, b: NWProtocolDefinition) -> Bool { a === b }
    public var debugDescription: String { name }
}
public class NWProtocolMetadata: @unchecked Sendable {
    /// Whose it is.
    var of: NWProtocolDefinition? { nil }
}
public class NWProtocol: @unchecked Sendable {}

/// Sets an option of a socket. A failure leaves the system's way, as these only tune it.
private func set(_ fd: Int32, _ level: Int32, _ option: Int32, _ value: Int) {
    var v = Int32(clamping: value)
    _ = setsockopt(fd, level, option, &v, socklen_t(MemoryLayout<Int32>.size))
}
private func number(_ fd: Int32, _ option: Int32) -> UInt32 {
    var v: Int32 = 0, n = socklen_t(MemoryLayout<Int32>.size)
    return getsockopt(fd, SOL_SOCKET, option, &v, &n) == 0 ? UInt32(max(0, v)) : 0
}

public class NWProtocolTCP: NWProtocol {
    public static let definition = NWProtocolDefinition(name: "tcp")
    public class Options: NWProtocolOptions {
        public override init() {}
        // 0: what the system does.
        public var connectionTimeout: Int = 0
        public var noDelay = false
        public var enableKeepalive = false
        public var keepaliveIdle = 0
        public var keepaliveInterval = 0
        public var keepaliveCount = 0
        public var maximumSegmentSize = 0
        // How the segments go, which the system decides here whatever is asked.
        public var enableFastOpen = false
        public var noOptions = false
        public var noPush = false
        public var disableAckStretching = false
        public var disableECN = false
        // When a connection is given up.
        public var retransmitFinDrop = false { didSet { if retransmitFinDrop { networkGap("Network: TCP's drop after a lost FIN") } } }
        public var connectionDropTime = 0 { didSet { if connectionDropTime != 0 { networkGap("Network: TCP's connectionDropTime") } } }
        public var persistTimeout = 0 { didSet { if persistTimeout != 0 { networkGap("Network: TCP's persistTimeout") } } }
        override func copy() -> NWProtocolOptions {
            let o = Options()
            (o.connectionTimeout, o.noDelay, o.enableKeepalive) = (connectionTimeout, noDelay, enableKeepalive)
            (o.keepaliveIdle, o.keepaliveInterval, o.keepaliveCount) = (keepaliveIdle, keepaliveInterval, keepaliveCount)
            (o.maximumSegmentSize, o.enableFastOpen, o.noOptions, o.noPush) = (maximumSegmentSize, enableFastOpen, noOptions, noPush)
            (o.disableAckStretching, o.disableECN, o.retransmitFinDrop) = (disableAckStretching, disableECN, retransmitFinDrop)
            (o.connectionDropTime, o.persistTimeout) = (connectionDropTime, persistTimeout)
            return o
        }
        func tune(_ fd: Int32) {
            if noDelay { set(fd, IPPROTO_TCP, TCP_NODELAY, 1) }
            if maximumSegmentSize > 0 { set(fd, IPPROTO_TCP, TCP_MAXSEG, maximumSegmentSize) }
            guard enableKeepalive else { return }
            set(fd, SOL_SOCKET, SO_KEEPALIVE, 1)
            if keepaliveIdle > 0 { set(fd, IPPROTO_TCP, TCP_KEEPALIVE, keepaliveIdle) }
            if keepaliveInterval > 0 { set(fd, IPPROTO_TCP, TCP_KEEPINTVL, keepaliveInterval) }
            if keepaliveCount > 0 { set(fd, IPPROTO_TCP, TCP_KEEPCNT, keepaliveCount) }
        }
    }
    /// A connection's. UNDOCUMENTED: what it says of one that is over; here that nothing is free.
    public class Metadata: NWProtocolMetadata {
        private weak var connection: NWConnection?
        init(_ connection: NWConnection) { self.connection = connection }
        override var of: NWProtocolDefinition? { definition }
        private func room(_ size: Int32, _ used: Int32) -> UInt32 {
            connection?.withSocket { fd in
                let all = number(fd, size), taken = number(fd, used)
                return all > taken ? all - taken : 0
            } ?? 0
        }
        public var availableSendBuffer: UInt32 { room(SO_SNDBUF, SO_NWRITE) }
        public var availableReceiveBuffer: UInt32 { room(SO_RCVBUF, SO_NREAD) }
        /// A wish: the system decides packet pacing here whatever is asked.
        public func setMaximumPacingRateBytesPerSecond(_ maximumPacingRateBytesPerSecond: UInt64?) {
            _ = maximumPacingRateBytesPerSecond
        }
    }
}

public class NWProtocolUDP: NWProtocol {
    public static let definition = NWProtocolDefinition(name: "udp")
    public class Options: NWProtocolOptions {
        public override init() {}
        /// A wish: datagrams have a checksum here either way.
        public var preferNoChecksum = false
        override func copy() -> NWProtocolOptions {
            let o = Options()
            o.preferNoChecksum = preferNoChecksum
            return o
        }
    }
    public class Metadata: NWProtocolMetadata {
        public override init() {}
        override var of: NWProtocolDefinition? { definition }
    }
}

public class NWProtocolIP: NWProtocol {
    public static let definition = NWProtocolDefinition(name: "ip")
    public enum ECN: Sendable { case nonECT, ect0, ect1, ce }
    public class Options: NWProtocolOptions {
        public enum Version: Sendable { case any, v4, v6 }
        public enum AddressPreference: Sendable { case `default`, stable, temporary }
        override init() {}
        public var version: Version = .any
        /// 0: the system's.
        public var hopLimit: UInt8 = 0
        public var shouldCalculateReceiveTime = false
        public var useMinimumMTU = false { didSet { if useMinimumMTU { networkGap("Network: IP's useMinimumMTU") } } }
        public var disableFragmentation = false { didSet { if disableFragmentation { networkGap("Network: IP's disableFragmentation") } } }
        public var disableMulticastLoopback = false
        public var localAddressPreference = AddressPreference.default
        override func copy() -> NWProtocolOptions {
            let o = Options()
            (o.version, o.hopLimit, o.shouldCalculateReceiveTime, o.useMinimumMTU) = (version, hopLimit, shouldCalculateReceiveTime, useMinimumMTU)
            (o.disableFragmentation, o.disableMulticastLoopback) = (disableFragmentation, disableMulticastLoopback)
            o.localAddressPreference = localAddressPreference
            return o
        }
        /// Of the socket that connects: the one that its address wants is taken, the other fails.
        func tune(_ fd: Int32) {
            if hopLimit > 0 {
                set(fd, IPPROTO_IP, IP_TTL, Int(hopLimit))
                set(fd, IPPROTO_IPV6, IPV6_UNICAST_HOPS, Int(hopLimit))
            }
            if disableMulticastLoopback {
                set(fd, IPPROTO_IP, IP_MULTICAST_LOOP, 0)
                set(fd, IPPROTO_IPV6, IPV6_MULTICAST_LOOP, 0)
            }
        }
    }
    public class Metadata: NWProtocolMetadata {
        public override init() {}
        override var of: NWProtocolDefinition? { definition }
        public var ecn = ECN.nonECT
        public var serviceClass = NWParameters.ServiceClass.bestEffort
        @discardableResult public func ecn(_ ecn: NWProtocolIP.ECN) -> Self {
            self.ecn = ecn
            return self
        }
        @discardableResult public func serviceClass(_ serviceClass: NWParameters.ServiceClass) -> Self {
            self.serviceClass = serviceClass
            return self
        }
        /// UNDOCUMENTED: which clock, and what it says when it was not asked for; here the one of `CLOCK_MONOTONIC_RAW`, and 0. It is when
        /// the connection has read the datagram.
        public internal(set) var receiveTime: UInt64 = 0
        /// Whether a datagram with this goes like any other.
        var isPlain: Bool { ecn == .nonECT && serviceClass == .bestEffort }
    }
}

private final class TLSConfiguration: NSObject, OS_sec_protocol_options {}
private final class TLSState: NSObject, OS_sec_protocol_metadata {}
public class NWProtocolTLS: NWProtocol {
    public static let definition = NWProtocolDefinition(name: "tls")
    public class Options: NWProtocolOptions {
        public override init() {}
        private let configuration = TLSConfiguration()
        public var securityProtocolOptions: sec_protocol_options_t {
            networkGap("Network: TLS security options")
            return configuration
        }
    }
    public class Metadata: NWProtocolMetadata {
        override init() {}
        override var of: NWProtocolDefinition? { definition }
        private let state = TLSState()
        public var securityProtocolMetadata: sec_protocol_metadata_t {
            networkGap("Network: what TLS has negotiated")
            return state
        }
    }
}
