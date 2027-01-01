// The rest of what an app reads by `@Environment` of the device: its settings for who sees or moves differently, the calendar, the time zone.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import Observation
import UIKit

public enum LegibilityWeight: Hashable, Sendable { case regular, bold
  public init?(_ w: UILegibilityWeight) { switch w { case .regular: self = .regular; case .bold: self = .bold; default: return nil } }
}
public enum ColorSchemeContrast: Hashable, CaseIterable, Sendable { case standard, increased
  public init?(_ c: UIAccessibilityContrast) { switch c { case .normal: self = .standard; case .high: self = .increased; default: return nil } }
}
public struct BackgroundProminence: Hashable, Sendable {
  let isIncreased: Bool
  public static let standard = BackgroundProminence(isIncreased: false), increased = BackgroundProminence(isIncreased: true)
}
extension EnvironmentValues {
  private enum Weight {}
  private enum Contrast {}
  private enum Calendar_ {}
  private enum Zone {}
  private enum Prominence {}
  private enum Material_ {}
  private enum Luminance {}
  private enum Wheel {}

  public var pixelLength: CGFloat { 1 / max(1, displayScale) }
  /// Dates in a Text and the date pickers look at both.
  public var calendar: Calendar { get { ownCalendar ?? .current } set { self[_ApxKey(Calendar_.self, nil)] = newValue as Calendar? } }
  public var timeZone: TimeZone { get { ownZone ?? ownCalendar?.timeZone ?? .current } set { self[_ApxKey(Zone.self, nil)] = newValue as TimeZone? } }
  /// nil: the program's.
  var ownCalendar: Calendar? { self[_ApxKey(Calendar_.self, nil)] }
  var ownZone: TimeZone? { self[_ApxKey(Zone.self, nil)] }
  /// The calendar with the locale and the time zone of the environment.
  var fullCalendar: Calendar {
    var c = calendar
    if let ownLocale { c.locale = ownLocale }
    if let ownZone { c.timeZone = ownZone }
    return c
  }
  mutating func takeTimes(from e: EnvironmentValues) {
    if let l = e.ownLocale { locale = l }
    if let c = e.ownCalendar { calendar = c }
    if let z = e.ownZone { timeZone = z }
  }

  public var legibilityWeight: LegibilityWeight? { get { self[_ApxKey(Weight.self, nil)] } set { _apxUnread("legibilityWeight", newValue, nil); self[_ApxKey(Weight.self, nil)] = newValue } }
  public internal(set) var colorSchemeContrast: ColorSchemeContrast { get { self[_ApxKey(Contrast.self, .standard)] } set { self[_ApxKey(Contrast.self, .standard)] = newValue } }
  /// UNDOCUMENTED: which of the views here have a strong background: a row of a List has none, chosen or not.
  public var backgroundProminence: BackgroundProminence { get { self[_ApxKey(Prominence.self, .standard)] } set { _apxUnread("backgroundProminence", newValue, .standard); self[_ApxKey(Prominence.self, .standard)] = newValue } }
  /// UNDOCUMENTED: what "vibrant rendering" looks like. Styles are drawn over a material as they are over a color.
  public var backgroundMaterial: Material? { get { self[_ApxKey(Material_.self, nil)] } set { self[_ApxKey(Material_.self, nil)] = newValue } }
  public var isLuminanceReduced: Bool { get { self[_ApxKey(Luminance.self, false)] } set { _apxUnread("isLuminanceReduced", newValue, false); self[_ApxKey(Luminance.self, false)] = newValue } }
  public var defaultWheelPickerItemHeight: CGFloat { get { self[_ApxKey(Wheel.self, 32)] } set { _apxUnread("defaultWheelPickerItemHeight", newValue, 32); self[_ApxKey(Wheel.self, 32)] = newValue } }
  /// Of the document around, or, UNDOCUMENTED which, of the window that the user works in.
  public var undoManager: UndoManager? { documentUndo ?? UIApplication.shared.windows.first { $0.isKeyWindow }?.undoManager }

  // As on a phone that nobody has set up in another way: UIKit answers the same questions.
  public var accessibilityEnabled: Bool { UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning }
  public var accessibilityVoiceOverEnabled: Bool { UIAccessibility.isVoiceOverRunning }
  public var accessibilitySwitchControlEnabled: Bool { UIAccessibility.isSwitchControlRunning }
  public var accessibilityReduceMotion: Bool { UIAccessibility.isReduceMotionEnabled }
  public var accessibilityReduceTransparency: Bool { UIAccessibility.isReduceTransparencyEnabled }
  public var accessibilityInvertColors: Bool { UIAccessibility.isInvertColorsEnabled }
  public var accessibilityDifferentiateWithoutColor: Bool { UIAccessibility.shouldDifferentiateWithoutColor }
  public var accessibilityShowButtonShapes: Bool { UIAccessibility.buttonShapesEnabled }
  public var accessibilityLargeContentViewerEnabled: Bool { false }
  public var accessibilityPlayAnimatedImages: Bool { true }
  public var accessibilityDimFlashingLights: Bool { false }
  public var accessibilityQuickActionsEnabled: Bool { false }
  public var accessibilityAssistiveAccessEnabled: Bool { false }
  /// Nothing films this screen, and there is no pointer and no focus of a keyboard.
  public var isSceneCaptured: Bool { false }
  public var isActivityFullscreen: Bool { false }
  public var isFocusEffectEnabled: Bool { true }
  public var isHoverEffectEnabled: Bool { true }
}
#endif
