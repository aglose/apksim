@_exported import UIKit

extension UICalendarView.Decoration {
  @MainActor @preconcurrency public static func `default`(
    color: UIColor? = nil, size: UICalendarView.DecorationSize = .medium
  ) -> UICalendarView.Decoration { UICalendarView.Decoration(image: nil, color: color, size: size) }
  @MainActor @preconcurrency public static func image(
    _ image: UIImage?, color: UIColor? = nil, size: UICalendarView.DecorationSize = .medium
  ) -> UICalendarView.Decoration { UICalendarView.Decoration(image: image, color: color, size: size) }
}
