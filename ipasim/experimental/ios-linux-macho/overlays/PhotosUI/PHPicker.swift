@_exported import PhotosUI
import Foundation
import Photos

/// What the picker shows.
public struct PHPickerFilter: Hashable, @unchecked Sendable {
  let object: __PHPickerFilter

  public static var images: PHPickerFilter { PHPickerFilter(object: .images) }
  public static var videos: PHPickerFilter { PHPickerFilter(object: .videos) }
  public static var livePhotos: PHPickerFilter { PHPickerFilter(object: .livePhotos) }
  public static func any(of subfilters: [PHPickerFilter]) -> PHPickerFilter {
    PHPickerFilter(object: .anyFilterMatchingSubfilters(subfilters.map { $0.object }))
  }
}

public struct PHPickerConfiguration: Hashable, @unchecked Sendable {
  public enum AssetRepresentationMode: Hashable, Sendable {
    case automatic, current, compatible
    fileprivate var number: Int { switch self { case .automatic: 0; case .current: 1; case .compatible: 2 } }
    fileprivate init(_ number: Int) { self = number == 1 ? .current : number == 2 ? .compatible : .automatic }
  }

  public var preferredAssetRepresentationMode: AssetRepresentationMode = .automatic
  public var selectionLimit = 1
  public var filter: PHPickerFilter?
  public var preselectedAssetIdentifiers: [String] = []
  private var library: PHPhotoLibrary?

  public init() {}
  public init(photoLibrary: PHPhotoLibrary) { library = photoLibrary }

  var object: __PHPickerConfiguration {
    let object = library.map { __PHPickerConfiguration(photoLibrary: $0) } ?? __PHPickerConfiguration()
    object.preferredAssetRepresentationMode =
      __PHPickerConfigurationAssetRepresentationMode(rawValue: preferredAssetRepresentationMode.number)!
    object.selectionLimit = selectionLimit
    object.filter = filter?.object
    object.preselectedAssetIdentifiers = preselectedAssetIdentifiers
    return object
  }
  init(_ object: __PHPickerConfiguration) {
    preferredAssetRepresentationMode = AssetRepresentationMode(object.preferredAssetRepresentationMode.rawValue)
    selectionLimit = object.selectionLimit
    filter = object.filter.map { PHPickerFilter(object: $0) }
    preselectedAssetIdentifiers = object.preselectedAssetIdentifiers
  }
}

/// One thing that the user picked.
public struct PHPickerResult: Hashable {
  private let object: __PHPickerResult
  public var itemProvider: NSItemProvider { object.itemProvider }
  public var assetIdentifier: String? { object.assetIdentifier }
}

extension PHPickerResult: _ObjectiveCBridgeable {
  public func _bridgeToObjectiveC() -> __PHPickerResult { object }
  public static func _forceBridgeFromObjectiveC(_ source: __PHPickerResult, result: inout PHPickerResult?) {
    result = PHPickerResult(object: source)
  }
  public static func _conditionallyBridgeFromObjectiveC(_ source: __PHPickerResult, result: inout PHPickerResult?) -> Bool {
    result = PHPickerResult(object: source)
    return true
  }
  public static func _unconditionallyBridgeFromObjectiveC(_ source: __PHPickerResult?) -> PHPickerResult {
    PHPickerResult(object: source!)
  }
}

extension PHPickerViewController {
  @nonobjc public convenience init(configuration: PHPickerConfiguration) { self.init(__configuration: configuration.object) }
  @nonobjc public var configuration: PHPickerConfiguration { PHPickerConfiguration(__configuration) }
}
