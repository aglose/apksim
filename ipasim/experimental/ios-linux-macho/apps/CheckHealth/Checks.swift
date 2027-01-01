// Values: units, quantities, statistics over days, correlations, series, archives, and what the store refuses.
import HealthKit

struct CheckFailure: Error, CustomStringConvertible {
  let description: String
}

func check(_ ok: Bool, _ msg: String = "", _ line: UInt = #line) throws {
  if !ok { throw CheckFailure(description: msg.isEmpty ? "line \(line)" : "line \(line): \(msg)") }
}

func same(_ a: Double, _ b: Double, _ line: UInt = #line) throws {
  try check(abs(a - b) <= 1e-9 * max(1, abs(b)), "\(a), not \(b)", line)
}

func checkAll(_ store: HKHealthStore) async -> String {
  do {
    // Units
    let q = HKQuantity(unit: .pound(), doubleValue: 150)
    try same(q.doubleValue(for: .gramUnit(with: .kilo)), 68.0388555)
    try same(HKQuantity(unit: .degreeFahrenheit(), doubleValue: 212).doubleValue(for: .degreeCelsius()), 100)
    try same(HKQuantity(unit: .mile(), doubleValue: 1).doubleValue(for: .meter()), 1609.344)
    try same(HKQuantity(unit: .hour(), doubleValue: 2).doubleValue(for: .minute()), 120)
    try same(HKQuantity(unit: .percent(), doubleValue: 0.5).doubleValue(for: .count()), 0.5)
    try same(HKQuantity(unit: HKUnit(from: "km/hr"), doubleValue: 36).doubleValue(for: HKUnit(from: "m/s")), 10)
    let sugar = HKUnit.moleUnit(with: .milli, molarMass: HKUnitMolarMassBloodGlucose).unitDivided(by: .liter())
    try same(HKQuantity(unit: sugar, doubleValue: 1).doubleValue(for: HKUnit(from: "mg/dL")), 18.015588)
    try check(HKUnit(from: "count/min") == HKUnit.count().unitDivided(by: .minute()) && HKUnit(from: "count/min").unitString == "count/min")
    try check(HKUnit(from: "ml/(kg*min)").reciprocal().reciprocal() == HKUnit(from: "ml/(kg*min)"))
    try check(q.is(compatibleWith: .stone()) && !q.is(compatibleWith: .meter()))
    try check(q.compare(HKQuantity(unit: .gramUnit(with: .kilo), doubleValue: 70)) == .orderedAscending)
    try check(HKUnit(from: EnergyFormatter.Unit.kilocalorie) == .kilocalorie())
    let mass = HKQuantityType(.bodyMass)
    try check(mass.aggregationStyle == .discreteArithmetic && HKQuantityType(.stepCount).aggregationStyle == .cumulative && mass.is(compatibleWith: .pound()))
    try check(HKObjectType.quantityType(forIdentifier: .bodyMass) == mass && mass.identifier == "HKQuantityTypeIdentifierBodyMass")

    // Statistics by day: a sample across midnight is shared out by time.
    let midnight = Calendar.current.startOfDay(for: .now) - 10 * 86400, energy = HKQuantityType(.activeEnergyBurned)
    func burn(_ kcal: Double, _ from: Double, _ to: Double) -> HKQuantitySample {
      HKQuantitySample(type: energy, quantity: HKQuantity(unit: .kilocalorie(), doubleValue: kcal), start: midnight + from, end: midnight + to)
    }
    let burnt = [burn(100, -3600, 3600), burn(30, 7200, 7300), burn(50, 90000, 90100)]
    try await store.save(burnt)
    let window = HKQuery.predicateForSamples(withStart: midnight - 7200, end: midnight + 2 * 86400)
    let days = try await HKStatisticsCollectionQueryDescriptor(predicate: .quantitySample(type: energy, predicate: window), options: .cumulativeSum,
                                                               anchorDate: midnight, intervalComponents: DateComponents(day: 1)).result(for: store)
    let sums = days.statistics().map { $0.sumQuantity()!.doubleValue(for: .kilocalorie()) }
    try check(sums.count == 3, "\(sums)")
    try same(sums[0], 50); try same(sums[1], 80); try same(sums[2], 50)

    let weights = [70.0, 72, 71].enumerated().map { i, kg in
      HKQuantitySample(type: mass, quantity: HKQuantity(unit: .gramUnit(with: .kilo), doubleValue: kg), start: midnight + Double(i), end: midnight + Double(i))
    }
    try await store.save(weights)
    let s = try await HKStatisticsQueryDescriptor(predicate: .quantitySample(type: mass), options: [.discreteAverage, .discreteMin, .discreteMax, .mostRecent]).result(for: store)
    guard let s else { throw CheckFailure(description: "no mass stats") }
    let kilo = HKUnit.gramUnit(with: .kilo)
    try same(s.averageQuantity()!.doubleValue(for: kilo), 71); try same(s.minimumQuantity()!.doubleValue(for: kilo), 70)
    try same(s.maximumQuantity()!.doubleValue(for: kilo), 72); try same(s.mostRecentQuantity()!.doubleValue(for: kilo), 71)
    try check(s.sumQuantity() == nil)
    let nothing = HKQuery.predicateForSamples(withStart: .distantPast, end: Date(timeIntervalSince1970: 86400))
    let none = try await HKStatisticsQueryDescriptor(predicate: .quantitySample(type: mass, predicate: nothing), options: .mostRecent).result(for: store)
    try check(none == nil)
    let heavy = HKQuery.predicateForQuantitySamples(with: .greaterThan, quantity: HKQuantity(unit: kilo, doubleValue: 70.5))
    let two = try await HKSampleQueryDescriptor(predicates: [.quantitySample(type: mass, predicate: heavy)], sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)]).result(for: store)
    try check(two.map { $0.quantity.doubleValue(for: kilo) } == [71, 72], "\(two)")
    try await store.delete(weights)

    // A correlation, and its parts.
    func pressure(_ id: HKQuantityTypeIdentifier, _ v: Double) -> HKQuantitySample {
      HKQuantitySample(type: HKQuantityType(id), quantity: HKQuantity(unit: .millimeterOfMercury(), doubleValue: v), start: midnight, end: midnight)
    }
    let both = HKCorrelation(type: HKCorrelationType(.bloodPressure), start: midnight, end: midnight,
                             objects: [pressure(.bloodPressureSystolic, 120), pressure(.bloodPressureDiastolic, 80)])
    try await store.save(both)
    try check(both.objects(for: HKQuantityType(.bloodPressureSystolic)).count == 1)

    // An anchored query again after a deletion.
    let first = try await HKAnchoredObjectQueryDescriptor(predicates: [.quantitySample(type: energy, predicate: window)], anchor: nil).result(for: store)
    try check(first.addedSamples.count == 3 && first.deletedObjects.isEmpty)
    let data = try NSKeyedArchiver.archivedData(withRootObject: first.newAnchor, requiringSecureCoding: true)
    let anchor = try NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: data)
    try await store.delete(burnt[2])
    let second = try await HKAnchoredObjectQueryDescriptor(predicates: [.quantitySample(type: energy, predicate: window)], anchor: anchor).result(for: store)
    try check(second.addedSamples.isEmpty && second.deletedObjects.map(\.uuid) == [burnt[2].uuid], "\(second)")
    let (_, count) = try await store.deleteObjects(of: energy, predicate: window) as (Bool, Int)
    try check(count == 2, "\(count)")

    // A series
    let series = HKQuantitySeriesSampleBuilder(healthStore: store, quantityType: HKQuantityType(.heartRate), startDate: midnight, device: .local())
    let beat = HKUnit(from: "count/min")
    for i in 0..<4 { try series.insert(HKQuantity(unit: beat, doubleValue: 60 + Double(i) * 10), at: midnight + Double(i) * 5) }
    do { try series.insert(HKQuantity(unit: beat, doubleValue: 1), at: midnight - 1); throw CheckFailure(description: "before its start") } catch let e as HKError { try check(e.code == .errorInvalidArgument) }
    let made = try await series.finishSeries(metadata: nil)
    try check(made.count == 1 && (made[0] as? HKDiscreteQuantitySample)?.averageQuantity.doubleValue(for: beat) == 75 && made[0].count == 4)
    var values: [Double] = []
    for try await r in HKQuantitySeriesSampleQueryDescriptor(predicate: .quantitySample(type: HKQuantityType(.heartRate), predicate: HKQuery.predicateForObject(with: made[0].uuid))).results(for: store) {
      values.append(r.quantity.doubleValue(for: beat))
    }
    try check(values == [60, 70, 80, 90], "\(values)")
    try await store.delete(made[0])

    // The user's own, and a type nobody has asked for.
    let sex = try store.biologicalSex().biologicalSex, born = try store.dateOfBirthComponents().year
    try check(sex == .female && born == 1990)
    do { _ = try store.bloodType(); throw CheckFailure(description: "not asked for") } catch let e as HKError { try check(e.code == .errorAuthorizationNotDetermined) }
    do {
      try await store.save(HKQuantitySample(type: HKQuantityType(.height), quantity: HKQuantity(unit: .meter(), doubleValue: 1.8), start: .now, end: .now))
      throw CheckFailure(description: "saved without a right")
    } catch let e as HKError { try check(e.code == .errorAuthorizationNotDetermined) }
    let sources = try await HKSourceQueryDescriptor(predicate: .quantitySample(type: HKQuantityType(.stepCount))).result(for: store)
    try check(sources.map(\.name) == ["Health"], "\(sources)")
  } catch { return "Failed: \(error)" }
  return "All values right"
}
