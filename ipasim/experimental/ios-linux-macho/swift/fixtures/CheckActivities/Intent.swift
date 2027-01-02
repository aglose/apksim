import AppIntents
import Foundation
import Intents

enum DeliveryStatus: String, AppEnum {
    case sent, received
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Delivery status"
    static var caseDisplayRepresentations: [DeliveryStatus: DisplayRepresentation] = [.sent: "Sent", .received: "Received"]
}

struct TrackDelivery: AppIntent {
    static var title: LocalizedStringResource = "Track delivery"
    @Parameter(title: "Order", default: "first") var order: String
    @Parameter(title: "Status", default: .sent) var status: DeliveryStatus

    func perform() async throws -> some IntentResult {
        .result()
    }
}

struct DeliveryShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: TrackDelivery(), phrases: ["Track my order with \(.applicationName)"],
                    shortTitle: "Track order", systemImageName: "shippingbox")
    }
}

func checkIntent() async throws {
    let intent = TrackDelivery()
    precondition(intent.order == "first" && intent.status == .sent)
    intent.order = "second"
    intent.status = .received
    precondition(intent.order == "second" && intent.status == .received)
    _ = try await intent.perform()
    precondition(DeliveryShortcuts.appShortcuts.count == 1)
    precondition(String(localized: intent.status.localizedStringResource) == "Received")
}

func checkSiri() {
    let item = INSpeakableString(spokenPhrase: "Recent deliveries")
    precondition(item.spokenPhrase == "Recent deliveries")
    let user = INMediaUserContext()
    user.numberOfLibraryItems = 7
    precondition(user.numberOfLibraryItems == 7)
    let intent = INPlayMediaIntent()
    let interaction = INInteraction(intent: intent, response: nil)
    precondition(interaction.intent is INPlayMediaIntent)
    precondition(INPreferences.siriAuthorizationStatus() == .restricted)
    let destination = INMediaDestination.playlist("Favorites")
    precondition(destination.playlistName == "Favorites")
}
