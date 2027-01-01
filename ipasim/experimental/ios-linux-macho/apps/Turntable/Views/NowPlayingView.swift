import SwiftUI

struct NowPlayingView: View {
    @Environment(Player.self) private var player
    let artwork: Namespace.ID
    @Binding var isExpanded: Bool
    @State private var pull: CGFloat = 0
    @State private var showsQueue = false
    @State private var turn = Angle.zero
    @GestureState private var zoom = 1.0

    var body: some View {
        if let album = player.album, let track = player.track {
            VStack(spacing: 20) {
                Capsule().fill(.secondary).frame(width: 40, height: 5).padding(.top, 8)
                if showsQueue {
                    QueueView().transition(.blurReplace)
                } else {
                    Artwork(album: album)
                        .clipShape(.rect(cornerRadius: 16))
                        .matchedGeometryEffect(id: "artwork", in: artwork)
                        .rotationEffect(turn)
                        .scaleEffect(player.isPlaying ? zoom : 0.85 * zoom)
                        .animation(.spring, value: player.isPlaying)
                        .gesture(RotateGesture().onChanged { turn = $0.rotation }.onEnded { _ in withAnimation(.bouncy) { turn = .zero } }
                            .simultaneously(with: MagnifyGesture().updating($zoom) { value, state, _ in state = value.magnification }))
                        .padding(.horizontal, 24)
                        .onTapGesture(count: 2) { withAnimation(.bouncy) { player.volume = 1 } }
                }
                VStack {
                    Text(track.title).font(.title2.bold()).contentTransition(.opacity)
                    Text(album.artist).foregroundStyle(.secondary)
                }
                Scrubber(length: track.length)
                controls
                HStack {
                    Image(systemName: "speaker.fill")
                    Slider(value: Binding { player.volume } set: { player.volume = $0 }) { Text("Volume") }
                    Text(player.volume, format: .percent.precision(.fractionLength(0))).monospacedDigit()
                }
                .font(.caption)
                extras
                Spacer(minLength: 0)
            }
            .padding(.horizontal)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { LinearGradient(colors: [album.colors[1], .black], startPoint: .top, endPoint: .bottom).ignoresSafeArea() }
            .offset(y: pull)
            .gesture(DragGesture()
                .onChanged { pull = max(0, $0.translation.height) }
                .onEnded { value in
                    withAnimation(.spring(duration: 0.35)) {
                        if value.predictedEndTranslation.height > 250 { isExpanded = false } else { pull = 0 }
                    }
                })
        }
    }

    private var controls: some View {
        HStack(spacing: 44) {
            Button("Previous", systemImage: "backward.fill") { player.previous() }
            Button(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause.circle.fill" : "play.circle.fill") { player.toggle() }
                .font(.system(size: 60))
                .contentTransition(.symbolEffect(.replace))
            Button("Next", systemImage: "forward.fill") { withAnimation { player.next() } }
        }
        .labelStyle(.iconOnly)
        .font(.title)
        .buttonStyle(.plain)
    }

    private var extras: some View {
        HStack {
            Button {
                let all = Player.Repeat.allCases
                player.repeats = all[(all.firstIndex(of: player.repeats)! + 1) % all.count]
            } label: {
                switch player.repeats {
                case .off: Label("Repeat Off", systemImage: "repeat")
                case .all: Label("Repeat All", systemImage: "repeat").foregroundStyle(.tint)
                case .one: Label("Repeat One", systemImage: "repeat.1").foregroundStyle(.tint)
                }
            }
            Spacer()
            Menu {
                Button("In 10 Seconds") { player.sleep(after: .seconds(10)) }
                Button("In an Hour") { player.sleep(after: .seconds(3600)) }
                Button("Never") { player.sleep(after: nil) }
            } label: {
                if let date = player.sleepAt { Text(date, style: .timer).monospacedDigit() } else { Label("Sleep Timer", systemImage: "moon") }
            }
            Spacer()
            Toggle("Queue", systemImage: "list.bullet", isOn: $showsQueue.animation()).toggleStyle(.button)
        }
        .labelStyle(.titleOnly)
        .font(.caption)
    }
}

struct Scrubber: View {
    @Environment(Player.self) private var player
    let length: TimeInterval
    @State private var scrubbed: TimeInterval?

    private var shown: TimeInterval { scrubbed ?? min(player.position, length) }

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.2))
                    Capsule().fill(.white).frame(width: proxy.size.width * shown / length)
                }
                .contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { scrubbed = length * min(max($0.location.x / proxy.size.width, 0), 1) }
                    .onEnded { _ in
                        if let scrubbed { player.position = scrubbed }
                        scrubbed = nil
                    })
            }
            .frame(height: scrubbed == nil ? 6 : 12)
            .animation(.snappy, value: scrubbed == nil)
            .accessibilityElement()
            .accessibilityLabel("Position")
            .accessibilityValue(time(shown))
            .accessibilityAdjustableAction { player.position += $0 == .increment ? 10 : -10 }
            HStack {
                Text(time(shown)).accessibilityIdentifier("elapsed")
                Spacer()
                Text("-" + time(length - shown)).accessibilityIdentifier("remaining")
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    private func time(_ seconds: TimeInterval) -> String {
        Duration.seconds(seconds.rounded(.down)).formatted(.time(pattern: .minuteSecond))
    }
}

struct QueueView: View {
    @Environment(Player.self) private var player

    var body: some View {
        List {
            Section("Up Next") {
                ForEach(player.queue.dropFirst(player.index + 1).map { $0 }) { track in Text(track.title) }
                    .onMove(perform: player.moveUpNext)
                    .onDelete(perform: player.removeUpNext)
            }
        }
        .scrollContentBackground(.hidden)
        .environment(\.editMode, .constant(.active))
        .overlay { if player.index + 1 >= player.queue.count { Text("Nothing after this").foregroundStyle(.secondary) } }
    }
}
