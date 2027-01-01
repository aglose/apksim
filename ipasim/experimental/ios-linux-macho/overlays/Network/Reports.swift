import Dispatch
import Foundation
import Darwin

extension NWInterface {
    public enum RadioType: Sendable {
        case cell(Cellular), wifi(WiFi)
        public enum Cellular: Sendable {
            case cdma, gsm, lte, evdo, wcdma
            case dualConnectivity5G(NewRadio5GVariant), standalone5G(NewRadio5GVariant)
            public enum NewRadio5GVariant: Sendable { case sub6GHz, mmWave }
        }
        public enum WiFi: Sendable { case a, b, g, n, ac, ax }
    }
}

extension NWConnection {
    public struct EstablishmentReport: Sendable, CustomDebugStringConvertible {
        public struct Handshake: Sendable {
            public let definition: NWProtocolDefinition
            public let handshakeDuration: TimeInterval
            public let handshakeRTT: TimeInterval
        }
        public struct Resolution: Sendable {
            public enum DNSProtocol: Sendable { case unknown, udp, tcp, tls, https }
            public enum Source: Sendable { case cache, expiredCache, query }
            public let duration: TimeInterval
            public let endpointCount: Int
            public let preferredEndpoint: NWEndpoint
            public let successfulEndpoint: NWEndpoint
            public let source: Source
            public var dnsProtocol: DNSProtocol { .unknown }
        }
        public let duration: TimeInterval
        public let attemptStartedAfterInterval: TimeInterval
        public let previousAttemptCount: Int
        public let resolutions: [Resolution]
        public let handshakes: [Handshake]
        public let proxyConfigured: Bool
        public let usedProxy: Bool
        public let proxyEndpoint: NWEndpoint?
        public var debugDescription: String {
            "EstablishmentReport(duration: \(duration), handshakes: \(handshakes.map { $0.definition.name }))"
        }
    }

    public struct DataTransferReport: Sendable, CustomDebugStringConvertible {
        public struct PathReport: Sendable {
            public let interface: NWInterface
            public var radioType: NWInterface.RadioType? { nil } // no radio on this host
            public let receivedApplicationByteCount, sentApplicationByteCount: UInt64
            public let receivedTransportByteCount, sentTransportByteCount: UInt64
            public let receivedIPPacketCount, sentIPPacketCount: UInt64
            public let retransmittedTransportByteCount: UInt64
            // Linux reports duplicate and reordered segments, not their byte counts.
            public let receivedTransportDuplicateByteCount: UInt64 = 0
            public let receivedTransportOutOfOrderByteCount: UInt64 = 0
            public let transportMinimumRTT, transportSmoothedRTT, transportRTTVariance: TimeInterval
        }
        public let aggregatePathReport: PathReport
        public let pathReports: [PathReport]
        public let duration: TimeInterval
        public var debugDescription: String {
            "DataTransferReport(sent: \(aggregatePathReport.sentApplicationByteCount), received: \(aggregatePathReport.receivedApplicationByteCount))"
        }
    }

    // Boundaries are serialized with reads and writes, including calls made before start.
    // UNDOCUMENTED: repeated collections return the first result, without extending the interval.
    public class PendingDataTransferReport: @unchecked Sendable {
        private let io: DispatchQueue
        private var start: TransferSample?
        private var result: DataTransferReport?
        private var sample: (() -> TransferSample)?

        init(_ io: DispatchQueue, sample: @escaping () -> TransferSample) {
            self.io = io
            self.sample = sample
            io.async { self.start = sample() }
        }
        @preconcurrency public func collect(queue: DispatchQueue, completion: @escaping @Sendable (DataTransferReport) -> Void) {
            io.async {
                if let sample = self.sample, let start = self.start {
                    self.result = sample().report(since: start)
                    self.sample = nil
                    self.start = nil
                }
                let report = self.result!
                queue.async { completion(report) }
            }
        }
    }
}

@_silgen_name("apx_nw_tcp_stats") private func tcpStats(_ fd: Int32, _ values: UnsafeMutablePointer<UInt64>) -> Int32
func networkTime() -> TimeInterval { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 }

// A connection has one fixed route. Track application bytes at delivery and
// transport bytes at the stream boundary, including framing and excluding TLS overhead.
struct TransferSample {
    var time = networkTime()
    var interface: NWInterface?
    var delivered: UInt64 = 0, sent: UInt64 = 0
    var read: UInt64 = 0, written: UInt64 = 0
    var packetsIn: UInt64 = 0, packetsOut: UInt64 = 0, retransmitted: UInt64 = 0
    var minimum: TimeInterval = 0, smoothed: TimeInterval = 0, variance: TimeInterval = 0

    mutating func sampleTCP(_ fd: Int32) {
        var v = [UInt64](repeating: 0, count: 6)
        guard tcpStats(fd, &v) == 0 else { return }
        (packetsIn, packetsOut, retransmitted) = (v[0], v[1], v[2])
        (minimum, smoothed, variance) = (Double(v[3]) / 1e6, Double(v[4]) / 1e6, Double(v[5]) / 1e6)
    }
    func report(since before: Self) -> NWConnection.DataTransferReport {
        let path = NWConnection.DataTransferReport.PathReport(
            interface: interface ?? NWInterface(type: .other, name: "", index: 0),
            receivedApplicationByteCount: delivered &- before.delivered, sentApplicationByteCount: sent &- before.sent,
            receivedTransportByteCount: read &- before.read, sentTransportByteCount: written &- before.written,
            receivedIPPacketCount: UInt64(UInt32(truncatingIfNeeded: packetsIn &- before.packetsIn)),
            sentIPPacketCount: UInt64(UInt32(truncatingIfNeeded: packetsOut &- before.packetsOut)),
            retransmittedTransportByteCount: retransmitted &- before.retransmitted,
            transportMinimumRTT: minimum, transportSmoothedRTT: smoothed, transportRTTVariance: variance)
        return .init(aggregatePathReport: path, pathReports: interface == nil ? [] : [path], duration: time - before.time)
    }
}
