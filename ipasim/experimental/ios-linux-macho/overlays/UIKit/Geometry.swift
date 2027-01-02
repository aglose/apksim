// UIGeometry.h's inline function under its name in Swift. In the app itself, as with the real SDK, so there is no symbol for it.
import UIKit

extension CGRect {
  @_alwaysEmitIntoClient
  public func inset(by insets: UIEdgeInsets) -> CGRect { UIEdgeInsetsInsetRect(self, insets) }
}
