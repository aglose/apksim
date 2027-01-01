import Foundation
import Dispatch

// A single application framer can run above a TCP stream, including a TLS client.
public protocol NWProtocolFramerImplementation: AnyObject {
    static var label: String { get }
    init(framer: NWProtocolFramer.Instance)
    func start(framer: NWProtocolFramer.Instance) -> NWProtocolFramer.StartResult
    func handleInput(framer: NWProtocolFramer.Instance) -> Int
    func handleOutput(framer: NWProtocolFramer.Instance, message: NWProtocolFramer.Message,
                      messageLength: Int, isComplete: Bool)
    func wakeup(framer: NWProtocolFramer.Instance)
    func stop(framer: NWProtocolFramer.Instance) -> Bool
    func cleanup(framer: NWProtocolFramer.Instance)
}

public class NWProtocolFramer: NWProtocol {
    public enum StartResult { case ready, willMarkReady }
    public class Definition: NWProtocolDefinition {
        let implementation: NWProtocolFramerImplementation.Type
        public init(implementation: NWProtocolFramerImplementation.Type) {
            self.implementation = implementation
            super.init(name: implementation.label)
        }
    }
    public class Options: NWProtocolOptions {
        let definition: Definition
        public init(definition: Definition) { self.definition = definition }
        private var values: [String: Any] = [:]
        public subscript(key: String) -> Any? {
            get { values[key] }
            set { values[key] = newValue }
        }
        override func copy() -> NWProtocolOptions {
            let options = Options(definition: definition)
            options.values = values
            return options
        }
    }
    public class Message: NWProtocolMetadata {
        let definition: Definition
        private var values: [String: Any] = [:]
        override var of: NWProtocolDefinition? { definition }
        public convenience init(instance: Instance) { self.init(definition: instance.options.definition) }
        public required init(definition: Definition) { self.definition = definition }
        public subscript(key: String) -> Any? {
            get { values[key] }
            set { values[key] = newValue }
        }
    }
    /// All callbacks, buffering and socket writes run on the connection's serial queue.
    public final class Instance: CustomDebugStringConvertible, @unchecked Sendable {
        public var debugDescription: String { "NWProtocolFramer.Instance(\(options.definition.name))" }
        public enum WakeupTime: Sendable { case milliseconds(UInt64), forever }
        public let options: Options
        public let local: NWEndpoint?
        public let remote: NWEndpoint?
        public let parameters: NWParameters?
        private let io: DispatchQueue
        private var driver: NWProtocolFramerImplementation?
        private var timer: UInt64 = 0
        private var stopped = false
        private(set) var ready = false
        private(set) var closed = false
        private var input = Data(), output = Data(), encoded = Data()
        private var readingDone = false, outputComplete = false, writing = false
        private var passthroughIn = false, passthroughOut = false
        private var pending: (Int, Message, Bool)?
        private var minimum = 1
        // Bound a frame held for a peer that never sends the rest.
        private static let limit = 16 * 1024 * 1024
        var opened: () -> Void = {}
        var failed: (NWError?) -> Void = { _ in }
        var deliver: (Data, Message, Bool) -> Void = { _, _, _ in }
        var emit: (Data) -> Void = { _ in }

        init(options: Options, queue: DispatchQueue, local: NWEndpoint?, remote: NWEndpoint?, parameters: NWParameters) {
            self.options = options
            io = queue
            self.local = local
            self.remote = remote
            self.parameters = parameters
        }
        func start() {
            let impl = options.definition.implementation.init(framer: self)
            driver = impl
            if impl.start(framer: self) == .ready { markReady() }
        }
        func finish() {
            guard !stopped else { return }
            stopped = true
            _ = driver?.stop(framer: self)
            driver?.cleanup(framer: self)
            driver = nil
            pending = nil
            input = Data()
        }
        public func markReady() {
            guard !ready && !stopped && !closed else { return }
            ready = true
            opened()
        }
        public func markFailed(error: NWError?) {
            guard !stopped && !closed else { return }
            closed = true
            failed(error)
        }
        public func async(execute: @escaping () -> Void) {
            io.async { [weak self] in if self?.stopped == false && self?.closed == false { execute() } }
        }
        public func scheduleWakeup(wakeupTime: WakeupTime) {
            timer &+= 1
            let token = timer
            guard case .milliseconds(let delay) = wakeupTime, delay <= UInt64(Int.max / 1_000_000) else { return }
            io.asyncAfter(deadline: .now() + .milliseconds(Int(delay))) { [weak self] in
                guard let self, !self.stopped, !self.closed, self.timer == token else { return }
                self.driver?.wakeup(framer: self)
            }
        }
        public func passThroughInput() { passthroughIn = true }
        public func passThroughOutput() { passthroughOut = true }
        public func prependApplicationProtocol(options: NWProtocolOptions) throws {
            networkGap("Network: stacking application protocols")
            throw NWError.posix(.ENOTSUP)
        }
        public func prependApplicationProtocolIgnoringReady(options: NWProtocolOptions) throws {
            try prependApplicationProtocol(options: options)
        }

        // Use a separate view while calling the parser. Validate its count before consuming bytes.
        private func parse(_ data: Data, complete: Bool, minimum: Int, maximum: Int,
                           _ body: (UnsafeMutableRawBufferPointer?, Bool) -> Int) -> Int? {
            guard minimum >= 0 && maximum >= minimum, data.count >= minimum || complete else { return nil }
            var prefix = data.prefix(maximum)
            let n = prefix.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
                body(bytes.isEmpty ? nil : bytes, complete && bytes.count == data.count)
            }
            guard n >= 0 && n <= prefix.count else { markFailed(error: .posix(.EINVAL)); return nil }
            return n
        }
        public func parseInput(minimumIncompleteLength: Int, maximumLength: Int,
                               parse: (UnsafeMutableRawBufferPointer?, Bool) -> Int) -> Bool {
            guard pending == nil, let n = self.parse(input, complete: readingDone, minimum: minimumIncompleteLength,
                                                     maximum: maximumLength, parse), n <= input.count else { return false }
            input.removeFirst(n)
            return true
        }
        public func deliverInput(data: Data, message: Message, isComplete: Bool) {
            if !stopped { deliver(data, message, isComplete) }
        }
        public func deliverInputNoCopy(length: Int, message: Message, isComplete: Bool) -> Bool {
            guard !stopped && pending == nil, length >= 0, length <= Self.limit else {
                markFailed(error: .posix(.EMSGSIZE))
                return false
            }
            guard input.count >= length else {
                pending = (length, message, isComplete)
                return false
            }
            deliver(Data(input.prefix(length)), message, isComplete)
            input.removeFirst(length)
            return true
        }
        func feed(_ bytes: Data, eof: Bool) {
            input.append(bytes)
            readingDone = eof
            while !stopped && !closed {
                if let (count, message, complete) = pending {
                    guard input.count >= count else { break }
                    pending = nil
                    _ = deliverInputNoCopy(length: count, message: message, isComplete: complete)
                }
                if passthroughIn {
                    if !input.isEmpty { deliver(input, Message(instance: self), true); input = Data() }
                    break
                }
                guard let driver, input.count >= minimum || eof else { break }
                let before = input.count
                minimum = max(1, driver.handleInput(framer: self))
                if input.count >= before || input.isEmpty { break }  // no spin on an incomplete message
            }
            if input.count > Self.limit || minimum > Self.limit { markFailed(error: .posix(.EMSGSIZE)) }
            else if eof && (!input.isEmpty || pending != nil) { markFailed(error: .posix(.EPROTO)) }
        }
        public func parseOutput(minimumIncompleteLength: Int, maximumLength: Int,
                                parse: (UnsafeMutableRawBufferPointer?, Bool) -> Int) -> Bool {
            guard writing, let n = self.parse(output, complete: outputComplete, minimum: minimumIncompleteLength,
                                               maximum: maximumLength, parse), n <= output.count else { return false }
            output.removeFirst(n)
            return true
        }
        public func writeOutput(data: Data) {
            guard !stopped else { return }
            if writing { encoded.append(data) } else { emit(data) }
        }
        public func writeOutput<Output: DataProtocol>(data: Output) { writeOutput(data: Data(data)) }
        public func writeOutputNoCopy(length: Int) throws {
            guard writing, length >= 0, length <= output.count else { throw NWError.posix(.EINVAL) }
            encoded.append(output.prefix(length))
            output.removeFirst(length)
        }
        func encode(_ data: Data, message: Message?, complete: Bool) -> Data {
            guard !passthroughOut else { return data }
            output = data
            outputComplete = complete
            writing = true
            defer { output = Data(); encoded = Data(); writing = false }
            driver?.handleOutput(framer: self, message: message ?? Message(instance: self), messageLength: data.count, isComplete: complete)
            if passthroughOut { encoded.append(output) }
            return encoded
        }
    }
}
