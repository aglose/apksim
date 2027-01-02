// What the modules between SwiftUI and another framework (overlays/_*_SwiftUI) need of SwiftUI beyond its interface.
#if canImport(UIKit)
import UIKit

extension Color {
  /// The colour as a view in `environment` shows it.
  public func _apxUIColor(in environment: EnvironmentValues) -> UIColor { box.kind.fill(environment).uiColor }
}
#endif
