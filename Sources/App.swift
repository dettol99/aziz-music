import SwiftUI

@main
struct AzizMusicApp: App {
    @StateObject var player = Player()
    var body: some Scene {
        WindowGroup { ContentView().environmentObject(player) }
    }
}

// خلفية ملوّنة زاهية ضبابية: غلاف الأغنية الحالية مموهًا بقوة فوق تدرجات زاهية
struct GlassBackground: View {
    @EnvironmentObject var player: Player
    var body: some View {
        ZStack {
            LinearGradient(colors: [.pink, .purple, .indigo, .blue, .orange],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle().fill(.yellow.opacity(0.8)).frame(width: 560).blur(radius: 130).offset(x: -280, y: -320)
            Circle().fill(.cyan.opacity(0.8)).frame(width: 560).blur(radius: 130).offset(x: 340, y: 380)
            Circle().fill(.pink.opacity(0.8)).frame(width: 460).blur(radius: 120).offset(x: 260, y: -260)
            if let art = player.current?.artwork, let url = URL(string: art) {
                AsyncImage(url: url) { img in
                    img.resizable().scaledToFill()
                } placeholder: { Color.clear }
                .blur(radius: 90).saturation(2.0).opacity(0.85)
            }
            Color.white.opacity(0.06)
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.8), value: player.current?.trackId)
    }
}

enum Section: String, CaseIterable, Identifiable {
    case home = "الرئيسية", search = "بحث", new = "جديد", radio = "راديو"
    case library = "مكتبتي", playlists = "قوائم التشغيل", artists = "الفنانون", settings = "الإعدادات"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .search: return "magnifyingglass"
        case .new: return "sparkles"
        case .radio: return "dot.radiowaves.left.and.right"
        case .library: return "music.note.list"
        case .playlists: return "list.bullet"
        case .artists: return "person.2.fill"
        case .settings: return "gearshape.fill"
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var player: Player
    @State var section: Section? = .home
    @State var showPlayer = false
    var body: some View {
        ZStack(alignment: .bottom) {
            GlassBackground()
            NavigationSplitView {
                sidebar
                    .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 320)
            } detail: {
                detail
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.clear)
            }
            .navigationSplitViewStyle(.balanced)
            .background(Color.clear)

            YTView()
                .frame(width: player.isFull ? 160 : 1, height: player.isFull ? 90 : 1)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .opacity(player.isFull ? 1 : 0.01)
                .padding(.leading, 292).padding(.bottom, 104)
                .frame(maxWidth: .infinity, alignment: .leading)

            if player.current != nil {
                MiniPlayer { showPlayer = true }
                    .padding(.leading, 292).padding(.trailing, 16).padding(.bottom, 14)
            }
        }
        .sheet(isPresented: $showPlayer) { PlayerView().environmentObject(player) }
        .preferredColorScheme(.dark)
        .tint(.white)
    }

    var sidebar: some View {
        List(selection: $section) {
            SwiftUI.Section {
                ForEach([Section.search, .home, .new, .radio]) { s in
                    Label(s.rawValue, systemImage: s.icon).tag(s)
                }
            }
            SwiftUI.Section("المكتبة") {
                ForEach([Section.library, .playlists, .artists]) { s in
                    Label(s.rawValue, systemImage: s.icon).tag(s)
                }
            }
            SwiftUI.Section {
                Label(Section.settings.rawValue, systemImage: Section.settings.icon).tag(Section.settings)
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .background(.ultraThinMaterial.opacity(0.55))
        .foregroundStyle(.white)
    }

    @ViewBuilder var detail: some View {
        switch section ?? .home {
        case .home: HomeView()
        case .search: SearchView()
        case .new: ShelfPage(title: "جديد", term: "new music 2026")
        case .radio: ShelfPage(title: "راديو", term: "radio hits")
        case .library: LibraryView()
        case .playlists: PlaylistsView()
        case .artists: ArtistsView()
        case .settings: SettingsView()
        }
    }
}

struct MiniPlayer: View {
    @EnvironmentObject var player: Player
    var open: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            artwork(player.current?.artwork, 48, 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(player.current?.trackName ?? "").bold().lineLimit(1)
                Text(player.current?.artistName ?? "").font(.caption).opacity(0.85).lineLimit(1)
            }
            Spacer()
            Button { player.previous() } label: { Image(systemName: "backward.fill") }
            Button { player.toggle() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title2)
            }
            Button { player.next() } label: { Image(systemName: "forward.fill") }
        }
        .foregroundStyle(.white).padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(.white.opacity(0.35), lineWidth: 1))
        .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
        .onTapGesture { open() }
    }
}

func artwork(_ s: String?, _ size: CGFloat, _ radius: CGFloat) -> some View {
    AsyncImage(url: URL(string: s ?? "")) { img in img.resizable().scaledToFill() }
        placeholder: {
            LinearGradient(colors: [.pink, .purple, .blue], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius))
}

struct TrackCard: View {
    @EnvironmentObject var player: Player
    let track: Track
    let list: [Track]
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            artwork(track.artwork, 180, 16)
                .shadow(color: .black.opacity(0.3), radius: 12, y: 6)
            Text(track.trackName).bold().lineLimit(1)
            Text(track.artistName).font(.caption).opacity(0.85).lineLimit(1)
        }
        .foregroundStyle(.white)
        .frame(width: 180, alignment: .leading)
        .padding(10)
        .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(.white.opacity(0.3), lineWidth: 1))
        .onTapGesture { player.play(track, in: list) }
    }
}

struct TrackRow: View {
    @EnvironmentObject var player: Player
    let track: Track
    let list: [Track]
    var body: some View {
        HStack(spacing: 12) {
            artwork(track.artwork, 52, 10)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.trackName).bold().lineLimit(1)
                Text(track.artistName).font(.caption).opacity(0.85).lineLimit(1)
            }
            Spacer()
            Menu {
                Button { player.toggleFavorite(track) } label: {
                    Label(player.isFavorite(track) ? "إزالة من المفضلة" : "المفضلة", systemImage: "heart")
                }
                Menu("إضافة لقائمة") {
                    ForEach(Array(player.playlists.keys), id: \.self) { name in
                        Button(name) { player.addToPlaylist(name, track) }
                    }
                    Button("قائمة جديدة") { player.addToPlaylist("قائمتي", track) }
                }
                ShareLink(item: track.trackName + " - " + track.artistName) {
                    Label("مشاركة", systemImage: "square.and.arrow.up")
                }
            } label: {
                Image(systemName: "ellipsis").foregroundStyle(.white).padding(8)
            }
        }
        .foregroundStyle(.white).padding(10)
        .background(.white.opacity(0.13), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.25), lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture { player.play(track, in: list) }
    }
}

struct Shelf: View {
    let title: String
    let tracks: [Track]
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title2.bold()).foregroundStyle(.white)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 16) {
                    ForEach(tracks) { TrackCard(track: $0, list: tracks) }
                }
                .padding(.vertical, 4)
            }
        }
    }
}

struct HomeView: View {
    @EnvironmentObject var player: Player
    @State var hits: [Track] = []
    @State var arabic: [Track] = []
    @State var fresh: [Track] = []
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                Text("الرئيسية").font(.system(size: 40, weight: .bold)).foregroundStyle(.white)
                if let hero = hits.first {
                    heroBanner(hero)
                }
                Shelf(title: "رائج الآن", tracks: hits)
                Shelf(title: "عربي", tracks: arabic)
                Shelf(title: "جديد لك", tracks: fresh)
            }
            .padding(24)
            .padding(.bottom, 110)
        }
        .scrollContentBackground(.hidden)
        .task {
            if hits.isEmpty { hits = await searchTracks("top hits 2026") }
            if arabic.isEmpty { arabic = await searchTracks("أغاني عربية") }
            if fresh.isEmpty { fresh = await searchTracks("new releases music") }
        }
    }

    func heroBanner(_ t: Track) -> some View {
        ZStack(alignment: .bottomLeading) {
            AsyncImage(url: URL(string: t.artwork ?? "")) { img in img.resizable().scaledToFill() }
                placeholder: { LinearGradient(colors: [.pink, .purple], startPoint: .top, endPoint: .bottom) }
                .frame(maxWidth: .infinity).frame(height: 300)
                .clipped()
            LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 6) {
                Text("مميز اليوم").font(.caption.bold()).padding(.horizontal, 10).padding(.vertical, 5)
                    .background(.ultraThinMaterial, in: Capsule())
                Text(t.trackName).font(.system(size: 34, weight: .bold)).lineLimit(1)
                Text(t.artistName).font(.title3).opacity(0.9)
                Button { player.play(t, in: hits) } label: {
                    Label("تشغيل", systemImage: "play.fill").bold()
                        .padding(.horizontal, 22).padding(.vertical, 11)
                        .background(.white, in: Capsule()).foregroundStyle(.black)
                }
            }
            .foregroundStyle(.white).padding(24)
        }
        .clipShape(RoundedRectangle(cornerRadius: 28))
        .overlay(RoundedRectangle(cornerRadius: 28).stroke(.white.opacity(0.35), lineWidth: 1))
        .shadow(color: .black.opacity(0.3), radius: 20, y: 10)
    }
}

struct ShelfPage: View {
    let title: String
    let term: String
    @State var tracks: [Track] = []
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                Text(title).font(.system(size: 40, weight: .bold)).foregroundStyle(.white)
                Shelf(title: "محطات وأغاني", tracks: tracks)
                LazyVStack(spacing: 10) {
                    ForEach(tracks) { TrackRow(track: $0, list: tracks) }
                }
            }
            .padding(24).padding(.bottom, 110)
        }
        .scrollContentBackground(.hidden)
        .task { if tracks.isEmpty { tracks = await searchTracks(term) } }
    }
}

struct SearchView: View {
    @State var query = ""
    @State var results: [Track] = []
    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                TextField("ابحث عن أغنية أو فنان", text: $query)
                    .onSubmit { Task { results = await searchTracks(query) } }
            }
            .foregroundStyle(.white).padding(14)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.35), lineWidth: 1))
            .padding(.horizontal, 24).padding(.top, 20)
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(results) { TrackRow(track: $0, list: results) }
                }
                .padding(.horizontal, 24).padding(.bottom, 110)
            }
            .scrollContentBackground(.hidden)
        }
    }
}

struct LibraryView: View {
    @EnvironmentObject var player: Player
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                Text("مكتبتي").font(.system(size: 40, weight: .bold)).foregroundStyle(.white)
                Text("المفضلة").font(.title2.bold()).foregroundStyle(.white)
                if player.favorites.isEmpty {
                    Text("ما عندك مفضلة بعد، اضغط ... على أي أغنية وأضفها")
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(16)
                        .background(.white.opacity(0.13), in: RoundedRectangle(cornerRadius: 16))
                }
                ForEach(player.favorites) { TrackRow(track: $0, list: player.favorites) }
            }
            .padding(24).padding(.bottom, 110)
        }
        .scrollContentBackground(.hidden)
    }
}

struct PlaylistsView: View {
    @EnvironmentObject var player: Player
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                Text("قوائم التشغيل").font(.system(size: 40, weight: .bold)).foregroundStyle(.white)
                if player.playlists.isEmpty {
                    Text("ما عندك قوائم بعد، أضف أغنية من قائمة ...")
                        .foregroundStyle(.white.opacity(0.85)).padding(16)
                        .background(.white.opacity(0.13), in: RoundedRectangle(cornerRadius: 16))
                }
                ForEach(Array(player.playlists.keys), id: \.self) { name in
                    Shelf(title: name, tracks: player.playlists[name] ?? [])
                }
            }
            .padding(24).padding(.bottom, 110)
        }
        .scrollContentBackground(.hidden)
    }
}

struct ArtistsView: View {
    @State var tracks: [Track] = []
    var artists: [(String, String?)] {
        var seen = Set<String>(); var out: [(String, String?)] = []
        for t in tracks where !seen.contains(t.artistName) {
            seen.insert(t.artistName); out.append((t.artistName, t.artwork))
        }
        return out
    }
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                Text("الفنانون").font(.system(size: 40, weight: .bold)).foregroundStyle(.white)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 18)], spacing: 18) {
                    ForEach(artists, id: \.0) { a in
                        VStack(spacing: 10) {
                            artwork(a.1, 130, 65)
                            Text(a.0).bold().lineLimit(1)
                        }
                        .foregroundStyle(.white).padding(14)
                        .background(.white.opacity(0.13), in: RoundedRectangle(cornerRadius: 22))
                        .overlay(RoundedRectangle(cornerRadius: 22).stroke(.white.opacity(0.25), lineWidth: 1))
                    }
                }
            }
            .padding(24).padding(.bottom, 110)
        }
        .scrollContentBackground(.hidden)
        .task { if tracks.isEmpty { tracks = await searchTracks("top artists") } }
    }
}

struct SettingsView: View {
    @AppStorage("lyricsSize") var lyricsSize = 36.0
    @AppStorage("quality") var quality = "عالية"
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                Text("الإعدادات").font(.system(size: 40, weight: .bold)).foregroundStyle(.white)
                VStack(alignment: .leading, spacing: 16) {
                    Text("حجم الكلمات: \(Int(lyricsSize))").bold()
                    Slider(value: $lyricsSize, in: 24...48)
                    Text("التشغيل").bold()
                    Picker("التشغيل", selection: $quality) {
                        Text("الكاملة أولًا").tag("عالية")
                        Text("معاينة فقط").tag("معاينة فقط")
                    }
                    .pickerStyle(.segmented)
                }
                .foregroundStyle(.white).padding(20)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 26))
                .overlay(RoundedRectangle(cornerRadius: 26).stroke(.white.opacity(0.35), lineWidth: 1))
            }
            .padding(24).padding(.bottom, 110)
        }
        .scrollContentBackground(.hidden)
    }
}
