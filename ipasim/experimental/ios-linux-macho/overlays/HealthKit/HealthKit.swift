// What HealthKit has for Swift alone, from the public documentation: types by their identifiers, predicates of values.
@_exported import HealthKit
import Foundation

// An initializer of a class that answers an object that is there already.
protocol Shared {}
extension Shared {
  init(shared: Self) { self = shared }
}
extension HKObjectType: Shared {}
private func known<T: HKObjectType, R: HKObjectType>(_ type: T?, _ name: String, _ r: R.Type) -> R {
  guard let type = type as? R else { fatalError("HealthKit has no type \(name)") }
  return type
}
extension HKQuantityType {
  public convenience init(_ identifier: HKQuantityTypeIdentifier) {
    self.init(shared: known(HKObjectType.quantityType(forIdentifier: identifier), identifier.rawValue, Self.self))
  }
}
extension HKCategoryType {
  public convenience init(_ identifier: HKCategoryTypeIdentifier) {
    self.init(shared: known(HKObjectType.categoryType(forIdentifier: identifier), identifier.rawValue, Self.self))
  }
}
extension HKCharacteristicType {
  public convenience init(_ identifier: HKCharacteristicTypeIdentifier) {
    self.init(shared: known(HKObjectType.characteristicType(forIdentifier: identifier), identifier.rawValue, Self.self))
  }
}
extension HKCorrelationType {
  public convenience init(_ identifier: HKCorrelationTypeIdentifier) {
    self.init(shared: known(HKObjectType.correlationType(forIdentifier: identifier), identifier.rawValue, Self.self))
  }
}
extension HKClinicalType {
  public convenience init(_ identifier: HKClinicalTypeIdentifier) {
    self.init(shared: known(HKObjectType.clinicalType(forIdentifier: identifier), identifier.rawValue, Self.self))
  }
}
extension HKDocumentType {
  public convenience init(_ identifier: HKDocumentTypeIdentifier) {
    self.init(shared: known(HKObjectType.documentType(forIdentifier: identifier), identifier.rawValue, Self.self))
  }
}
extension HKScoredAssessmentType {
  public convenience init(_ identifier: HKScoredAssessmentTypeIdentifier) {
    self.init(shared: known(HKObjectType.scoredAssessmentType(forIdentifier: identifier), identifier.rawValue, Self.self))
  }
}

extension HKHealthStore {
  public func requestAuthorization(toShare typesToShare: Set<HKSampleType>, read typesToRead: Set<HKObjectType>) async throws {
    try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, any Error>) in
      requestAuthorization(toShare: typesToShare, read: typesToRead) { ok, error in
        if ok { c.resume() } else { c.resume(throwing: error ?? HKError(.errorHealthDataUnavailable)) }
      }
    }
  }
}

public protocol HKCategoryValuePredicateProviding: Hashable, RawRepresentable {}
extension HKCategoryValuePredicateProviding where RawValue == Int {
  public static func predicateForSamples(_ operatorType: NSComparisonPredicate.Operator, value: Self) -> NSPredicate {
    HKQuery.predicateForCategorySamples(with: operatorType, value: value.rawValue)
  }
  public static func predicateForSamples(equalTo values: Set<Self>) -> NSPredicate {
    NSCompoundPredicate(orPredicateWithSubpredicates: values.map { HKQuery.predicateForCategorySamples(with: .equalTo, value: $0.rawValue) })
  }
}
extension HKCategoryValue: HKCategoryValuePredicateProviding {}
extension HKCategoryValueAppetiteChanges: HKCategoryValuePredicateProviding {}
extension HKCategoryValueAppleStandHour: HKCategoryValuePredicateProviding {}
extension HKCategoryValueAppleWalkingSteadinessEvent: HKCategoryValuePredicateProviding {}
extension HKCategoryValueCervicalMucusQuality: HKCategoryValuePredicateProviding {}
extension HKCategoryValueContraceptive: HKCategoryValuePredicateProviding {}
extension HKCategoryValueEnvironmentalAudioExposureEvent: HKCategoryValuePredicateProviding {}
extension HKCategoryValueHeadphoneAudioExposureEvent: HKCategoryValuePredicateProviding {}
extension HKCategoryValueLowCardioFitnessEvent: HKCategoryValuePredicateProviding {}
extension HKCategoryValueMenstrualFlow: HKCategoryValuePredicateProviding {}
extension HKCategoryValueOvulationTestResult: HKCategoryValuePredicateProviding {}
extension HKCategoryValuePregnancyTestResult: HKCategoryValuePredicateProviding {}
extension HKCategoryValuePresence: HKCategoryValuePredicateProviding {}
extension HKCategoryValueProgesteroneTestResult: HKCategoryValuePredicateProviding {}
extension HKCategoryValueSeverity: HKCategoryValuePredicateProviding {}
extension HKCategoryValueSleepAnalysis: HKCategoryValuePredicateProviding {
  public static var allAsleepValues: Set<HKCategoryValueSleepAnalysis> { [.asleepUnspecified, .asleepCore, .asleepDeep, .asleepREM] }
}
extension HKCategoryValueVaginalBleeding: HKCategoryValuePredicateProviding {}
extension HKCategoryValueMenopausalState: HKCategoryValuePredicateProviding {}

// Their limits are not documented, so what makes one of a score is left out: a gap, named by the runner.
extension HKAppleWalkingSteadinessClassification: CaseIterable {
  public static var allCases: [HKAppleWalkingSteadinessClassification] { [.ok, .low, .veryLow] }
}
extension HKAppleSleepingBreathingDisturbancesClassification: CaseIterable {
  public static var allCases: [HKAppleSleepingBreathingDisturbancesClassification] { [.notElevated, .elevated] }
}
