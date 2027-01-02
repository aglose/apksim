// https://developer.apple.com/documentation/tipkit
// What a tip is made of. Which one is shown is Store.swift, how it looks Views.swift.
import Foundation
import SwiftUI

public protocol Tip: Identifiable, Sendable {
  typealias Rule = Tips.Rule
  typealias Event = Tips.Event
  typealias Action = Tips.Action
  typealias Option = TipOption
  typealias Status = Tips.Status
  typealias InvalidationReason = Tips.InvalidationReason
  typealias IgnoresDisplayFrequency = Tips.IgnoresDisplayFrequency
  typealias MaxDisplayCount = Tips.MaxDisplayCount
  typealias MaxDisplayDuration = Tips.MaxDisplayDuration

  var id: String { get }
  var title: Text { get }
  var message: Text? { get }
  var image: Image? { get }
  @Tips.RuleBuilder var rules: [Self.Rule] { get }
  @Tips.OptionsBuilder var options: [any TipOption] { get }
  @Tips.ActionBuilder var actions: [Self.Action] { get }
}

extension Tip {
  // "By default the type name of the Tip conforming struct."
  public var id: String { String(describing: Self.self) }
  public var message: Text? { nil }
  public var image: Image? { nil }
  @Tips.RuleBuilder public var rules: [Self.Rule] {}
  @Tips.OptionsBuilder public var options: [any TipOption] {}
  @Tips.ActionBuilder public var actions: [Self.Action] {}

  public var status: Self.Status { TipStore.shared.status(of: self) }
  public var shouldDisplay: Bool { status == .available }
  public var statusUpdates: AsyncStream<Self.Status> {
    let tip = self
    return TipStore.shared.updates { tip.status }
  }
  public var shouldDisplayUpdates: AsyncMapSequence<AsyncStream<Self.Status>, Bool> { statusUpdates.map { $0 == .available } }
  public func invalidate(reason: Self.InvalidationReason) { TipStore.shared.invalidate(id, reason) }
  public func resetEligibility() async { TipStore.shared.reset(id) }
}

public struct AnyTip: Tip {
  let wrapped: any Tip
  public init(_ tip: any Tip) { wrapped = (tip as? AnyTip)?.wrapped ?? tip }
  public var id: String { wrapped.id }
  public var title: Text { wrapped.title }
  public var message: Text? { wrapped.message }
  public var image: Image? { wrapped.image }
  public var rules: [Tips.Rule] { return wrapped.rules }
  public var options: [any TipOption] { return wrapped.options }
  public var actions: [Tips.Action] { return wrapped.actions }
}

public protocol TipOption: Sendable {}

public struct TipKitError: LocalizedError, Hashable, Sendable {
  public let description: String
  public var errorDescription: String? { description }
  public static let invalidPredicateValueType = TipKitError(description: "The predicate's value has a type that rules cannot use.")
  public static let missingGroupContainerEntitlements = TipKitError(description: "The app has no such app group.")
  public static let tipsDatastoreAlreadyConfigured = TipKitError(description: "The tips datastore is configured already.")
}

@frozen public enum Tips {}

extension Tips {
  public enum Status: Hashable, Sendable {
    case pending, available
    case invalidated(InvalidationReason)
  }

  public enum InvalidationReason: Hashable, Sendable {
    case actionPerformed, displayCountExceeded, displayDurationExceeded, tipClosed
    /// As the store writes it.
    init?(kept: String) {
      guard let same = [Self.actionPerformed, .displayCountExceeded, .displayDurationExceeded, .tipClosed].first(where: { $0.kept == kept }) else { return nil }
      self = same
    }
    var kept: String { "\(self)" }
  }

  public struct IgnoresDisplayFrequency: TipOption {
    let value: Bool
    public init(_ ignoresDisplayFrequency: Bool) { value = ignoresDisplayFrequency }
  }

  public struct MaxDisplayCount: TipOption {
    let value: Int
    public init(_ maxDisplayCount: Int) { value = maxDisplayCount }
  }

  public struct MaxDisplayDuration: TipOption {
    let value: TimeInterval
    public init(_ maxDisplayDuration: TimeInterval) { value = maxDisplayDuration }
  }

  public struct Action: Identifiable, Sendable {
    public let id: String
    public let index: Int?
    @preconcurrency public let handler: @MainActor @Sendable () -> Void
    public let label: @Sendable () -> Text
    let named: Bool

    @preconcurrency public init(id: String? = nil, perform handler: @escaping @MainActor @Sendable () -> Void = {}, _ label: @escaping @Sendable () -> Text) {
      self.init(id: id ?? "", index: nil, handler: handler, label: label, named: id != nil)
    }
    @preconcurrency nonisolated public init(id: String? = nil, title: some StringProtocol, perform handler: @escaping @MainActor @Sendable () -> Void = {}) {
      let title = String(title)
      self.init(id: id ?? "", index: nil, handler: handler, label: { Text(title) }, named: id != nil)
    }
    private init(id: String, index: Int?, handler: @escaping @MainActor @Sendable () -> Void, label: @escaping @Sendable () -> Text, named: Bool) {
      self.id = id
      self.index = index
      self.handler = handler
      self.label = label
      self.named = named
    }
    // "The system assigns one based on the value of the index."
    func at(_ index: Int) -> Action { Action(id: named ? id : String(index), index: index, handler: handler, label: label, named: named) }
  }
}

// MARK: Events

extension Tips {
  public struct EmptyDonation: Codable, Sendable { public init() {} }

  public struct DonationTimeRange: Hashable, Codable, Sendable {
    let seconds: TimeInterval
    public static var minute: DonationTimeRange { .minutes(1) }
    public static var hour: DonationTimeRange { .hours(1) }
    public static var day: DonationTimeRange { .days(1) }
    public static var week: DonationTimeRange { .weeks(1) }
    public static var month: DonationTimeRange { .days(30) }
    public static func minutes(_ value: Int) -> DonationTimeRange { DonationTimeRange(seconds: Double(value) * 60) }
    public static func hours(_ value: Int) -> DonationTimeRange { .minutes(value * 60) }
    public static func days(_ value: Int) -> DonationTimeRange { .hours(value * 24) }
    public static func weeks(_ value: Int) -> DonationTimeRange { .days(value * 7) }
  }

  public struct DonationLimit: Sendable {
    public let maximumCount: Int
    public let maximumAge: DonationTimeRange?
    public init(maximumCount: Int, maximumAge: DonationTimeRange? = nil) {
      self.maximumCount = maximumCount
      self.maximumAge = maximumAge
    }
  }

  public struct Event<DonationInfo: Codable & Sendable>: Identifiable, Sendable {
    public let id: String
    let limit: DonationLimit?

    @dynamicMemberLookup public struct Donation: Codable, Sendable {
      public let date: Date
      let info: DonationInfo
      public subscript<Value>(dynamicMember keyPath: KeyPath<DonationInfo, Value>) -> Value { info[keyPath: keyPath] }
    }

    public init(id: String) {
      self.id = id
      limit = nil
    }
    public init(id: String, donationLimit: DonationLimit) {
      self.id = id
      limit = donationLimit
    }
    public init(id: String) where DonationInfo == EmptyDonation {
      self.id = id
      limit = nil
    }
    public init(id: String, donationLimit: DonationLimit) where DonationInfo == EmptyDonation {
      self.id = id
      limit = donationLimit
    }

    public var donations: [Donation] {
      TipStore.shared.donations(to: id).compactMap { kept in
        (try? JSONDecoder().decode(DonationInfo.self, from: kept.info)).map { Donation(date: kept.date, info: $0) }
      }
    }
    public func donate() async where DonationInfo == EmptyDonation { give(EmptyDonation()) }
    public func donate(_ donation: DonationInfo) async { give(donation) }
    public func sendDonation(_ completion: (@Sendable () -> Void)? = nil) where DonationInfo == EmptyDonation {
      give(EmptyDonation())
      completion?()
    }
    public func sendDonation(_ donation: DonationInfo, _ completion: (@Sendable () -> Void)? = nil) {
      give(donation)
      completion?()
    }
    public func deleteDonations() async throws { TipStore.shared.forget(event: id) }

    private func give(_ info: DonationInfo) {
      guard let data = try? JSONEncoder().encode(info) else { return }
      TipStore.shared.donate(data, to: id, limit: limit)
    }
  }
}

// https://developer.apple.com/documentation/swift/sequence/donatedwithin(_:)
extension Sequence {
  public func donatedWithin<DonationInfo>(_ timeRange: Tips.DonationTimeRange) -> [Element] where Element == Tips.Event<DonationInfo>.Donation {
    let since = Date().addingTimeInterval(-timeRange.seconds)
    return filter { $0.date >= since }
  }
  public func largestSubset<DonationInfo, Value: Hashable>(groupedBy keyPath: KeyPath<DonationInfo, Value>) -> [Element]
  where Element == Tips.Event<DonationInfo>.Donation {
    Dictionary(grouping: self) { $0.info[keyPath: keyPath] }.values.max { $0.count < $1.count } ?? []
  }
  public func smallestSubset<DonationInfo, Value: Hashable>(groupedBy keyPath: KeyPath<DonationInfo, Value>) -> [Element]
  where Element == Tips.Event<DonationInfo>.Donation {
    Dictionary(grouping: self) { $0.info[keyPath: keyPath] }.values.min { $0.count < $1.count } ?? []
  }
}

// MARK: Parameters and rules
// The macros @Parameter and #Rule write calls of initializers that are not documented. The ones here are a guess (UNDOCUMENTED): a
// published app whose macros wrote others stops at the first with the name of the missing symbol, as with any gap.

extension Tips {
  public struct ParameterOption: Sendable {
    let name: String
    public static var transient: ParameterOption { ParameterOption(name: "transient") }
  }

  public struct Parameter<Value: Codable & Sendable>: Identifiable, Sendable {
    public let id: String
    let initial: Value
    let transient: Bool

    public init(_ parent: Any.Type, _ name: String, _ value: Value, _ options: [ParameterOption] = []) {
      // The name of a private or local type has an address in it, which is another at each launch.
      let type = String(reflecting: parent).replacingOccurrences(of: #"\(unknown context at \$[0-9a-f]+\)\."#, with: "", options: .regularExpression)
      id = "\(type).\(name)"
      initial = value
      transient = options.contains { $0.name == ParameterOption.transient.name }
    }
    public var wrappedValue: Value {
      get { TipStore.shared.value(of: id, transient: transient).flatMap { try? JSONDecoder().decode([Value].self, from: $0).first } ?? initial }
      nonmutating set {
        // In an array: a single value was no JSON document once.
        guard let data = try? JSONEncoder().encode([newValue]) else { return }
        TipStore.shared.set(data, for: id, transient: transient)
      }
    }
  }

  public struct Rule: Sendable {
    let holds: @Sendable () -> Bool

    public enum CompoundOperation: Hashable, Sendable { case conjunction, disjunction }

    public init<Value>(_ parameter: Parameter<Value>, _ condition: @escaping @Sendable (Value) -> Bool) {
      holds = { condition(parameter.wrappedValue) }
    }
    public init<Info>(_ event: Event<Info>, _ condition: @escaping @Sendable (Event<Info>) -> Bool) {
      holds = { condition(event) }
    }
  }
}

// MARK: Builders

extension Tips {
  @resultBuilder public enum RuleBuilder {
    public static func buildExpression(_ rule: Rule) -> [Rule] { [rule] }
    public static func buildBlock(_ parts: [Rule]...) -> [Rule] { parts.flatMap { $0 } }
    public static func buildOptional(_ part: [Rule]?) -> [Rule] { part ?? [] }
    public static func buildEither(first: [Rule]) -> [Rule] { first }
    public static func buildEither(second: [Rule]) -> [Rule] { second }
    public static func buildArray(_ parts: [[Rule]]) -> [Rule] { parts.flatMap { $0 } }
    public static func buildLimitedAvailability(_ part: [Rule]) -> [Rule] { part }
  }

  @resultBuilder public enum OptionsBuilder {
    public static func buildExpression(_ option: any TipOption) -> [any TipOption] { [option] }
    public static func buildBlock(_ parts: [any TipOption]...) -> [any TipOption] { parts.flatMap { $0 } }
    public static func buildOptional(_ part: [any TipOption]?) -> [any TipOption] { part ?? [] }
    public static func buildEither(first: [any TipOption]) -> [any TipOption] { first }
    public static func buildEither(second: [any TipOption]) -> [any TipOption] { second }
    public static func buildArray(_ parts: [[any TipOption]]) -> [any TipOption] { parts.flatMap { $0 } }
    public static func buildLimitedAvailability(_ part: [any TipOption]) -> [any TipOption] { part }
  }

  @resultBuilder public enum ActionBuilder {
    public static func buildExpression(_ action: Action) -> [Action] { [action] }
    public static func buildBlock(_ parts: [Action]...) -> [Action] { parts.flatMap { $0 } }
    public static func buildOptional(_ part: [Action]?) -> [Action] { part ?? [] }
    public static func buildEither(first: [Action]) -> [Action] { first }
    public static func buildEither(second: [Action]) -> [Action] { second }
    public static func buildArray(_ parts: [[Action]]) -> [Action] { parts.flatMap { $0 } }
    public static func buildLimitedAvailability(_ part: [Action]) -> [Action] { part }
  }

  @resultBuilder public enum GroupBuilder {
    public static func buildExpression(_ tip: any Tip) -> [any Tip] { [tip] }
    public static func buildBlock(_ parts: [any Tip]...) -> [any Tip] { parts.flatMap { $0 } }
    public static func buildOptional(_ part: [any Tip]?) -> [any Tip] { part ?? [] }
    public static func buildEither(first: [any Tip]) -> [any Tip] { first }
    public static func buildEither(second: [any Tip]) -> [any Tip] { second }
    public static func buildArray(_ parts: [[any Tip]]) -> [any Tip] { parts.flatMap { $0 } }
    public static func buildLimitedAvailability(_ part: [any Tip]) -> [any Tip] { part }
  }
}
