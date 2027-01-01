import Foundation
import Observation

@MainActor @Observable
final class Player {
    enum Repeat: CaseIterable { case off, all, one }

    private(set) var album: Album?
    private(set) var queue: [Track] = []
    private(set) var index = 0
    private(set) var isPlaying = false
    var position: TimeInterval = 0
    var volume = 0.6
    var repeats = Repeat.off
    private(set) var sleepAt: Date?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var sleeper: Task<Void, Never>?

    var track: Track? { queue.indices.contains(index) ? queue[index] : nil }

    func play(_ album: Album, from track: Track? = nil, shuffled: Bool = false) {
        self.album = album
        queue = shuffled ? album.tracks.shuffled() : album.tracks
        index = track.flatMap { queue.firstIndex(of: $0) } ?? 0
        position = 0
        resume()
    }

    func toggle() { isPlaying ? pause() : resume() }

    func resume() {
        guard track != nil else { return }
        isPlaying = true
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick(0.25) }
        }
    }

    func pause() {
        isPlaying = false
        timer?.invalidate()
        timer = nil
    }

    func next(byHand: Bool = true) {
        if repeats == .one, !byHand {
            position = 0
        } else if index + 1 < queue.count {
            index += 1
            position = 0
        } else if repeats == .all {
            index = 0
            position = 0
        } else {
            position = 0
            pause()
        }
    }

    func previous() {
        if position < 3, index > 0 { index -= 1 }
        position = 0
    }

    func enqueue(_ track: Track) { queue.append(track) }

    func moveUpNext(from offsets: IndexSet, to target: Int) {
        var rest = Array(queue[(index + 1)...])
        rest.move(fromOffsets: offsets, toOffset: target)
        queue.replaceSubrange((index + 1)..., with: rest)
    }

    func removeUpNext(at offsets: IndexSet) {
        for i in offsets.sorted(by: >) { queue.remove(at: index + 1 + i) }
    }

    func sleep(after duration: Duration?) {
        sleeper?.cancel()
        sleepAt = duration.map { Date.now.addingTimeInterval(TimeInterval($0.components.seconds)) }
        guard let duration else { return }
        sleeper = Task {
            do {
                try await Task.sleep(for: duration)
                pause()
                sleepAt = nil
            } catch {}
        }
    }

    private func tick(_ seconds: TimeInterval) {
        guard let track else { return }
        position += seconds
        if position >= track.length { next(byHand: false) }
    }
}
