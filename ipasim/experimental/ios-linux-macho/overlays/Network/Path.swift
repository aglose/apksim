@_exported import Network
import Foundation
import Dispatch
import Darwin

@_silgen_name("apx_gap") func networkGap(_ what: UnsafePointer<CChar>)

// The caller can read state and replace a handler while a queue delivers an event.
// Never call into app code (including deinit of a replaced handler) with the lock held.
@propertyWrapper public final class _ApxNetworkLocked<Value> {
    private let lock = NSLock()
    private var value: Value
    public init(wrappedValue: Value) { value = wrappedValue }
    public var wrappedValue: Value {
        get { lock.lock(); defer { lock.unlock() }; return value }
        set {
            lock.lock()
            let old = value
            value = newValue
            lock.unlock()
            withExtendedLifetime(old) {}
        }
    }
}

public struct NWInterface: Hashable, CustomDebugStringConvertible, Sendable {
    public enum InterfaceType: Hashable, Sendable { case other, wifi, cellular, wiredEthernet, loopback }
    static let loopback = NWInterface(type: .loopback, name: "lo0", index: 1)
    static let wifi = NWInterface(type: .wifi, name: "en0", index: 2)
    public let type: InterfaceType
    public let name: String
    public let index: Int
    public var debugDescription: String { name }
}

public struct NWPath: Equatable, CustomDebugStringConvertible, Sendable {
    public var debugDescription: String {
        "\(status)" + (availableInterfaces.isEmpty ? "" : ", interface: " + availableInterfaces.map(\.name).joined(separator: ", "))
            + (supportsIPv4 ? ", ipv4" : "") + (supportsIPv6 ? ", ipv6" : "") + (supportsDNS ? ", dns" : "")
    }
    public enum Status: Equatable, Sendable { case satisfied, unsatisfied, requiresConnection }
    public let status: Status
    public let availableInterfaces: [NWInterface]
    public let localEndpoint: NWEndpoint?
    public let remoteEndpoint: NWEndpoint?
    public enum LinkQuality: Hashable, Sendable { case unknown, minimal, moderate, good }
    public enum UnsatisfiedReason: Hashable, Sendable { case notAvailable, cellularDenied, wifiDenied, localNetworkDenied, vpnInactive }
    // The simulated interfaces have no radio metrics or per-app denial reason.
    public var linkQuality: LinkQuality { .unknown }
    public var unsatisfiedReason: UnsatisfiedReason { .notAvailable }
    public var isUltraConstrained: Bool { false }
    public var isExpensive: Bool { false }
    public var isConstrained: Bool { false }
    public var supportsIPv4: Bool { status == .satisfied && !supportsIPv6 }
    public var supportsIPv6: Bool {
        if case .hostPort(.ipv6, _) = localEndpoint { return true }
        return false
    }
    public var supportsDNS: Bool { usesInterfaceType(.wifi) }
    public var gateways: [NWEndpoint] {
        networkGap("Network: path gateways")
        return []
    }
    public func usesInterfaceType(_ type: NWInterface.InterfaceType) -> Bool {
        availableInterfaces.contains { $0.type == type }
    }

    init(online: Bool, local: NWEndpoint? = nil, remote: NWEndpoint? = nil) {
        status = online ? .satisfied : .unsatisfied
        localEndpoint = local
        remoteEndpoint = remote
        // Same interface as the simulated device in Reachability.m.
        if !online { availableInterfaces = [] }
        else if case let .hostPort(host, _) = remote, host.isLoopback {
            availableInterfaces = [.loopback]
        } else { availableInterfaces = [.wifi] }
    }
}

private extension NWInterface.InterfaceType {
    var native: nw_interface_type_t {
        switch self {
        case .other: return nw_interface_type_other
        case .wifi: return nw_interface_type_wifi
        case .cellular: return nw_interface_type_cellular
        case .wiredEthernet: return nw_interface_type_wired
        case .loopback: return nw_interface_type_loopback
        }
    }
}

public final class NWPathMonitor: @unchecked Sendable, CustomDebugStringConvertible {
    public var debugDescription: String { "NWPathMonitor(path: \(currentPath))" }
    private let monitor: nw_path_monitor_t
    private let lifecycle = NSLock()
    private var cancelled = false
    private var watchers: [Int: AsyncStream<NWPath>.Continuation] = [:], watcher = 0, known = false  // under `lifecycle`
    @_ApxNetworkLocked public private(set) var queue: DispatchQueue? = nil
    @_ApxNetworkLocked public private(set) var currentPath = NWPath(online: false)
    @_ApxNetworkLocked public var pathUpdateHandler: ((NWPath) -> Void)? = nil

    public init() { monitor = nw_path_monitor_create() }
    public init(requiredInterfaceType: NWInterface.InterfaceType) {
        monitor = nw_path_monitor_create_with_type(requiredInterfaceType.native)
    }
    public init(prohibitedInterfaceTypes: [NWInterface.InterfaceType]) {
        monitor = nw_path_monitor_create()
        for type in prohibitedInterfaceTypes { nw_path_monitor_prohibit_interface_type(monitor, type.native) }
    }
    public func start(queue: DispatchQueue) {
        lifecycle.lock()
        defer { lifecycle.unlock() }
        guard self.queue == nil && !cancelled else { return }
        self.queue = queue
        nw_path_monitor_set_queue(monitor, queue)
        nw_path_monitor_set_update_handler(monitor) { [weak self] path in
            guard let self else { return }
            let value = NWPath(online: nw_path_get_status(path) == nw_path_status_satisfied)
            self.currentPath = value
            self.lifecycle.lock()
            self.known = true
            let watchers = self.watchers.values.map { $0 }
            self.lifecycle.unlock()
            for w in watchers { w.yield(value) }
            self.pathUpdateHandler?(value)
        }
        nw_path_monitor_start(monitor)
    }
    public func cancel() {
        lifecycle.lock()
        cancelled = true
        nw_path_monitor_cancel(monitor)
        let last = watchers.values.map { $0 }
        watchers.removeAll()
        lifecycle.unlock()
        for w in last { w.finish() }
        pathUpdateHandler = nil
    }
    deinit { cancel() }
}

/// `for await path in monitor`. UNDOCUMENTED: what a loop gets first and when it ends. Here a loop starts a monitor that nobody has started, gets the path
/// that is known, then each that follows, and ends when the monitor or its task is cancelled; the monitor itself goes on after a loop.
@available(iOS 17, *)
extension NWPathMonitor: AsyncSequence {
    public typealias Element = NWPath
    public struct Iterator: AsyncIteratorProtocol {
        private let monitor: NWPathMonitor  // lives as long as the loop
        private var paths: AsyncStream<NWPath>.Iterator
        init(_ monitor: NWPathMonitor) {
            self.monitor = monitor
            paths = monitor.paths().makeAsyncIterator()
        }
        public mutating func next() async -> NWPath? { await paths.next() }
    }
    public func makeAsyncIterator() -> Iterator { Iterator(self) }
}
extension NWPathMonitor {
    fileprivate func paths() -> AsyncStream<NWPath> {
        let stream = AsyncStream<NWPath>(bufferingPolicy: .bufferingNewest(1)) { continuation in
            lifecycle.lock()
            defer { lifecycle.unlock() }
            guard !cancelled else { return continuation.finish() }
            watcher += 1
            let id = watcher
            watchers[id] = continuation
            if known { continuation.yield(currentPath) }
            continuation.onTermination = { [weak self] _ in
                guard let self else { return }
                self.lifecycle.lock()
                self.watchers[id] = nil
                self.lifecycle.unlock()
            }
        }
        start(queue: DispatchQueue(label: "Network.path.async"))  // does nothing for one that runs
        return stream
    }
}
