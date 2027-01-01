// What Apple's documentation has in Swift only, over the classes, beside what the two releases bring.

@available(macOS 10.10, iOS 8.0, watchOS 2.0, tvOS 9.0, *)
extension NSLocking {
    public func withLock<R>(_ body: () throws -> R) rethrows -> R {
        lock()
        defer { unlock() }
        return try body()
    }
}

extension Date {
    public static func <= (a: Date, b: Date) -> Bool { a.timeIntervalSinceReferenceDate <= b.timeIntervalSinceReferenceDate }
    public static func >= (a: Date, b: Date) -> Bool { a.timeIntervalSinceReferenceDate >= b.timeIntervalSinceReferenceDate }
}

@available(macOS 10.15.4, iOS 13.4, watchOS 6.2, tvOS 13.4, *)
extension FileHandle {
    public func readToEnd() throws -> Data? { try __readDataToEndOfFileAndReturnError() }
    public func read(upToCount count: Int) throws -> Data? { try __readDataUp(toLength: count) }
    public func write<T>(contentsOf data: T) throws where T: DataProtocol {
        // A write for each contiguous part, without a copy.
        for region in data.regions {
            try region.withUnsafeBytes { bytes in
                guard let start = bytes.baseAddress else { return }
                try __write(Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: start), count: bytes.count, deallocator: .none), error: ())
            }
        }
    }
    public func offset() throws -> UInt64 {
        var offset: UInt64 = 0
        try __getOffset(&offset)
        return offset
    }
    @discardableResult
    public func seekToEnd() throws -> UInt64 {
        var offset: UInt64 = 0
        try __seekToEndReturningOffset(&offset)
        return offset
    }
}
