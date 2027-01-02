// Older deployment targets inline some price and currency lookups. Their
// imported names refer to this resilient enum and its conversions. Keep them
// internal to the overlay while making them available to precompiled clients.
import Foundation

@usableFromInline enum BackingValue: Equatable, Decodable {
  case `nil`
  case string(String)
  case number(Decimal)
  case boolean(Bool)
  case array([BackingValue])
  case object([String: BackingValue])

  @usableFromInline init(from decoder: Decoder) throws {
    let c = try decoder.singleValueContainer()
    if c.decodeNil() { self = .nil }
    else if let b = try? c.decode(Bool.self) { self = .boolean(b) }
    else if let s = try? c.decode(String.self) { self = .string(s) }
    else if let n = try? c.decode(Decimal.self) { self = .number(n) }
    else if let a = try? c.decode([BackingValue].self) { self = .array(a) }
    else { self = .object(try c.decode([String: BackingValue].self)) }
  }

  @usableFromInline subscript(key: String) -> Self {
    guard case .object(let fields) = self else { return .nil }
    return fields[key] ?? .nil
  }

  @usableFromInline func value<T>(atKeyPath keys: String..., sentinel: @autoclosure () -> T,
                                  transform: (BackingValue) -> T?) -> T {
    let field = keys.reduce(self) { $0[$1] }
    if case .nil = field { return sentinel() }
    return transform(field) ?? sentinel()
  }
}

extension String {
  @usableFromInline init?(_ field: BackingValue) {
    guard case .string(let text) = field else { return nil }
    self = text
  }
}

extension Decimal {
  @usableFromInline init?(_ field: BackingValue) {
    switch field {
    case .number(let value): self = value
    case .string(let text):
      // Require the whole string to be numeric. Decimal(string:) accepts prefixes.
      guard let value = try? JSONDecoder().decode(Decimal.self, from: Data(text.utf8)) else { return nil }
      self = value
    default: return nil
    }
  }
}
