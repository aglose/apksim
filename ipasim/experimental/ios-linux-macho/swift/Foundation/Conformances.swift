// What Apple's documentation says that types of the old overlay and of swift-foundation conform to, and their sources do not.

// Values, or objects that nothing changes once they are made. The overlay is older than Sendable.
extension AsyncCharacterSequence: @unchecked Sendable where Base: Sendable {}
extension AsyncLineSequence: @unchecked Sendable where Base: Sendable {}
extension AsyncUnicodeScalarSequence: @unchecked Sendable where Base: Sendable {}
extension CharacterSet: @unchecked Sendable {}
extension ErrorUserInfoKey: @unchecked Sendable {}
extension IndexSet: @unchecked Sendable {}
extension IndexSet.Index: @unchecked Sendable {}
extension IndexSet.RangeView: @unchecked Sendable {}
extension Measurement: @unchecked Sendable {}
extension NSKeyValueObservedChange: @unchecked Sendable where Value: Sendable {}
extension PersonNameComponents: @unchecked Sendable {}
extension URLError.BackgroundTaskCancelledReason: @unchecked Sendable {}
extension URLError.Code: @unchecked Sendable {}
extension URLError.NetworkUnavailableReason: @unchecked Sendable {}
extension URLRequest: @unchecked Sendable {}

@available(macOS 13.0, iOS 16.0, tvOS 16.0, watchOS 9.0, *)
extension URL.FormatStyle.Component: CustomStringConvertible {
    /// UNDOCUMENTED: the text. Here the name of the case.
    public var description: String {
        switch self {
        case .scheme: return "scheme"
        case .user: return "user"
        case .password: return "password"
        case .host: return "host"
        case .port: return "port"
        case .path: return "path"
        case .query: return "query"
        case .fragment: return "fragment"
        }
    }
}

/// When the text of an interval changes. UNDOCUMENTED: which of its ends moves. Here the later one, as in a clock that counts up from a date.
@available(macOS 15, iOS 18, tvOS 18, watchOS 11, *)
extension Date.ComponentsFormatStyle: DiscreteFormatStyle {
    public func discreteInput(after input: Range<Date>) -> Range<Date>? {
        for more in 1 ... 3 {  // more than one where months are of different lengths
            guard let end = edge(of: input, more: more) else { return nil }
            if end > input.upperBound { return input.lowerBound ..< end }
        }
        return nil
    }
    public func discreteInput(before input: Range<Date>) -> Range<Date>? {
        guard let end = edge(of: input, more: 0), end > input.lowerBound else { return nil }
        return input.lowerBound ..< Date(timeIntervalSinceReferenceDate: Swift.min(end, input.upperBound).timeIntervalSinceReferenceDate.nextDown)
    }
    public func input(after input: Range<Date>) -> Range<Date>? {
        input.lowerBound ..< Date(timeIntervalSinceReferenceDate: input.upperBound.timeIntervalSinceReferenceDate.nextUp)
    }
    public func input(before input: Range<Date>) -> Range<Date>? {
        input.isEmpty ? nil : input.lowerBound ..< Date(timeIntervalSinceReferenceDate: input.upperBound.timeIntervalSinceReferenceDate.nextDown)
    }
    /// The end of the shortest interval with this text, or with `more` of its smallest field.
    private func edge(of input: Range<Date>, more: Int) -> Date? {
        let components = options.map(\.component)
        guard let last = components.last else { return nil }
        var parts = calendar.dateComponents(Set(components), from: input.lowerBound, to: input.upperBound)
        parts.setValue((parts.value(for: last) ?? 0) + more, for: last)
        return calendar.date(byAdding: parts, to: input.lowerBound)
    }
}
