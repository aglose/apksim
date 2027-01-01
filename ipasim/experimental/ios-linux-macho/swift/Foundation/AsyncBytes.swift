// Bytes, characters and lines as asynchronous sequences: of an URLSession's transfers, files and URLs.

/// What the iterators read from: the bytes at hand, and how to get more. Apps have `next` compiled into them.
@frozen
@usableFromInline
@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
internal struct _AsyncBytesBuffer: @unchecked Sendable {
    @usableFromInline
    internal final class Storage {
        let start: UnsafeMutableRawPointer
        let capacity: Int
        let read: (UnsafeMutableRawBufferPointer) async throws -> Int
        var finished = false

        init(capacity: Int, read: @escaping (UnsafeMutableRawBufferPointer) async throws -> Int) {
            start = .allocate(byteCount: capacity, alignment: 16)
            self.capacity = capacity
            self.read = read
        }
        deinit { start.deallocate() }
    }
    @usableFromInline internal var storage: Storage
    @usableFromInline internal var nextPointer: UnsafeRawPointer
    @usableFromInline internal var endPointer: UnsafeRawPointer

    init(capacity: Int, read: @escaping (UnsafeMutableRawBufferPointer) async throws -> Int) {
        storage = Storage(capacity: capacity, read: read)
        nextPointer = UnsafeRawPointer(storage.start)
        endPointer = nextPointer
    }

    @usableFromInline
    internal mutating func reloadBufferAndNext() async throws -> UInt8? {
        if storage.finished { return nil }
        do {
            try Task.checkCancellation()
            let count = try await storage.read(UnsafeMutableRawBufferPointer(start: storage.start, count: storage.capacity))
            storage.finished = count == 0
            nextPointer = UnsafeRawPointer(storage.start)
            endPointer = nextPointer + count
        } catch {
            storage.finished = true
            throw error
        }
        return try await next()
    }

    @inlinable @inline(__always)
    internal mutating func next() async throws -> UInt8? {
        if _fastPath(nextPointer != endPointer) {
            let byte = nextPointer.load(fromByteOffset: 0, as: UInt8.self)
            nextPointer = nextPointer + 1
            return byte
        }
        return try await reloadBufferAndNext()
    }
}

/// What a task received and nobody read yet.
private final class Received: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var chunks: [Data] = [], ended: Result<Void, any Error>?
    private var waiter: CheckedContinuation<Void, Never>?
    private var answer: CheckedContinuation<URLResponse, any Error>?
    private let other: (any URLSessionTaskDelegate)?
    private var task: URLSessionTask?
    private var suspended = false
    private static let enough = 4 << 20  // the task rests while more than this waits

    init(_ other: (any URLSessionTaskDelegate)?) { self.other = other }

    func start(_ task: URLSessionTask) async throws -> URLResponse {
        self.task = task
        task.delegate = self
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { answer = $0; task.resume() }
        } onCancel: { task.cancel() }
    }

    func read(_ buffer: UnsafeMutableRawBufferPointer) async throws -> Int {
        while true {
            let (count, end, resume) = take(buffer)
            if resume { task?.resume() }
            if count > 0 { return count }
            if let end { try end.get(); return 0 }
            await withTaskCancellationHandler {
                await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                    lock.lock()
                    let ready = !chunks.isEmpty || ended != nil
                    if !ready { waiter = c }
                    lock.unlock()
                    if ready { c.resume() }
                }
            } onCancel: { task?.cancel() }
        }
    }
    private func take(_ buffer: UnsafeMutableRawBufferPointer) -> (Int, Result<Void, any Error>?, Bool) {
        lock.withLock {
            var count = 0
            while count < buffer.count, let first = chunks.first {
                let n = Swift.min(first.count, buffer.count - count)
                first.copyBytes(to: UnsafeMutableRawBufferPointer(rebasing: buffer[count ..< count + n]), from: first.startIndex ..< first.startIndex + n)
                count += n
                if n == first.count { chunks.removeFirst() } else { chunks[0] = first.dropFirst(n) }
            }
            let resume = suspended && chunks.isEmpty
            if resume { suspended = false }
            return (count, count > 0 ? nil : ended, resume)
        }
    }
    private func change(_ body: () -> Void) {
        lock.lock()
        body()
        let waiter = self.waiter
        self.waiter = nil
        lock.unlock()
        waiter?.resume()
    }
    func cancel() { task?.cancel() }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        completionHandler(.allow)
        answer?.resume(returning: response)
        answer = nil
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        var pause = false
        change {
            chunks.append(data)
            pause = !suspended && chunks.reduce(0) { $0 + $1.count } > Self.enough
            suspended = suspended || pause
        }
        if pause { dataTask.suspend() }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        change { ended = error.map { .failure($0) } ?? .success(()) }
        answer?.resume(throwing: error ?? URLError(.badServerResponse))
        answer = nil
        other?.urlSession?(session, task: task, didCompleteWithError: error)
    }
    // The caller's delegate is asked the rest.
    override func responds(to selector: Selector!) -> Bool { super.responds(to: selector) || other?.responds(to: selector) == true }
    override func forwardingTarget(for selector: Selector!) -> Any? { other }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension URLSession {
    /// The body of an answer, byte by byte as it arrives.
    public struct AsyncBytes: AsyncSequence, Sendable {
        public typealias Element = UInt8
        private let source: Received
        public let task: URLSessionDataTask

        fileprivate init(source: Received, task: URLSessionDataTask) {
            self.source = source
            self.task = task
        }
        @frozen public struct Iterator: AsyncIteratorProtocol {
            public typealias Element = UInt8
            @usableFromInline var buffer: _AsyncBytesBuffer
            init(_ buffer: _AsyncBytesBuffer) { self.buffer = buffer }
            @inlinable @inline(__always) public mutating func next() async throws -> UInt8? { try await buffer.next() }
        }
        public func makeAsyncIterator() -> Iterator { Iterator(_AsyncBytesBuffer(capacity: 16384) { [source] in try await source.read($0) }) }
    }

    public func bytes(for request: URLRequest, delegate: (any URLSessionTaskDelegate)? = nil) async throws -> (AsyncBytes, URLResponse) {
        let source = Received(delegate), task = dataTask(with: request)
        let response = try await source.start(task)
        return (AsyncBytes(source: source, task: task), response)
    }
    public func bytes(from url: URL, delegate: (any URLSessionTaskDelegate)? = nil) async throws -> (AsyncBytes, URLResponse) {
        try await bytes(for: URLRequest(url: url), delegate: delegate)
    }
}

/// The bytes of a file descriptor. Reading waits on a queue of its own, not on a thread of Swift's tasks.
private let files = DispatchQueue(label: "com.apple.foundation.AsyncBytes", attributes: .concurrent)
private func readSome(_ descriptor: Int32, _ buffer: UnsafeMutableRawBufferPointer) async throws -> Int {
    nonisolated(unsafe) let buffer = buffer
    return try await withCheckedThrowingContinuation { done in
        files.async {
            while true {
                let n = Darwin.read(descriptor, buffer.baseAddress, buffer.count)
                if n >= 0 { return done.resume(returning: n) }
                if errno != EINTR { return done.resume(throwing: CocoaError(.fileReadUnknown, userInfo: [NSUnderlyingErrorKey: POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)])) }
            }
        }
    }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension FileHandle {
    public struct AsyncBytes: AsyncSequence, Sendable {
        public typealias Element = UInt8
        nonisolated(unsafe) let handle: FileHandle

        @frozen public struct Iterator: AsyncIteratorProtocol {
            public typealias Element = UInt8
            @usableFromInline var buffer: _AsyncBytesBuffer
            init(_ buffer: _AsyncBytesBuffer) { self.buffer = buffer }
            @inlinable @inline(__always) public mutating func next() async throws -> UInt8? { try await buffer.next() }
        }
        public func makeAsyncIterator() -> Iterator {
            nonisolated(unsafe) let handle = handle
            return Iterator(_AsyncBytesBuffer(capacity: 16384) { try await readSome(handle.fileDescriptor, $0) })
        }
    }
    public var bytes: AsyncBytes { AsyncBytes(handle: self) }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension URL {
    public struct AsyncBytes: AsyncSequence, Sendable {
        public typealias Element = UInt8
        let url: URL

        @frozen public struct Iterator: AsyncIteratorProtocol {
            public typealias Element = UInt8
            @usableFromInline var buffer: _AsyncBytesBuffer
            init(_ buffer: _AsyncBytesBuffer) { self.buffer = buffer }
            @inlinable @inline(__always) public mutating func next() async throws -> UInt8? { try await buffer.next() }
        }
        private final class Source: @unchecked Sendable {
            var handle: FileHandle?, bytes: Received?
            func open(_ url: URL) async throws {
                guard handle == nil && bytes == nil else { return }
                if url.isFileURL { handle = try FileHandle(forReadingFrom: url); return }
                let received = Received(nil)
                _ = try await received.start(URLSession.shared.dataTask(with: url))
                bytes = received
            }
        }
        public func makeAsyncIterator() -> Iterator {
            let source = Source(), url = url
            return Iterator(_AsyncBytesBuffer(capacity: 16384) { buffer in
                try await source.open(url)
                if let handle = source.handle { return try await readSome(handle.fileDescriptor, buffer) }
                return try await source.bytes!.read(buffer)
            })
        }
    }
    public var resourceBytes: AsyncBytes { AsyncBytes(url: self) }
    public var lines: AsyncLineSequence<AsyncBytes> { resourceBytes.lines }
}

// ---- What the bytes spell ----

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
public struct AsyncUnicodeScalarSequence<Base: AsyncSequence>: AsyncSequence where Base.Element == UInt8 {
    public typealias Element = UnicodeScalar
    var base: Base

    public struct AsyncIterator: AsyncIteratorProtocol {
        public typealias Element = UnicodeScalar
        var remaining: Base.AsyncIterator
        var pushed: UInt8?

        /// Bytes that are not UTF-8 are replaced, as String(decoding:as:) does.
        public mutating func next() async throws -> UnicodeScalar? {
            guard let first = try await byte() else { return nil }
            if first < 0x80 { return UnicodeScalar(first) }
            let count = first & 0xE0 == 0xC0 ? 1 : first & 0xF0 == 0xE0 ? 2 : first & 0xF8 == 0xF0 ? 3 : 0
            var value = UInt32(first) & (0x3F >> UInt32(count))
            guard count > 0 else { return "\u{FFFD}" }
            for _ in 0 ..< count {
                guard let next = try await byte() else { return "\u{FFFD}" }
                guard next & 0xC0 == 0x80 else {
                    pushed = next
                    return "\u{FFFD}"
                }
                value = value << 6 | UInt32(next & 0x3F)
            }
            let least: UInt32 = count == 1 ? 0x80 : count == 2 ? 0x800 : 0x10000
            return value < least ? "\u{FFFD}" : UnicodeScalar(value) ?? "\u{FFFD}"
        }
        private mutating func byte() async throws -> UInt8? {
            if let p = pushed { pushed = nil; return p }
            return try await remaining.next()
        }
    }
    public func makeAsyncIterator() -> AsyncIterator { AsyncIterator(remaining: base.makeAsyncIterator()) }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
public struct AsyncCharacterSequence<Base: AsyncSequence>: AsyncSequence where Base.Element == UInt8 {
    public typealias Element = Character
    var underlying: AsyncUnicodeScalarSequence<Base>

    public struct AsyncIterator: AsyncIteratorProtocol {
        public typealias Element = Character
        var remaining: AsyncUnicodeScalarSequence<Base>.AsyncIterator
        var accumulator = ""

        public mutating func next() async throws -> Character? {
            while let scalar = try await remaining.next() {
                accumulator.unicodeScalars.append(scalar)
                if accumulator.count > 1 { return accumulator.removeFirst() }
            }
            return accumulator.isEmpty ? nil : accumulator.removeFirst()
        }
    }
    public func makeAsyncIterator() -> AsyncIterator { AsyncIterator(remaining: underlying.makeAsyncIterator()) }
}

/// The lines, without what ends them; one with nothing in it is left out.
@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
public struct AsyncLineSequence<Base: AsyncSequence>: AsyncSequence where Base.Element == UInt8 {
    public typealias Element = String
    var base: Base

    public struct AsyncIterator: AsyncIteratorProtocol {
        public typealias Element = String
        var source: Base.AsyncIterator
        var line: [UInt8] = []

        public mutating func next() async throws -> String? {
            while let byte = try await source.next() {
                line.append(byte)
                var ends = 0
                switch byte {
                case 0x0A ... 0x0D: ends = 1  // LF, VT, FF, CR: that of CR LF ends a line with nothing in it
                case 0x85: ends = line.suffix(2) == [0xC2, 0x85] ? 2 : 0  // NEL
                case 0xA8, 0xA9: ends = line.suffix(3).dropLast() == [0xE2, 0x80] ? 3 : 0  // LS, PS
                default: break
                }
                guard ends > 0 else { continue }
                line.removeLast(ends)
                if !line.isEmpty { return take() }
            }
            return line.isEmpty ? nil : take()
        }
        private mutating func take() -> String {
            defer { line.removeAll(keepingCapacity: true) }
            return String(decoding: line, as: UTF8.self)
        }
    }
    public func makeAsyncIterator() -> AsyncIterator { AsyncIterator(source: base.makeAsyncIterator()) }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension AsyncSequence where Self.Element == UInt8 {
    public var lines: AsyncLineSequence<Self> { AsyncLineSequence(base: self) }
    public var characters: AsyncCharacterSequence<Self> { AsyncCharacterSequence(underlying: unicodeScalars) }
    public var unicodeScalars: AsyncUnicodeScalarSequence<Self> { AsyncUnicodeScalarSequence(base: self) }
}
