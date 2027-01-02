// https://developer.apple.com/documentation/screencapturekit/sccontentsharingpicker
// What an app wants of the picker is kept for it to read back: nobody picks anything here, as in the kit.
import Foundation
import ObjectiveC
@_exported import ScreenCaptureKit

public struct SCContentSharingPickerConfiguration {
  // UNDOCUMENTED: what they are at first
  public var showsCameraControl = false
  public var showsMicrophoneControl = false
  public init() {}
}

private final class Wishes {
  var all: SCContentSharingPickerConfiguration?
  var usual = SCContentSharingPickerConfiguration()
  nonisolated(unsafe) static var key: UInt8 = 0
}
private let lock = NSLock()
extension SCContentSharingPicker {
  private func with<T>(_ body: (Wishes) -> T) -> T {
    lock.withLock {
      if let w = objc_getAssociatedObject(self, &Wishes.key) as? Wishes { return body(w) }
      let w = Wishes()
      objc_setAssociatedObject(self, &Wishes.key, w, .OBJC_ASSOCIATION_RETAIN)
      return body(w)
    }
  }
  public var configuration: SCContentSharingPickerConfiguration? {
    get { with { $0.all } }
    set { with { $0.all = newValue } }
  }
  public var defaultConfiguration: SCContentSharingPickerConfiguration {
    get { with { $0.usual } }
    set { with { $0.usual = newValue } }
  }
  /// There is nothing that reads one back, and the picker shows nothing for a stream.
  public func setConfiguration(_ configuration: SCContentSharingPickerConfiguration?, for stream: SCStream) {}
}
