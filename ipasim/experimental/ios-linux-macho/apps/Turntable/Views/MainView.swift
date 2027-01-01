import SwiftUI

struct MainView: View {
    enum Tab { case library, search }

    @Environment(Player.self) private var player
    @Namespace private var artwork
    @State private var tab = Tab.library
    @State private var isExpanded = false

    var body: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $tab) {
                LibraryView()
                    .safeAreaInset(edge: .bottom) { if player.track != nil { Color.clear.frame(height: 64) } }
                    .tabItem { Label("Library", systemImage: "square.stack") }
                    .tag(Tab.library)
                TrackSearchView()
                    .safeAreaInset(edge: .bottom) { if player.track != nil { Color.clear.frame(height: 64) } }
                    .tabItem { Label("Search", systemImage: "magnifyingglass") }
                    .tag(Tab.search)
            }
            if player.track != nil {
                if isExpanded {
                    NowPlayingView(artwork: artwork, isExpanded: $isExpanded)
                        .transition(.sheetLike)
                        .zIndex(1)
                } else {
                    MiniPlayer(artwork: artwork) { withAnimation(.spring(duration: 0.4, bounce: 0.15)) { isExpanded = true } }
                        .padding(.horizontal, 8)
                        .padding(.bottom, 56)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
        .animation(.snappy, value: player.track == nil)
    }
}

struct SheetLikeTransition: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View {
        GeometryReader { proxy in
            content
                .offset(y: phase.isIdentity ? 0 : proxy.size.height)
                .opacity(phase == .didDisappear ? 0.6 : 1)
        }
    }
}

extension Transition where Self == SheetLikeTransition {
    static var sheetLike: Self { SheetLikeTransition() }
}

struct Artwork: View {
    let album: Album

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack {
                LinearGradient(colors: album.colors, startPoint: .topLeading, endPoint: .bottomTrailing)
                ForEach(1..<5) { ring in
                    Circle().stroke(.white.opacity(0.25), lineWidth: side / 80).padding(side * 0.09 * CGFloat(ring))
                }
                Circle().fill(.white.opacity(0.8)).frame(width: side * 0.08)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel("Cover of \(album.title)")
        .accessibilityAddTraits(.isImage)
    }
}

struct MiniPlayer: View {
    @Environment(Player.self) private var player
    let artwork: Namespace.ID
    let expand: () -> Void
    @GestureState private var drag = CGSize.zero

    var body: some View {
        if let album = player.album, let track = player.track {
            HStack(spacing: 12) {
                Artwork(album: album)
                    .clipShape(.rect(cornerRadius: 6))
                    .matchedGeometryEffect(id: "artwork", in: artwork)
                    .frame(width: 44, height: 44)
                VStack(alignment: .leading) {
                    Text(track.title).font(.subheadline.bold()).id(track.id).transition(.push(from: .trailing))
                    Text(album.artist).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause.fill" : "play.fill") { player.toggle() }
                    .labelStyle(.iconOnly)
                Button("Next", systemImage: "forward.fill") { withAnimation { player.next() } }.labelStyle(.iconOnly)
            }
            .padding(8)
            .background(.ultraThinMaterial, in: .rect(cornerRadius: 14))
            .overlay(alignment: .bottom) {
                ProgressView(value: min(player.position, track.length), total: track.length).padding(.horizontal, 12).accessibilityHidden(true)
            }
            .offset(y: min(0, drag.height / 4))
            .contentShape(.rect)
            .onTapGesture(perform: expand)
            .gesture(DragGesture(minimumDistance: 12)
                .updating($drag) { value, state, _ in state = value.translation }
                .onEnded { if $0.translation.height < -40 { expand() } else if $0.translation.width < -60 { withAnimation { player.next() } } })
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Mini Player")
        }
    }
}
