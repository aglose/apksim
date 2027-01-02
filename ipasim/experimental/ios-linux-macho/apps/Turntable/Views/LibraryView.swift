import SwiftUI

struct LibraryView: View {
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                Text("Recently Added").font(.title2.bold()).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal)
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 14) {
                        ForEach(Album.all) { album in
                            NavigationLink(value: album) {
                                VStack(alignment: .leading) {
                                    Artwork(album: album).clipShape(.rect(cornerRadius: 10)).frame(width: 220)
                                    Text(album.title).font(.headline)
                                    Text(album.artist).font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                            .scrollTransition(axis: .horizontal) { view, phase in
                                view.scaleEffect(phase.isIdentity ? 1 : 0.88).opacity(phase.isIdentity ? 1 : 0.6)
                            }
                        }
                    }
                    .scrollTargetLayout()
                }
                .contentMargins(.horizontal, 16, for: .scrollContent)
                .scrollTargetBehavior(.viewAligned)
                .scrollIndicators(.hidden)
                .frame(height: 290)
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                    GridRow { Text("Album"); Text("Tracks").gridColumnAlignment(.trailing); Text("Length").gridColumnAlignment(.trailing) }
                        .font(.caption).foregroundStyle(.secondary)
                    Divider().gridCellUnsizedAxes(.horizontal)
                    ForEach(Album.all) { album in
                        GridRow {
                            Text(album.title)
                            Text(album.tracks.count, format: .number)
                            Text(album.length, format: .time(pattern: .minuteSecond))
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("Library")
            .navigationDestination(for: Album.self) { AlbumView(album: $0) }
        }
    }
}

struct AlbumView: View {
    @Environment(Player.self) private var player
    let album: Album

    var body: some View {
        List {
            VStack(spacing: 12) {
                Artwork(album: album).clipShape(.rect(cornerRadius: 12)).frame(width: 180)
                Text(album.title).font(.title.bold())
                Text(album.artist).foregroundStyle(.secondary)
                HStack {
                    Button { player.play(album) } label: { Label("Play", systemImage: "play.fill").frame(maxWidth: .infinity) }
                        .accessibilityLabel("Play \(album.title)")
                    Button { player.play(album, shuffled: true) } label: { Label("Shuffle", systemImage: "shuffle").frame(maxWidth: .infinity) }
                }
                .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity)
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            ForEach(Array(album.tracks.enumerated()), id: \.element.id) { offset, track in
                Button { player.play(album, from: track) } label: { row(offset + 1, track) }
                    .swipeActions { Button("Add to Queue", systemImage: "text.append") { player.enqueue(track) }.tint(.orange) }
            }
        }
        .listStyle(.plain)
        .navigationTitle(album.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ number: Int, _ track: Track) -> some View {
        HStack {
            Group {
                if player.track == track {
                    Image(systemName: "speaker.wave.2.fill").symbolEffect(.variableColor, isActive: player.isPlaying).accessibilityLabel("Playing")
                } else {
                    Text(number, format: .number).foregroundStyle(.secondary)
                }
            }
            .frame(width: 28)
            Text(track.title).foregroundStyle(.primary)
            Spacer()
            Text(Duration.seconds(track.length), format: .time(pattern: track.length >= 3600 ? .hourMinuteSecond : .minuteSecond))
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }
}

struct TrackSearchView: View {
    @Environment(Player.self) private var player
    @State private var query = ""
    @State private var results: [(album: Album, track: Track)] = []

    var body: some View {
        NavigationStack {
            List(results, id: \.track.id) { result in
                Button { player.play(result.album, from: result.track) } label: {
                    LabeledContent(result.track.title, value: result.album.title)
                }
            }
            .overlay { if results.isEmpty { ContentUnavailableView.search } }
            .navigationTitle("Search")
            .searchable(text: $query, prompt: "Tracks and Artists")
            .task(id: query) {
                do {
                    try await Task.sleep(for: .milliseconds(250))  // until the typing pauses
                    results = Album.all.flatMap { album in album.tracks.map { (album, $0) } }.filter {
                        query.isEmpty || $0.1.title.localizedCaseInsensitiveContains(query) || $0.0.artist.localizedCaseInsensitiveContains(query)
                    }
                } catch {}
            }
        }
    }
}
