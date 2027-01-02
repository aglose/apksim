import Darwin
import Foundation
import Network

public final class NWParameters: CustomDebugStringConvertible, @unchecked Sendable {
    public var debugDescription: String {
        var said = [datagram ? "udp" : "tcp"]
        if tlsOptions != nil { said.append("tls") }
        if webSocket != nil { said.append("ws") }
        if let requiredLocalEndpoint { said.append("local: \(requiredLocalEndpoint)") }
        if allowLocalEndpointReuse { said.append("reuse local address") }
        if includePeerToPeer { said.append("include peer to peer") }
        return said.joined(separator: ", ")
    }
    public class ProtocolStack: @unchecked Sendable {
        public var transportProtocol: NWProtocolOptions?
        public var internetProtocol: NWProtocolOptions? = NWProtocolIP.Options()
        public var applicationProtocols: [NWProtocolOptions] = []
    }
    public let defaultProtocolStack = ProtocolStack()
    public var allowLocalEndpointReuse = false
    public var requiredLocalEndpoint: NWEndpoint?
    public var includePeerToPeer = false
    public enum Attribution: Sendable { case developer, user }
    public enum ExpiredDNSBehavior: Sendable { case systemDefault, allow, prohibit, persistent }
    public enum MultipathServiceType: Sendable { case disabled, handover, interactive, aggregate }
    public var requiredInterfaceType: NWInterface.InterfaceType = .other
    public var requiredInterface: NWInterface? = nil
    public var prohibitedInterfaceTypes: [NWInterface.InterfaceType]? = nil
    public var prohibitedInterfaces: [NWInterface]? = nil
    public var prohibitConstrainedPaths: Bool = false
    public var prohibitExpensivePaths: Bool = false
    public var allowUltraConstrainedPaths: Bool = false
    public var acceptLocalOnly: Bool = false
    public var requiresDNSSECValidation: Bool = false
    public var allowFastOpen: Bool = false
    public var preferNoProxies: Bool = false
    public var serviceClass: ServiceClass = .bestEffort
    public var expiredDNSBehavior: ExpiredDNSBehavior = .systemDefault
    public var attribution: Attribution = .developer
    public var multipathServiceType: MultipathServiceType = .disabled
    private(set) var tlsOptions: NWProtocolTLS.Options?
    private var tcpOptions: NWProtocolTCP.Options? { defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options }
    var datagram: Bool { defaultProtocolStack.transportProtocol is NWProtocolUDP.Options }
    public enum ServiceClass: Sendable { case background, bestEffort, interactiveVideo, interactiveVoice, responsiveData, signaling }
    public init() {}
    public convenience init(tls: NWProtocolTLS.Options?, tcp: NWProtocolTCP.Options = NWProtocolTCP.Options()) {
        self.init()
        tlsOptions = tls
        defaultProtocolStack.transportProtocol = tcp
    }
    public convenience init(dtls: NWProtocolTLS.Options?, udp: NWProtocolUDP.Options = NWProtocolUDP.Options()) {
        self.init()
        tlsOptions = dtls
        defaultProtocolStack.transportProtocol = udp
    }
    public static var tcp: NWParameters { NWParameters(tls: nil, tcp: .init()) }
    public static var tls: NWParameters { NWParameters(tls: .init(), tcp: .init()) }
    public static var udp: NWParameters { NWParameters(dtls: nil) }
    public static var dtls: NWParameters { NWParameters(dtls: .init()) }
    public func copy() -> NWParameters {
        let p = NWParameters()
        p.allowLocalEndpointReuse = allowLocalEndpointReuse
        p.requiredLocalEndpoint = requiredLocalEndpoint
        p.includePeerToPeer = includePeerToPeer
        p.requiredInterfaceType = requiredInterfaceType
        p.requiredInterface = requiredInterface
        p.prohibitedInterfaceTypes = prohibitedInterfaceTypes
        p.prohibitedInterfaces = prohibitedInterfaces
        p.prohibitConstrainedPaths = prohibitConstrainedPaths
        p.prohibitExpensivePaths = prohibitExpensivePaths
        p.allowUltraConstrainedPaths = allowUltraConstrainedPaths
        p.acceptLocalOnly = acceptLocalOnly
        p.requiresDNSSECValidation = requiresDNSSECValidation
        p.allowFastOpen = allowFastOpen
        p.preferNoProxies = preferNoProxies
        p.serviceClass = serviceClass
        p.expiredDNSBehavior = expiredDNSBehavior
        p.attribution = attribution
        p.multipathServiceType = multipathServiceType
        p.tlsOptions = tlsOptions
        let from = defaultProtocolStack, to = p.defaultProtocolStack
        to.applicationProtocols = from.applicationProtocols.map { $0.copy() }
        to.transportProtocol = from.transportProtocol?.copy()
        to.internetProtocol = from.internetProtocol?.copy()
        return p
    }
    var ip: NWProtocolIP.Options? { defaultProtocolStack.internetProtocol as? NWProtocolIP.Options }
    var version: NWProtocolIP.Options.Version { ip?.version ?? .any }
    var framer: NWProtocolFramer.Options? { defaultProtocolStack.applicationProtocols.first as? NWProtocolFramer.Options }
    var webSocket: NWProtocolWebSocket.Options? { defaultProtocolStack.applicationProtocols.first as? NWProtocolWebSocket.Options }
    var timeout: Int { tcpOptions?.connectionTimeout ?? 0 }
    /// Sets the socket of a connection up.
    func tune(_ fd: Int32) {
        if !datagram { tcpOptions?.tune(fd) }
        ip?.tune(fd)
    }
    // Both simulated interfaces are unconstrained, unmetered and have a single route.
    func allows(_ interface: NWInterface) -> Bool {
        (requiredInterfaceType == .other || requiredInterfaceType == interface.type)
            && (requiredInterface == nil || requiredInterface == interface)
            && prohibitedInterfaceTypes?.contains(interface.type) != true
            && prohibitedInterfaces?.contains(interface) != true
    }
    func supported(listener: Bool) -> Bool {
        if multipathServiceType != .disabled { networkGap("Network: multipath TCP") }
        if allowFastOpen { networkGap("Network: TCP Fast Open") }
        if serviceClass != .bestEffort { networkGap("Network: traffic priority") }
        if expiredDNSBehavior != .systemDefault { networkGap("Network: DNS cache policy") }
        // The runner proxy is mandatory even if the app would prefer a direct connection.
        if preferNoProxies { networkGap("Network: proxy preference") }
        if includePeerToPeer { networkGap("Network: peer-to-peer Wi-Fi") }
        if listener && tlsOptions != nil { networkGap("Network: TLS listeners"); return false }
        if datagram && tlsOptions != nil { networkGap("Network: DTLS"); return false }
        if !defaultProtocolStack.applicationProtocols.isEmpty && (datagram || defaultProtocolStack.applicationProtocols.count > 1 || (webSocket == nil && framer == nil)) {
            networkGap("Network: application protocols")
            return false
        }
        return true
    }
}
