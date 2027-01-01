// What `Text(date, format: ..)` can say in less room, for `textVariant(.sizeDependent)`.
#if canImport(UIKit)
import Foundation

/// A format with shorter ones that say the same, or the most important part of it.
protocol _ApxNarrows { var narrower: [Self] { get } }
extension Text {
  var narrower: [Text] {
    guard case .other(let s) = storage else { return [] }
    return s.narrower.map { var t = self; t.storage = .other($0); return t }
  }
}
extension FormatStyle { var allNarrower: [Self] { (self as? any _ApxNarrows)?.narrower as? [Self] ?? [] } }

extension Date.RelativeFormatStyle: _ApxNarrows {
  var narrower: [Self] { let all: [UnitsStyle] = unitsStyle == .abbreviated ? [.narrow] : unitsStyle == .narrow ? [] : [.abbreviated, .narrow]; return all.map { var s = self; s.unitsStyle = $0; return s } }
}
extension Date.ComponentsFormatStyle: _ApxNarrows {
  var narrower: [Self] { let all: [Style] = style == .narrow ? [] : style == .abbreviated || style == .condensedAbbreviated ? [.narrow] : [.abbreviated, .narrow]; return all.map { var s = self; s.style = $0; return s } }
}
extension Duration.UnitsFormatStyle: _ApxNarrows {
  var narrower: [Self] { let all: [UnitWidth] = unitWidth == .narrow ? [] : unitWidth == .abbreviated ? [.narrow] : [.abbreviated, .narrow]; return all.map { var s = self; s.unitWidth = $0; return s } }
}
extension Measurement.FormatStyle: _ApxNarrows {
  var narrower: [Self] { let all: [Measurement<UnitType>.FormatStyle.UnitWidth] = width == .narrow ? [] : width == .abbreviated ? [.narrow] : [.abbreviated, .narrow]; return all.map { var s = self; s.width = $0; return s } }
}
extension Date.FormatStyle: _ApxNarrows {
  /// The words for days and months get shorter; numbers have no other form. Which fields there are, the format says as it writes some date.
  var narrower: [Self] {
    let s = attributedStyle.format(Date(timeIntervalSinceReferenceDate: 0))
    func word(_ f: AttributeScopes.FoundationAttributes.DateFieldAttribute.Field) -> Bool { s.runs.contains { $0.dateField == f && s[$0.range].characters.contains { $0.isLetter } } }
    let day = word(.weekday), month = word(.month)
    if !day && !month { return [] }
    var short = self, least = self
    if day { short = short.weekday(.abbreviated); least = least.weekday(.narrow) }
    if month { short = short.month(.abbreviated); least = least.month(.defaultDigits) }
    let own = format(Date(timeIntervalSinceReferenceDate: 0)).count
    return [short, least].filter { $0.format(Date(timeIntervalSinceReferenceDate: 0)).count < own }
  }
}
#endif
