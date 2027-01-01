// A fitness app: it asks for access, draws the day from the Health store as it changes, and keeps water and a workout there.
import HealthKit
import Observation
import SwiftUI

@MainActor @Observable final class Day {
  let store = HKHealthStore()
  var steps = 0.0
  var days: [String] = []
  var pulse = "none"
  var water = 0.0
  var nights = "none"
  var state = "Not connected"
  var checks = ""
  @ObservationIgnored var tasks: [Task<Void, Never>] = []
  @ObservationIgnored var observer: HKObserverQuery?

  let read: Set<HKObjectType> = [HKQuantityType(.stepCount), HKQuantityType(.heartRate), HKQuantityType(.dietaryWater), HKCategoryType(.sleepAnalysis),
                                 HKQuantityType(.activeEnergyBurned), HKQuantityType(.distanceWalkingRunning), HKQuantityType(.bodyMass), HKObjectType.workoutType(),
                                 HKSeriesType.workoutRoute(), HKObjectType.activitySummaryType(), HKCharacteristicType(.biologicalSex), HKCharacteristicType(.dateOfBirth)]
  let share: Set<HKSampleType> = [HKQuantityType(.dietaryWater), HKQuantityType(.activeEnergyBurned), HKQuantityType(.heartRate), HKQuantityType(.distanceWalkingRunning),
                                  HKQuantityType(.bodyMass), HKQuantityType(.bloodPressureSystolic), HKQuantityType(.bloodPressureDiastolic), HKObjectType.workoutType(),
                                  HKSeriesType.workoutRoute()]

  func connect() async {
    do {
      precondition(HKHealthStore.isHealthDataAvailable())
      if store.authorizationStatus(for: HKQuantityType(.dietaryWater)) == .notDetermined {
        do {
          _ = try await HKSampleQueryDescriptor(predicates: [.quantitySample(type: HKQuantityType(.stepCount))], sortDescriptors: []).result(for: store)
          fatalError("read before anybody asked")
        } catch let e as HKError { precondition(e.code == .errorAuthorizationNotDetermined) }
      }
      try await store.requestAuthorization(toShare: share, read: read)
      let status = try await store.statusForAuthorizationRequest(toShare: share, read: read)
      precondition(status == .unnecessary)
      state = store.authorizationStatus(for: HKQuantityType(.dietaryWater)) == .sharingAuthorized ? "Connected" : "Water not allowed"
      watch()
    } catch { state = "Failed: \(error.localizedDescription)" }
  }

  func watch() {
    guard tasks.isEmpty else { return }
    let store = store, today = Calendar.current.startOfDay(for: .now)
    let now = HKQuery.predicateForSamples(withStart: today, end: nil, options: .strictStartDate)
    tasks.append(Task {
      let q = HKStatisticsCollectionQueryDescriptor(predicate: .quantitySample(type: HKQuantityType(.stepCount)), options: .cumulativeSum,
                                                    anchorDate: today, intervalComponents: DateComponents(day: 1))
      do {
        for try await r in q.results(for: store) {
          steps = r.statisticsCollection.statistics(for: today)?.sumQuantity()?.doubleValue(for: .count()) ?? 0
          var list: [String] = []
          r.statisticsCollection.enumerateStatistics(from: Calendar.current.date(byAdding: .day, value: -2, to: today)!, to: today) { s, _ in
            list.append("\(Int(s.sumQuantity()?.doubleValue(for: .count()) ?? 0))")
          }
          days = list
        }
      } catch { state = "Steps: \(error)" }
    })
    tasks.append(Task {
      let q = HKAnchoredObjectQueryDescriptor(predicates: [.quantitySample(type: HKQuantityType(.dietaryWater), predicate: now)], anchor: nil)
      var all: [UUID: Double] = [:]
      do {
        for try await r in q.results(for: store) {
          for s in r.addedSamples { all[s.uuid] = s.quantity.doubleValue(for: .literUnit(with: .milli)) }
          for d in r.deletedObjects { all[d.uuid] = nil }
          water = all.values.reduce(0, +)
        }
      } catch { state = "Water: \(error)" }
    })
    // The oldest way: an observer, and a query for the newest sample each time.
    observer = HKObserverQuery(sampleType: HKQuantityType(.heartRate), predicate: nil) { [weak self] _, done, error in
      let newest = HKSampleQuery(sampleType: HKQuantityType(.heartRate), predicate: nil, limit: 1,
                                 sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)]) { _, found, _ in
        let text = (found?.first as? HKQuantitySample).map { "\(Int($0.quantity.doubleValue(for: .count().unitDivided(by: .minute())))) from \($0.sourceRevision.source.name)" }
        Task { @MainActor in self?.pulse = text ?? "none" }
        done()
      }
      self?.store.execute(newest)
    }
    store.execute(observer!)
    tasks.append(Task {
      let asleep = HKCategoryValueSleepAnalysis.predicateForSamples(equalTo: HKCategoryValueSleepAnalysis.allAsleepValues)
      let q = HKSampleQueryDescriptor(predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: asleep)], sortDescriptors: [SortDescriptor(\.startDate)])
      let hours = (try? await q.result(for: store))?.map { $0.endDate.timeIntervalSince($0.startDate) / 3600 } ?? []
      nights = hours.isEmpty ? "none" : hours.map { String(format: "%.1f h", $0) }.joined(separator: ", ")
    })
  }

  func drink() async {
    let glass = HKQuantitySample(type: HKQuantityType(.dietaryWater), quantity: HKQuantity(unit: .literUnit(with: .milli), doubleValue: 250), start: .now, end: .now,
                                 metadata: [HKMetadataKeyWasUserEntered: true])
    do { try await store.save(glass) } catch { state = "Not saved: \((error as? HKError)?.code == .errorAuthorizationDenied ? "denied" : "\(error)")" }
  }
  func undo() async {
    let mine = HKQuery.predicateForObjects(from: .default())
    let last = try? await HKSampleQueryDescriptor(predicates: [.quantitySample(type: HKQuantityType(.dietaryWater), predicate: mine)],
                                                  sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)], limit: 1).result(for: store).first
    if let last { try? await store.delete(last) }
  }
}

struct DayView: View {
  @State var day = Day()
  @State var run = Run()
  var body: some View {
    NavigationStack {
      List {
        Section("Access") {
          Text(day.state)
          Button("Connect Health") { Task { await day.connect() } }
        }
        Section("Today") {
          LabeledContent("Steps", value: "\(Int(day.steps))")
          LabeledContent("Three days", value: day.days.joined(separator: " "))
          LabeledContent("Heart rate", value: day.pulse)
          LabeledContent("Asleep", value: day.nights)
          LabeledContent("Water", value: "\(Int(day.water)) ml")
          Button("Drink a glass") { Task { await day.drink() } }
          Button("Undo glass") { Task { await day.undo() } }
        }
        Section("Workout") {
          Text(run.state)
          Text(run.live)
          Button("Run") { Task { await run.start(day.store) } }
          Button("Pause") { run.pause() }
          Button("Go on") { run.resume() }
          Button("Finish") { Task { await run.finish() } }
        }
        Section("Checks") {
          Text(day.checks)
          Button("Check values") { Task { day.checks = await checkAll(day.store) } }
        }
      }
      .navigationTitle("Fitness")
    }
  }
}

@main struct FitnessApp: App {
  var body: some Scene { WindowGroup { DayView() } }
}
