import ActivityKit
import Foundation
import WidgetKit

struct Delivery: ActivityAttributes {
    struct ContentState: Codable, Hashable { var steps: Int }
    var title: String
}

struct Entry: TimelineEntry { var date: Date }

@main
struct CheckActivities {
    static func main() async throws {
        try await checkIntent()
        checkSiri()
        let date = Date(timeIntervalSince1970: 123)
        let timeline = Timeline(entries: [Entry(date: date)], policy: .after(date))
        precondition(timeline.entries.first?.date == date)
        precondition(timeline.entries.first?.relevance == nil)
        let content = ActivityContent(state: Delivery.ContentState(steps: 7), staleDate: date)
        precondition(content.state.steps == 7 && content.staleDate == date)
        precondition(!ActivityAuthorizationInfo().areActivitiesEnabled)
        precondition(Activity<Delivery>.activities.isEmpty)
        do {
            _ = try Activity.request(attributes: Delivery(title: "Order"), content: content, pushType: nil)
            fatalError("started a Live Activity")
        } catch ActivityAuthorizationError.unsupported {
        } catch { fatalError("unexpected Live Activity error: \(error)") }
        WidgetCenter.shared.reloadAllTimelines()
        WidgetCenter.shared.reloadTimelines(ofKind: "Delivery")
        print("Activities and widgets passed")
    }
}
