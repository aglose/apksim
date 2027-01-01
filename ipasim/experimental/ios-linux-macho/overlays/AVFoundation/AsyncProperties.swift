// Values of assets, tracks and metadata that are loaded with `await asset.load(.duration, .tracks)`.
@_exported import AVFoundation
import CoreMedia
import Foundation

open class AVAnyAsyncProperty: CustomStringConvertible, @unchecked Sendable {
    let key: String
    init(key: String) { self.key = key }
    open var description: String { key }
}
// The names that apps import show that `Root` is any type, and that `backDeployedKey` cannot be overridden.
public class AVPartialAsyncProperty<Root>: AVAnyAsyncProperty, @unchecked Sendable {
    /// Code for systems before the asynchronous properties loads by this name.
    public final var backDeployedKey: String { key }
}
public class AVAsyncProperty<Root, Value>: AVPartialAsyncProperty<Root>, @unchecked Sendable {
    let get: (Root) -> Value
    init(_ key: String, _ get: @escaping (Root) -> Value) {
        self.get = get
        super.init(key: key)
    }

    @frozen public enum Status: CustomStringConvertible, Equatable, @unchecked Sendable {
        case notYetLoaded
        case loading
        case loaded(Value)
        case failed(NSError)
        // UNDOCUMENTED: what it says.
        public var description: String {
            switch self {
            case .notYetLoaded: return "not yet loaded"
            case .loading: return "loading"
            case .loaded(let value): return "loaded(\(value))"
            case .failed(let error): return "failed(\(error))"
            }
        }
        // UNDOCUMENTED: when two values are equal whose type cannot tell. Here: if they are the same object.
        public static func == (a: Status, b: Status) -> Bool {
            switch (a, b) {
            case (.notYetLoaded, .notYetLoaded), (.loading, .loading): return true
            case (.loaded(let a), .loaded(let b)):
                func same<T: Equatable>(_ a: T) -> Bool { a == (b as? T) }
                if let a = a as? any Equatable { return same(a) }
                return a as AnyObject === b as AnyObject
            case (.failed(let a), .failed(let b)): return a == b
            default: return false
            }
        }
    }
}

extension AVPartialAsyncProperty where Root: AVAsset {
    public static var duration: AVAsyncProperty<Root, CMTime> { .init("duration") { $0.duration } }
    public static var preferredRate: AVAsyncProperty<Root, Float> { .init("preferredRate") { $0.preferredRate } }
    public static var preferredVolume: AVAsyncProperty<Root, Float> { .init("preferredVolume") { $0.preferredVolume } }
    public static var preferredTransform: AVAsyncProperty<Root, CGAffineTransform> { .init("preferredTransform") { $0.preferredTransform } }
    public static var providesPreciseDurationAndTiming: AVAsyncProperty<Root, Bool> { .init("providesPreciseDurationAndTiming") { $0.providesPreciseDurationAndTiming } }
    public static var tracks: AVAsyncProperty<Root, [AVAssetTrack]> { .init("tracks") { $0.tracks } }
    public static var isPlayable: AVAsyncProperty<Root, Bool> { .init("playable") { $0.isPlayable } }
    public static var isReadable: AVAsyncProperty<Root, Bool> { .init("readable") { $0.isReadable } }
    public static var isExportable: AVAsyncProperty<Root, Bool> { .init("exportable") { $0.isExportable } }
    public static var isComposable: AVAsyncProperty<Root, Bool> { .init("composable") { $0.isComposable } }
    public static var hasProtectedContent: AVAsyncProperty<Root, Bool> { .init("hasProtectedContent") { $0.hasProtectedContent } }
    public static var containsFragments: AVAsyncProperty<Root, Bool> { .init("containsFragments") { $0.containsFragments } }
    public static var creationDate: AVAsyncProperty<Root, AVMetadataItem?> { .init("creationDate") { $0.creationDate } }
    public static var lyrics: AVAsyncProperty<Root, String?> { .init("lyrics") { $0.lyrics } }
    public static var commonMetadata: AVAsyncProperty<Root, [AVMetadataItem]> { .init("commonMetadata") { $0.commonMetadata } }
    public static var metadata: AVAsyncProperty<Root, [AVMetadataItem]> { .init("metadata") { $0.metadata } }
    public static var availableMetadataFormats: AVAsyncProperty<Root, [AVMetadataFormat]> { .init("availableMetadataFormats") { $0.availableMetadataFormats } }
    public static var availableMediaCharacteristicsWithMediaSelectionOptions: AVAsyncProperty<Root, [AVMediaCharacteristic]> { .init("availableMediaCharacteristicsWithMediaSelectionOptions") { $0.availableMediaCharacteristicsWithMediaSelectionOptions } }
    public static var preferredMediaSelection: AVAsyncProperty<Root, AVMediaSelection> { .init("preferredMediaSelection") { $0.preferredMediaSelection } }
    public static var constituentFileURLs: AVAsyncProperty<Root, [URL]> { .init("constituentFileURLs") { _ in [] } }
}
extension AVPartialAsyncProperty where Root: AVURLAsset {
    public static var tracks: AVAsyncProperty<Root, [AVAssetTrack]> { .init("tracks") { $0.tracks } }
    public static var variants: AVAsyncProperty<Root, [AVAssetVariant]> { .init("variants") { $0.variants } }
    public static var sidecarURL: AVAsyncProperty<Root, URL?> { .init("sidecarURL") { _ in nil } }
}
extension AVPartialAsyncProperty where Root: AVAssetTrack {
    public static var formatDescriptions: AVAsyncProperty<Root, [CMFormatDescription]> { .init("formatDescriptions") { $0.formatDescriptions as! [CMFormatDescription] } }
    public static var isPlayable: AVAsyncProperty<Root, Bool> { .init("playable") { $0.isPlayable } }
    public static var isDecodable: AVAsyncProperty<Root, Bool> { .init("decodable") { $0.isDecodable } }
    public static var isEnabled: AVAsyncProperty<Root, Bool> { .init("enabled") { $0.isEnabled } }
    public static var isSelfContained: AVAsyncProperty<Root, Bool> { .init("selfContained") { $0.isSelfContained } }
    public static var totalSampleDataLength: AVAsyncProperty<Root, Int64> { .init("totalSampleDataLength") { $0.totalSampleDataLength } }
    public static var timeRange: AVAsyncProperty<Root, CMTimeRange> { .init("timeRange") { $0.timeRange } }
    public static var naturalTimeScale: AVAsyncProperty<Root, CMTimeScale> { .init("naturalTimeScale") { $0.naturalTimeScale } }
    public static var estimatedDataRate: AVAsyncProperty<Root, Float> { .init("estimatedDataRate") { $0.estimatedDataRate } }
    public static var languageCode: AVAsyncProperty<Root, String?> { .init("languageCode") { $0.languageCode } }
    public static var extendedLanguageTag: AVAsyncProperty<Root, String?> { .init("extendedLanguageTag") { $0.extendedLanguageTag } }
    public static var naturalSize: AVAsyncProperty<Root, CGSize> { .init("naturalSize") { $0.naturalSize } }
    public static var preferredTransform: AVAsyncProperty<Root, CGAffineTransform> { .init("preferredTransform") { $0.preferredTransform } }
    public static var preferredVolume: AVAsyncProperty<Root, Float> { .init("preferredVolume") { $0.preferredVolume } }
    public static var nominalFrameRate: AVAsyncProperty<Root, Float> { .init("nominalFrameRate") { $0.nominalFrameRate } }
    public static var minFrameDuration: AVAsyncProperty<Root, CMTime> { .init("minFrameDuration") { $0.minFrameDuration } }
    public static var requiresFrameReordering: AVAsyncProperty<Root, Bool> { .init("requiresFrameReordering") { $0.requiresFrameReordering } }
    public static var commonMetadata: AVAsyncProperty<Root, [AVMetadataItem]> { .init("commonMetadata") { $0.commonMetadata } }
    public static var metadata: AVAsyncProperty<Root, [AVMetadataItem]> { .init("metadata") { $0.metadata } }
}
extension AVPartialAsyncProperty where Root: AVMetadataItem {
    public static var value: AVAsyncProperty<Root, (NSObjectProtocol & NSCopying)?> { .init("value") { $0.value } }
    public static var stringValue: AVAsyncProperty<Root, String?> { .init("stringValue") { $0.stringValue } }
    public static var numberValue: AVAsyncProperty<Root, NSNumber?> { .init("numberValue") { $0.numberValue } }
    public static var dateValue: AVAsyncProperty<Root, Date?> { .init("dateValue") { $0.dateValue } }
    public static var dataValue: AVAsyncProperty<Root, Data?> { .init("dataValue") { $0.dataValue } }
    public static var extraAttributes: AVAsyncProperty<Root, [AVMetadataExtraAttributeKey: Any]?> { .init("extraAttributes") { $0.extraAttributes } }
}

extension AVAsynchronousKeyValueLoading {
    public func status<A>(of property: AVAsyncProperty<Self, A>) -> AVAsyncProperty<Self, A>.Status {
        var error: NSError?
        switch statusOfValue(forKey: property.key, error: &error) {
        case .loaded: return .loaded(property.get(self))
        case .loading: return .loading
        case .failed, .cancelled: return .failed(error ?? AVError(.unknown) as NSError)
        default: return .notYetLoaded
        }
    }
    /// The value of what has been loaded. Apps import it (names.txt), from what the compiler puts into them; none can call it by name.
    /// UNDOCUMENTED: which error `load` throws for one whose loading ended without a value and without an error.
    @usableFromInline func value<A>(of property: AVAsyncProperty<Self, A>) throws -> A {
        switch status(of: property) {
        case .loaded(let value): return value
        case .failed(let error): throw error
        case .notYetLoaded, .loading: throw AVError(.unknown)
        }
    }

    private func loaded(_ properties: [AVPartialAsyncProperty<Self>], _ isolation: isolated (any Actor)?) async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            loadValuesAsynchronously(forKeys: properties.map(\.key)) { c.resume() }
        }
    }
    public func load<A>(_ property: AVAsyncProperty<Self, A>, isolation: isolated (any Actor)? = #isolation) async throws -> A {
        await loaded([property], isolation)
        return try value(of: property)
    }
    public func load<A, B, each C>(_ a: AVAsyncProperty<Self, A>, _ b: AVAsyncProperty<Self, B>, _ c: repeat AVAsyncProperty<Self, each C>,
                                   isolation: isolated (any Actor)? = #isolation) async throws -> (A, B, repeat each C) {
        var all: [AVPartialAsyncProperty<Self>] = [a, b]
        repeat all.append(each c)
        await loaded(all, isolation)
        return (try value(of: a), try value(of: b), repeat try value(of: each c))
    }
}

// What apps from Xcode 15 and older call. UNDOCUMENTED: up to how many properties there were; more than these an app would miss by name.
extension AVAsynchronousKeyValueLoading {
    @_disfavoredOverload public func load<A>(_ a: AVAsyncProperty<Self, A>) async throws -> A {
        await loaded([a], nil)
        return try value(of: a)
    }
    @_disfavoredOverload public func load<A, B>(_ a: AVAsyncProperty<Self, A>, _ b: AVAsyncProperty<Self, B>) async throws
        -> (A, B) {
        await loaded([a, b], nil)
        return (try value(of: a), try value(of: b))
    }
    @_disfavoredOverload public func load<A, B, C>(_ a: AVAsyncProperty<Self, A>, _ b: AVAsyncProperty<Self, B>, _ c: AVAsyncProperty<Self, C>) async throws
        -> (A, B, C) {
        await loaded([a, b, c], nil)
        return (try value(of: a), try value(of: b), try value(of: c))
    }
    @_disfavoredOverload public func load<A, B, C, D>(_ a: AVAsyncProperty<Self, A>, _ b: AVAsyncProperty<Self, B>, _ c: AVAsyncProperty<Self, C>, _ d: AVAsyncProperty<Self, D>) async throws
        -> (A, B, C, D) {
        await loaded([a, b, c, d], nil)
        return (try value(of: a), try value(of: b), try value(of: c), try value(of: d))
    }
    @_disfavoredOverload public func load<A, B, C, D, E>(_ a: AVAsyncProperty<Self, A>, _ b: AVAsyncProperty<Self, B>, _ c: AVAsyncProperty<Self, C>, _ d: AVAsyncProperty<Self, D>, _ e: AVAsyncProperty<Self, E>) async throws
        -> (A, B, C, D, E) {
        await loaded([a, b, c, d, e], nil)
        return (try value(of: a), try value(of: b), try value(of: c), try value(of: d), try value(of: e))
    }
    @_disfavoredOverload public func load<A, B, C, D, E, F>(_ a: AVAsyncProperty<Self, A>, _ b: AVAsyncProperty<Self, B>, _ c: AVAsyncProperty<Self, C>, _ d: AVAsyncProperty<Self, D>, _ e: AVAsyncProperty<Self, E>, _ f: AVAsyncProperty<Self, F>) async throws
        -> (A, B, C, D, E, F) {
        await loaded([a, b, c, d, e, f], nil)
        return (try value(of: a), try value(of: b), try value(of: c), try value(of: d), try value(of: e), try value(of: f))
    }
    @_disfavoredOverload public func load<A, B, C, D, E, F, G>(_ a: AVAsyncProperty<Self, A>, _ b: AVAsyncProperty<Self, B>, _ c: AVAsyncProperty<Self, C>, _ d: AVAsyncProperty<Self, D>, _ e: AVAsyncProperty<Self, E>, _ f: AVAsyncProperty<Self, F>, _ g: AVAsyncProperty<Self, G>) async throws
        -> (A, B, C, D, E, F, G) {
        await loaded([a, b, c, d, e, f, g], nil)
        return (try value(of: a), try value(of: b), try value(of: c), try value(of: d), try value(of: e), try value(of: f), try value(of: g))
    }
    @_disfavoredOverload public func load<A, B, C, D, E, F, G, H>(_ a: AVAsyncProperty<Self, A>, _ b: AVAsyncProperty<Self, B>, _ c: AVAsyncProperty<Self, C>, _ d: AVAsyncProperty<Self, D>, _ e: AVAsyncProperty<Self, E>, _ f: AVAsyncProperty<Self, F>, _ g: AVAsyncProperty<Self, G>, _ h: AVAsyncProperty<Self, H>) async throws
        -> (A, B, C, D, E, F, G, H) {
        await loaded([a, b, c, d, e, f, g, h], nil)
        return (try value(of: a), try value(of: b), try value(of: c), try value(of: d), try value(of: e), try value(of: f), try value(of: g), try value(of: h))
    }
}
