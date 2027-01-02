// A real TCP exchange on an ephemeral port. No network or DNS service is required.
import Foundation
import Dispatch
import Network

func tuned() -> NWProtocolTCP.Options {
  let tcp = NWProtocolTCP.Options()
  precondition(!tcp.noDelay && !tcp.enableKeepalive)
  tcp.noDelay = true
  tcp.enableKeepalive = true
  tcp.keepaliveIdle = 77
  return tcp
}
/// The options of the socket of this process that has the time asked for in `tuned`.
func socketIsTuned() -> Bool {
  func option(_ fd: Int32, _ level: Int32, _ name: Int32) -> Int32 {
    var v: Int32 = -1, n = socklen_t(4)
    return getsockopt(fd, level, name, &v, &n) == 0 ? v : -1
  }
  return (3..<256).contains { fd in
    option(fd, IPPROTO_TCP, TCP_KEEPALIVE) == 77 && option(fd, SOL_SOCKET, SO_KEEPALIVE) != 0 && option(fd, IPPROTO_TCP, TCP_NODELAY) != 0
  }
}

/// The protocols by their definitions, and what a message and a connection say of them.
func protocols() {
  let all = [NWProtocolTCP.definition, NWProtocolUDP.definition, NWProtocolIP.definition, NWProtocolTLS.definition]
  precondition(all.allSatisfy { a in all.filter { $0 == a }.count == 1 && !a.name.isEmpty })
  let ip = NWProtocolIP.Metadata()
  ip.ecn = .ect0
  let context = NWConnection.ContentContext(identifier: "one", metadata: [ip, NWProtocolUDP.Metadata()])
  precondition((context.protocolMetadata(definition: NWProtocolIP.definition) as? NWProtocolIP.Metadata)?.ecn == .ect0)
  precondition(context.protocolMetadata(definition: NWProtocolUDP.definition) is NWProtocolUDP.Metadata)
  precondition(context.protocolMetadata(definition: NWProtocolTCP.definition) == nil && context.protocolMetadata.count == 2)
  precondition(NWParameters.tcp.defaultProtocolStack.transportProtocol is NWProtocolTCP.Options)
  precondition(NWParameters.udp.defaultProtocolStack.transportProtocol is NWProtocolUDP.Options)
}

@main struct CheckNW {
  static func main() throws {
    protocols()
    let queue = DispatchQueue(label: "CheckNW")
    let listener = try NWListener(using: .tcp, on: .any)
    let monitor = NWPathMonitor()
    let finished = DispatchGroup()
    var server: NWConnection?
    let payload = Data((0..<131072).map { UInt8(truncatingIfNeeded: $0) })

    finished.enter()
    monitor.pathUpdateHandler = { path in
        precondition(path.status == .satisfied)
        precondition(path == monitor.currentPath && !path.availableInterfaces.isEmpty)
        monitor.cancel()
        finished.leave()
    }
    monitor.start(queue: queue)

    finished.enter()
    listener.newConnectionHandler = { peer in
        server = peer
        peer.start(queue: queue)
        peer.receive(minimumIncompleteLength: 3, maximumLength: 3) { header, _, _, error in
            precondition(header == Data([1, 2, 3]) && error == nil)
            peer.receiveMessage { body, _, complete, error in
                precondition(body == payload && complete && error == nil)
                peer.send(content: Data([4, 5]), contentContext: .finalMessage, isComplete: true,
                          completion: .contentProcessed { error in precondition(error == nil) })
            }
        }
    }
    listener.stateUpdateHandler = { state in
        switch state {
        case .ready:
            let port = listener.port!
            precondition(port.rawValue != 0)
            let connection = NWConnection(host: "127.0.0.1", port: port, using: NWParameters(tls: nil, tcp: tuned()))
            // The operation must survive start() returning, even with no external owner.
            connection.stateUpdateHandler = { [weak connection] state in
                switch state {
                case .ready:
                    guard let connection else { fatalError("Lost pending connection") }
                    precondition(connection.currentPath != nil && socketIsTuned())
                    let tcp = connection.metadata(definition: NWProtocolTCP.definition) as? NWProtocolTCP.Metadata
                    precondition(tcp!.availableSendBuffer > 0 && tcp!.availableReceiveBuffer > 0)
                    precondition(connection.metadata(definition: NWProtocolUDP.definition) == nil)
                    connection.send(content: Data([1]), completion: .idempotent)
                    connection.send(content: Data([2, 3]), completion: .idempotent)
                    connection.send(content: payload, contentContext: .finalMessage, isComplete: true,
                                    completion: .contentProcessed { error in precondition(error == nil) })
                    connection.receiveMessage { reply, _, complete, error in
                        precondition(reply == Data([4, 5]) && complete && error == nil)
                        connection.cancel()
                        server?.cancel()
                        listener.cancel()
                    }
                case .failed(let error): fatalError("Connection failed: \(error)")
                default: break
                }
            }
            connection.start(queue: queue)
        case .failed(let error): fatalError("Listener failed: \(error)")
        case .cancelled: finished.leave()
        default: break
        }
    }
    listener.start(queue: queue)
    finished.wait()
    print("Network OK")
  }
}
