import SwiftUI

@main
struct AzizMusicApp: App {
    @StateObject var player = Player()
    var body: some Scene {
        WindowGroup { ContentView().environmentObject(player) }
    }
}

struct GlassBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [.pink, .purple, .blue, .orange],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle().fill(.yellow.opacity(0.7)).frame(width: 500).blur(radius: 120).offset(x: -250, y: -300)
            Circle().fill(.cyan.opacity(0.7)).frame(width: 500).blur(radius: 120).offset(x: 300, y: 350)
            Color.white.opacity(0.08)
        }.ignoresSafeArea()
    }
}

struct ContentView: View {
    @EnvironmentObject var player: Player
    @State var tab = 0
    @State var showPlayer = false
    @State var showSettings = false
    var body: some View {
        ZStack(alignment: .bottom) {
            GlassBackground()
            TabView(selection: $tab) {
                HomeView().tabItem { Label("الرئيسية", systemImage: "house.fill") }.tag(0)
                SearchView().tabItem { Label("بحث", systemImage: "magnifyingglass") }.tag(1)
                LibraryView().tabItem { Label("مكتبتي", systemImage: "music.note.list") }.tag(2)
            }
            .tint(.white)
            YTView()
                .frame(width: player.isFull ? 160 : 1, height: player.isFull ? 90 : 1)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .opacity(player.isFull ? 1 : 0.01)
                .padding(.leading, 12).padding(.bottom, 140)
                .frame(maxWidth: .infinity, alignment: .leading)
            if player.current != nil {
                MiniPlayer { showPlayer = true }
                    .padding(.horizontal, 12).padding(.bottom, 64)
            }
        }
        .overlay(alignment: .topTrailing) {
            Button { showSettings = true } label: {
                Image(systemName: "gearshape.fill").font(.system(size: 20)).foregroundStyle(.white)
                    .padding(10)
            }
            .glassEffect(.regular.interactive(), in: Circle())
            .padding()
        }
        .sheet(isPresented: $showPlayer) { PlayerView().environmentObject(player) }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .preferredColorScheme(.dark)
    }
}

struct MiniPlayer: View {
    @EnvironmentObject var player: Player
    var open: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: URL(string: player.current?.artwork ?? "")) { img in
                img.resizable().scaledToFill()
            } placeholder: { Color.white.opacity(0.2) }
            .frame(width: 48, height: 48).clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading) {
                Text(player.current?.trackName ?? "").bold().lineLimit(1)
                Text(player.current?.artistName ?? "").font(.caption).opacity(0.8).lineLimit(1)
            }
            Spacer()
            Button { player.toggle() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title2)
            }
            Button { player.next() } label: { Image(systemName: "forward.fill") }
        }
        .foregroundStyle(.white).padding(10)
        .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 20))
        .onTapGesture { open() }
    }
}

struct TrackRow: View {
    @EnvironmentObject var player: Player
    let track: Track
    let list: [Track]
    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: URL(string: track.artwork ?? "")) { img in img.resizable().scaledToFill() }
                placeholder: { Color.white.opacity(0.2) }
            .frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading) {
                Text(track.trackName).bold().lineLimit(1)
                Text(track.artistName).font(.caption).opacity(0.8).lineLimit(1)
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
        .foregroundStyle(.white).padding(8)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 16))
        .onTapGesture { player.play(track, in: list) }
    }
}

struct HomeView: View {
    @EnvironmentObject var player: Player
    @State var tracks: [Track] = []
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("الرئيسية").font(.largeTitle.bold()).foregroundStyle(.white)
                Text("رائج الآن").font(.title2.bold()).foregroundStyle(.white)
                ForEach(tracks) { TrackRow(track: $0, list: tracks) }
            }.padding()
        }
        .task { if tracks.isEmpty { tracks = await searchTracks("top hits 2026") } }
    }
}

struct SearchView: View {
    @State var query = ""
    @State var results: [Track] = []
    var body: some View {
        VStack {
            HStack {
                Image(systemName: "magnifyingglass")
                TextField("ابحث عن أغنية أو فنان", text: $query)
                    .onSubmit { Task { results = await searchTracks(query) } }
            }
            .foregroundStyle(.white).padding(12)
            .glassEffect(.regular, in: Capsule())
            .padding()
            ScrollView {
                VStack(spacing: 10) { ForEach(results) { TrackRow(track: $0, list: results) } }
                    .padding(.horizontal)
            }
        }
    }
}

struct LibraryView: View {
    @EnvironmentObject var player: Player
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("مكتبتي").font(.largeTitle.bold()).foregroundStyle(.white)
                Text("المفضلة").font(.title2.bold()).foregroundStyle(.white)
                if player.favorites.isEmpty {
                    Text("ما عندك مفضلة بعد").foregroundStyle(.white.opacity(0.8))
                }
                ForEach(player.favorites) { TrackRow(track: $0, list: player.favorites) }
                ForEach(Array(player.playlists.keys), id: \.self) { name in
                    Text(name).font(.title2.bold()).foregroundStyle(.white)
                    ForEach(player.playlists[name] ?? []) { TrackRow(track: $0, list: player.playlists[name] ?? []) }
                }
            }.padding()
        }
    }
}

struct SettingsView: View {
    @Environment(\.dismiss) var dismiss
    @AppStorage("lyricsSize") var lyricsSize = 36.0
    @AppStorage("quality") var quality = "عالية"
    var body: some View {
        ZStack {
            GlassBackground()
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Text("الإعدادات").font(.largeTitle.bold())
                    Spacer()
                    Button { dismiss() } label: { Image(systemName: "xmark").padding(10) }
                        .glassEffect(.regular.interactive(), in: Circle())
                }
                VStack(alignment: .leading, spacing: 12) {
                    Text("حجم الكلمات: \(Int(lyricsSize))")
                    Slider(value: $lyricsSize, in: 24...48)
                    Picker("التشغيل", selection: $quality) {
                        Text("الكاملة أولًا").tag("عالية"); Text("معاينة فقط").tag("معاينة فقط")
                    }.pickerStyle(.segmented)
                }
                .padding()
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24))
                Spacer()
            }.padding().foregroundStyle(.white)
        }
        .presentationDetents([.medium, .large])
    }
}
