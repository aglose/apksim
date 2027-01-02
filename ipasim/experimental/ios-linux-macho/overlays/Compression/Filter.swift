@_exported import Compression
import Foundation

public enum FilterError: Error { case invalidData }

public enum Algorithm: RawRepresentable, Hashable, CaseIterable {
    case lzfse, zlib, lz4, lzma, lzbitmap, brotli
    public init?(rawValue: compression_algorithm) {
        guard let value = Self.allCases.first(where: { $0.rawValue == rawValue }) else { return nil }
        self = value
    }
    public var rawValue: compression_algorithm {
        switch self {
        case .lzfse: return COMPRESSION_LZFSE
        case .zlib: return COMPRESSION_ZLIB
        case .lz4: return COMPRESSION_LZ4
        case .lzma: return COMPRESSION_LZMA
        case .lzbitmap: return COMPRESSION_LZBITMAP
        case .brotli: return COMPRESSION_BROTLI
        }
    }
}

public enum FilterOperation: RawRepresentable, Hashable {
    case compress, decompress
    public init?(rawValue: compression_stream_operation) {
        if rawValue == COMPRESSION_STREAM_ENCODE { self = .compress }
        else if rawValue == COMPRESSION_STREAM_DECODE { self = .decompress }
        else { return nil }
    }
    public var rawValue: compression_stream_operation {
        switch self {
        case .compress: return COMPRESSION_STREAM_ENCODE
        case .decompress: return COMPRESSION_STREAM_DECODE
        }
    }
}

// An input chunk can outlive a call to readData. Hold the bytes themselves and the consumed count,
// never pointers obtained from Data outside the scope of withUnsafeBytes.
private final class Stream {
    private var stream = compression_stream()
    let capacity: Int
    private(set) var ended = false
    init(_ operation: FilterOperation, _ algorithm: Algorithm, _ capacity: Int) throws {
        self.capacity = capacity
        guard capacity > 0,
              compression_stream_init(&stream, operation.rawValue, algorithm.rawValue) == COMPRESSION_STATUS_OK
        else { throw FilterError.invalidData }
    }
    deinit { _ = compression_stream_destroy(&stream) }
    func process(_ input: Data, offset: inout Int, final: Bool, limit: Int) throws -> Data {
        guard !ended else { throw FilterError.invalidData }
        var output = Data(count: limit)
        let status = output.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) in
            input.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
                stream.src_ptr = src.bindMemory(to: UInt8.self).baseAddress?.advanced(by: offset)
                stream.src_size = src.count - offset
                stream.dst_ptr = dst.bindMemory(to: UInt8.self).baseAddress
                stream.dst_size = dst.count
                defer {
                    stream.src_ptr = nil
                    stream.dst_ptr = nil
                }
                return compression_stream_process(&stream, final ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0)
            }
        }
        guard status != COMPRESSION_STATUS_ERROR else { throw FilterError.invalidData }
        ended = status == COMPRESSION_STATUS_END
        offset = input.count - stream.src_size
        output.count -= stream.dst_size
        return output
    }
}

public class InputFilter<D: DataProtocol> {
    private let stream: Stream
    private let read: (Int) throws -> D?
    private var input = Data()
    private var offset = 0
    private var final = false

    public init(_ operation: FilterOperation, using algorithm: Algorithm, bufferCapacity: Int = 65536,
                readingFrom readFunc: @escaping (Int) throws -> D?) throws {
        stream = try Stream(operation, algorithm, bufferCapacity)
        read = readFunc
    }
    public func readData(ofLength count: Int) throws -> Data? {
        guard !stream.ended else { return nil }
        guard count >= 0 else { throw FilterError.invalidData }
        var result = Data()
        while result.count < count && !stream.ended {
            if !final && offset == input.count {
                input = try read(stream.capacity).map { Data($0) } ?? Data()
                offset = 0
                final = input.isEmpty
            }
            let limit = min(stream.capacity, count - result.count)
            result.append(try stream.process(input, offset: &offset, final: final, limit: limit))
        }
        return result.isEmpty && stream.ended ? nil : result
    }
}

public class OutputFilter {
    private let stream: Stream
    private let writeFunc: (Data?) throws -> Void
    private var finalized = false

    public init(_ operation: FilterOperation, using algorithm: Algorithm, bufferCapacity: Int = 65536,
                writingTo writeFunc: @escaping (Data?) throws -> Void) throws {
        stream = try Stream(operation, algorithm, bufferCapacity)
        self.writeFunc = writeFunc
    }
    public func write<D: DataProtocol>(_ data: D?) throws {
        guard !finalized else { throw FilterError.invalidData }
        guard let data else { try finalize(); return }
        let input = Data(data)
        var offset = 0
        while offset < input.count {
            let output = try stream.process(input, offset: &offset, final: false, limit: stream.capacity)
            if !output.isEmpty { try writeFunc(output) }
        }
    }
    public func finalize() throws {
        if finalized { return }
        finalized = true
        var offset = 0
        while !stream.ended {
            let output = try stream.process(Data(), offset: &offset, final: true, limit: stream.capacity)
            if !output.isEmpty { try writeFunc(output) }
        }
        try writeFunc(nil)
    }
}
