// Pictures one after the other, and the renditions of a stream.
import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation

extension AVAssetImageGenerator {
    public struct Images: AsyncSequence, AsyncIteratorProtocol {
        public enum Element {
            case success(requestedTime: CMTime, image: CGImage, actualTime: CMTime)
            case failure(requestedTime: CMTime, error: any Error)

            public var requestedTime: CMTime {
                switch self {
                case .success(let time, _, _), .failure(let time, _): return time
                }
            }
            public var image: CGImage {
                get throws {
                    switch self {
                    case .success(_, let image, _): return image
                    case .failure(_, let error): throw error
                    }
                }
            }
            public var actualTime: CMTime {
                get throws {
                    switch self {
                    case .success(_, _, let time): return time
                    case .failure(_, let error): throw error
                    }
                }
            }
        }
        public typealias AsyncIterator = Images
        var made: AsyncStream<Element>.Iterator
        public func makeAsyncIterator() -> Images { self }
        public mutating func next() async -> Element? { await made.next() }
    }

    public func image(at time: CMTime) async throws -> (image: CGImage, actualTime: CMTime) {
        try await withCheckedThrowingContinuation { c in
            generateCGImageAsynchronously(for: time) { image, actual, error in
                if let image { c.resume(returning: (image, actual)) } else { c.resume(throwing: error ?? AVError(.unknown)) }
            }
        }
    }
    public func images(for times: [CMTime]) -> Images {
        let stream = AsyncStream(Images.Element.self) { c in
            if times.isEmpty { return c.finish() }
            let lock = NSLock()
            var left = times.count
            generateCGImagesAsynchronously(forTimes: times.map { NSValue(time: $0) }) { requested, image, actual, result, error in
                if result == .succeeded, let image {
                    c.yield(.success(requestedTime: requested, image: image, actualTime: actual))
                } else {
                    c.yield(.failure(requestedTime: requested, error: error ?? AVError(result == .cancelled ? .operationCancelled : .unknown)))
                }
                lock.lock()
                left -= 1
                let last = left == 0
                lock.unlock()
                if last { c.finish() }
            }
        }
        return Images(made: stream.makeAsyncIterator())
    }
}

private func known(_ rate: Double) -> Double? { rate < 0 ? nil : rate }
extension AVAssetVariant {
    public var peakBitRate: Double? { known(__peakBitRate) }
    public var averageBitRate: Double? { known(__averageBitRate) }
}
extension AVAssetVariantVideoAttributes {
    public var nominalFrameRate: Double? { known(__nominalFrameRate) }
    public var codecTypes: [CMVideoCodecType] { __codecTypes.map(\.uint32Value) }
}
