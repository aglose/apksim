import Compression
import Foundation

@main struct CheckCompressionSwift {
    static func main() throws {
        precondition(Algorithm(rawValue: COMPRESSION_ZLIB) == .zlib)
        for algorithm in [Algorithm.zlib, .lz4, .lzma, .brotli] {
            try roundTrip(algorithm)
        }
        print("Swift Compression OK")
    }

    static func roundTrip(_ algorithm: Algorithm) throws {
        let message = Data((0..<140_000).map { UInt8(truncatingIfNeeded: $0) })
        var packed = Data()
        let output = try OutputFilter(.compress, using: algorithm, bufferCapacity: 127) { part in
            if let part { packed.append(part) }
        }
        try output.write(message.prefix(500))
        try output.write(message.dropFirst(500))
        try output.finalize()
        precondition(!packed.isEmpty && packed.count < message.count)

        var offset = 0
        let input = try InputFilter<Data>(.decompress, using: algorithm, bufferCapacity: 73) { requested in
            guard offset < packed.count else { return nil }
            let bytes = packed.dropFirst(offset).prefix(requested)
            offset += bytes.count
            return bytes
        }
        var result = Data()
        while let chunk = try input.readData(ofLength: 89) {
            precondition(chunk.count <= 89)
            if chunk.isEmpty { break }
            result.append(chunk)
        }
        precondition(result == message)
    }
}
