import Combine
import SwiftUI

struct Plant: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var litres: Double
    var isWatered = false
    var place = Place.window

    enum Place: String, CaseIterable, Codable, Identifiable {
        case window = "Window", shelf = "Shelf", balcony = "Balcony"
        var id: Self { self }
    }
}

/// The model of the time before @Observable: an ObservableObject with @Published values, and Combine to look at them.
final class Garden: ObservableObject {
    @Published var plants: [Plant] = [
        Plant(name: "Basil", litres: 0.5), Plant(name: "Fern", litres: 1, place: .shelf), Plant(name: "Tomato", litres: 2, place: .balcony),
    ]
    @Published private(set) var summary = ""
    private var watching = Set<AnyCancellable>()

    init() {
        $plants
            .map { plants in "\(plants.filter(\.isWatered).count) of \(plants.count) watered" }
            .removeDuplicates()
            .assign(to: &$summary)
        NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { [weak self] _ in self?.wentAway += 1 }
            .store(in: &watching)
    }

    private(set) var wentAway = 0

    func add(_ plant: Plant) { plants.append(plant) }
    func waterAll() { for i in plants.indices { plants[i].isWatered = true } }
}

final class Preferences: ObservableObject {
    @AppStorage("showsLitres") var showsLitres = true
    @Published var accent = Color.green
}
