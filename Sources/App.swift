import SwiftUI
import UIKit

@main
struct AzizMusicApp: App {
    @StateObject var player = Player()
    var body: some Scene {
        WindowGroup {
            if ProcessInfo.processInfo.arguments.contains("-demoLandscape") {
                // لقطات المحاكي بالعرض: تخطيط آيباد أفقي كامل مصغّر ليناسب
                // شاشة المحاكي العمودية (المحاكي لا يدور بـsimctl)
                GeometryReader { geo in
                    let scale = min(geo.size.width / 1366, geo.size.height / 1024)
                    ContentView().environmentObject(player)
                        .frame(width: 1366, height: 1024)
                        .scaleEffect(scale)
                        .frame(width: geo.size.width, height: geo.size.height)
                }
                .background(Color.black.ignoresSafeArea())
            } else {
                ContentView().environmentObject(player)
            }
        }
    }
}

// صورة مخزنة مؤقتًا حتى لا ترمش عند إعادة الرسم
final class ImageCache {
    static let shared = NSCache<NSString, UIImage>()
}
struct CachedImage: View {
    let url: String?
    @State private var image: UIImage?
    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                LinearGradient(colors: [.pink, .purple, .blue], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
        .task(id: url) {
            guard let url, let u = URL(string: url) else { return }
            if let hit = ImageCache.shared.object(forKey: url as NSString) { image = hit; return }
            if let (data, _) = try? await URLSession.shared.data(from: u), let img = UIImage(data: data) {
                ImageCache.shared.setObject(img, forKey: url as NSString)
                image = img
            }
        }
    }
}

struct GlassBackground: View {
    @EnvironmentObject var player: Player
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.85, green: 0.2, blue: 0.55),
                                    Color(red: 0.45, green: 0.2, blue: 0.85),
                                    Color(red: 0.1, green: 0.35, blue: 0.9),
                                    Color(red: 0.95, green: 0.45, blue: 0.15)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle().fill(.yellow.opacity(0.75)).frame(width: 560).blur(radius: 130).offset(x: -320, y: -340)
            Circle().fill(.cyan.opacity(0.75)).frame(width: 560).blur(radius: 130).offset(x: 380, y: 400)
            Circle().fill(.pink.opacity(0.8)).frame(width: 480).blur(radius: 120).offset(x: 300, y: -280)
            if let art = player.heroArtwork {
                CachedImage(url: art).frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped().blur(radius: 90).saturation(2.0).opacity(0.75)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .ignoresSafeArea()
    }
}

enum AppSection: String, CaseIterable, Identifiable {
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
    @State var section: AppSection = .home
    @State var showPlayer = false
    var body: some View {
        GeometryReader { geo in
            ZStack {
                GlassBackground()
                // الرئيسية تنكمش وتُعتّم خلف المشغّل، وحركة واحدة متناسقة فتحًا وإغلاقًا
                Group {
                    HStack(spacing: 0) {
                        sidebar.frame(width: 262, height: geo.size.height)
                        detail.frame(width: geo.size.width - 262, height: geo.size.height)
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                }
                .scaleEffect(showPlayer ? 0.96 : 1)
                .overlay(Color.black.opacity(showPlayer ? 0.35 : 0).ignoresSafeArea())
                .animation(.spring(response: 0.55, dampingFraction: 0.88), value: showPlayer)
                if showPlayer {
                    PlayerView(clock: player.clock) {
                        withAnimation(.spring(response: 0.55, dampingFraction: 0.88)) { showPlayer = false }
                    }
                    .environmentObject(player)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .transition(.move(edge: .bottom))
                    .zIndex(1)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .overlay(alignment: .bottom) {
            if player.current != nil, !showPlayer {
                HStack(spacing: 0) {
                    Spacer().frame(width: 262)
                    MiniPlayer { withAnimation(.spring(response: 0.55, dampingFraction: 0.88)) { showPlayer = true } }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 10)
                }
            }
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .preferredColorScheme(.dark)
        .tint(.white)
        .environment(\.layoutDirection, .leftToRight)
        .onReceive(NotificationCenter.default.publisher(for: .openPlayer)) { _ in
            withAnimation(.spring(response: 0.55, dampingFraction: 0.86)) { showPlayer = true }
        }
        .task {
            let args = ProcessInfo.processInfo.arguments
            if args.contains(where: { $0.hasPrefix("-demo") }) {
                if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene {
                    scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscape))
                }
            }
            if args.contains("-demoPlayer") || args.contains("-demoLight")
                || args.contains("-demoDark") || args.contains("-demoAdele") {
                let term = args.contains("-demoLight") ? "Olivia Rodrigo stupid song"
                         : args.contains("-demoDark") ? "Adele Skyfall"
                         : args.contains("-demoAdele") ? "Adele Someone Like You"
                         : "Dua Lipa New Rules"
                let tracks = await searchTracks(term)
                if let first = tracks.first {
                    player.play(first, in: tracks)
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    withAnimation(.spring(response: 0.55, dampingFraction: 0.88)) { showPlayer = true }
                }
            }
            if args.contains("-demoHome") {
                let tracks = await searchTracks("Dua Lipa New Rules")
                if let first = tracks.first { player.play(first, in: tracks) }
            }
        }
    }

    var sidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: "music.note").font(.title2.bold())
                    .padding(10).background(.white.opacity(0.22), in: RoundedRectangle(cornerRadius: 12))
                Text("موسيقى عزيز").font(.title3.bold())
            }
            .padding(.bottom, 18)
            ForEach([AppSection.search, .home, .new, .radio]) { s in sideRow(s) }
            Text("المكتبة").font(.caption.bold()).opacity(0.75)
                .padding(.top, 18).padding(.bottom, 4)
            ForEach([AppSection.library, .playlists, .artists]) { s in sideRow(s) }
            Spacer()
            sideRow(.settings)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 18).padding(.top, 54).padding(.bottom, 90)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.white.opacity(0.10))
        .overlay(alignment: .trailing) { Rectangle().fill(.white.opacity(0.25)).frame(width: 1) }
    }

    func sideRow(_ s: AppSection) -> some View {
        Button { section = s } label: {
            HStack(spacing: 12) {
                Image(systemName: s.icon).frame(width: 24)
                Text(s.rawValue).font(.body.weight(section == s ? .bold : .regular))
                Spacer()
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(section == s ? .white.opacity(0.28) : .clear, in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder var detail: some View {
        switch section {
        case .home: HomeView()
        case .search: SearchView()
        case .new: ShelfPage(title: "جديد", term: "new music 2026")
        case .radio: ShelfPage(title: "راديو", term: "pop radio hits")
        case .library: LibraryView()
        case .playlists: PlaylistsView()
        case .artists: ArtistsView()
        case .settings: SettingsView()
        }
    }
}

extension Notification.Name { static let openPlayer = Notification.Name("openPlayer") }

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
            if player.loadingFull {
                ProgressView().tint(.white).frame(width: 28)
            } else {
                Button { player.toggle() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title2)
                }
            }
            Button { player.next() } label: { Image(systemName: "forward.fill") }
            Button { open() } label: { Image(systemName: "chevron.up").font(.caption.bold()) }
        }
        .foregroundStyle(.white).padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(.white.opacity(0.35), lineWidth: 1))
        .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
        .contentShape(Rectangle())
        .onTapGesture { open() }
    }
}

func artwork(_ s: String?, _ size: CGFloat, _ radius: CGFloat) -> some View {
    CachedImage(url: s)
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius))
}

struct TrackCard: View {
    @EnvironmentObject var player: Player
    let track: Track
    let list: [Track]
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topTrailing) {
                artwork(track.artwork, 180, 16)
                    .shadow(color: .black.opacity(0.3), radius: 12, y: 6)
                Button { player.toggleFavorite(track) } label: {
                    Image(systemName: player.isFavorite(track) ? "heart.fill" : "heart")
                        .foregroundStyle(player.isFavorite(track) ? .pink : .white)
                        .padding(8).background(.black.opacity(0.35), in: Circle())
                }
                .padding(8)
            }
            Text(track.trackName).bold().lineLimit(1)
            Text(track.artistName).font(.caption).opacity(0.85).lineLimit(1)
        }
        .foregroundStyle(.white)
        .frame(width: 180, alignment: .leading)
        .padding(10)
        .background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(.white.opacity(0.3), lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture {
            player.play(track, in: list)
            NotificationCenter.default.post(name: .openPlayer, object: nil)
        }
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
            Button { player.toggleFavorite(track) } label: {
                Image(systemName: player.isFavorite(track) ? "heart.fill" : "heart")
                    .foregroundStyle(player.isFavorite(track) ? .pink : .white).padding(8)
            }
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
        .background(.white.opacity(0.15), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.25), lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture {
            player.play(track, in: list)
            NotificationCenter.default.post(name: .openPlayer, object: nil)
        }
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
                if let hero = hits.first { heroBanner(hero) }
                Shelf(title: "رائج الآن", tracks: hits)
                Shelf(title: "عربي", tracks: arabic)
                Shelf(title: "جديد لك", tracks: fresh)
            }
            .padding(24).padding(.bottom, 110)
        }
        .scrollContentBackground(.hidden)
        .task {
            if hits.isEmpty { hits = await searchTracks("top hits 2026"); if player.heroArtwork == nil { player.heroArtwork = hits.first?.artwork } }
            if arabic.isEmpty { arabic = await searchTracks("Arabic pop hits") }
            if fresh.isEmpty { fresh = await searchTracks("new pop releases") }
            player.prefetch(hits + arabic) // حلّ مسبق حتى تبدأ الأغنية فورًا عند الضغط
        }
    }

    func heroBanner(_ t: Track) -> some View {
        ZStack(alignment: .bottomLeading) {
            CachedImage(url: t.artwork)
                .frame(maxWidth: .infinity).frame(height: 300).clipped()
            LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 6) {
                Text("مميز اليوم").font(.caption.bold()).padding(.horizontal, 10).padding(.vertical, 5)
                    .background(.ultraThinMaterial, in: Capsule())
                Text(t.trackName).font(.system(size: 34, weight: .bold)).lineLimit(1)
                Text(t.artistName).font(.title3).opacity(0.9)
                Button {
                    player.play(t, in: hits)
                    NotificationCenter.default.post(name: .openPlayer, object: nil)
                } label: {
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
                    Text("ما عندك مفضلة بعد، اضغط القلب على أي أغنية")
                        .foregroundStyle(.white.opacity(0.85)).padding(16)
                        .background(.white.opacity(0.15), in: RoundedRectangle(cornerRadius: 16))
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
                        .background(.white.opacity(0.15), in: RoundedRectangle(cornerRadius: 16))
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
                        .background(.white.opacity(0.15), in: RoundedRectangle(cornerRadius: 22))
                        .overlay(RoundedRectangle(cornerRadius: 22).stroke(.white.opacity(0.25), lineWidth: 1))
                    }
                }
            }
            .padding(24).padding(.bottom, 110)
        }
        .scrollContentBackground(.hidden)
        .task { if tracks.isEmpty { tracks = await searchTracks("top artists 2026") } }
    }
}

struct SettingsView: View {
    @AppStorage("lyricsSize2") var lyricsSize = 44.0
    @AppStorage("quality") var quality = "عالية"
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                Text("الإعدادات").font(.system(size: 40, weight: .bold)).foregroundStyle(.white)
                VStack(alignment: .leading, spacing: 16) {
                    Text("حجم الكلمات: \(Int(lyricsSize))").bold()
                    Slider(value: $lyricsSize, in: 28...56)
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
