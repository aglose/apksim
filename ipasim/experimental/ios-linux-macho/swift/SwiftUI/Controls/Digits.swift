// Numbers that SwiftUI writes itself, in the digits of the locale around them.
import Foundation

private let digits = NumberFormatter()
/// `n` with at least that many digits, ungrouped: a day, or the minutes of a clock.
public func _apxDigits(_ n: Int, _ least: Int, _ l: Locale) -> String {
  _apxLock.lock(); defer { _apxLock.unlock() }
  if digits.locale != l { digits.locale = l }
  digits.usesGroupingSeparator = false; digits.minimumIntegerDigits = least
  return digits.string(from: NSNumber(value: n)) ?? "\(n)"
}
