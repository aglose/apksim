import SwiftUI

struct Track: Identifiable, Hashable {
    let id: Int
    let title: String
    let length: TimeInterval
}

struct Album: Identifiable, Hashable {
    let id: String
    let title: String
    let artist: String
    let hue: Double
    let tracks: [Track]

    var colors: [Color] { [Color(hue: hue, saturation: 0.7, brightness: 0.9), Color(hue: hue + 0.12, saturation: 0.9, brightness: 0.4)] }
    var length: Duration { .seconds(tracks.map(\.length).reduce(0, +)) }

    static let all = [
        Album(id: "tide", title: "Low Tide", artist: "The Pilots", hue: 0.55, tracks: [
            Track(id: 1, title: "Harbour", length: 4), Track(id: 2, title: "Buoy", length: 185), Track(id: 3, title: "Salt", length: 242)]),
        Album(id: "attic", title: "Attic Songs", artist: "Mara Lind", hue: 0.08, tracks: [
            Track(id: 4, title: "Dust", length: 201), Track(id: 5, title: "Ladder", length: 167)]),
        Album(id: "signal", title: "Signal", artist: "Ohm", hue: 0.8, tracks: [
            Track(id: 6, title: "Carrier", length: 330), Track(id: 7, title: "Noise Floor", length: 95), Track(id: 8, title: "Handshake", length: 3725)]),
        Album(id: "meadow", title: "Meadow", artist: "Mara Lind", hue: 0.3, tracks: [Track(id: 9, title: "Clover", length: 150)]),
    ]
}
