import SwiftUI

struct PlayerView: View {
    @EnvironmentObject var player: Player
    @ObservedObject var clock: PlaybackClock
    var onClose: () -> Void = {}
    @State var mode = 0 // 0 lyrics, 1 queue
    @AppStorage("lyricsSize") var lyricsSize = 36.0

    var activeIndex: Int {
        var idx = 0
        for (i, l) in player.lyrics.enumerated() where l.time <= clock.time { idx = i }
        return idx
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                LinearGradient(colors: [Color(red: 0.16, green: 0.08, blue: 0.22),
                                        Color(red: 0.10, green: 0.10, blue: 0.28),
                                        Color(red: 0.22, green: 0.10, blue: 0.16)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                .ignoresSafeArea()
                Circle().fill(.purple.opacity(0.35)).frame(width: 520).blur(radius: 160)
                    .offset(x: -geo.size.width * 0.32, y: -geo.size.height * 0.32)
                Circle().fill(.pink.opacity(0.28)).frame(width: 460).blur(radius: 160)
                    .offset(x: geo.size.width * 0.36, y: geo.size.height * 0.34)

                if geo.size.width > geo.size.height {
                    HStack(spacing: 32) {
                        controls(width: geo.size.width * 0.42)
                        rightPane
                    }.padding(32)
                } else {
                    VStack(spacing: 8) {
                        controls(width: min(geo.size.width * 0.58, 430))
                        rightPane
                    }.padding()
                }
            }
        }
        .foregroundStyle(.white)
        .overlay(alignment: .topLeading) {
            Button { onClose() } label: {
                Image(systemName: "chevron.down").font(.headline)
                    .padding(10).background(.ultraThinMaterial, in: Circle())
            }.padding(18)
        }
    }

    func controls(width: CGFloat) -> some View {
        VStack(spacing: 14) {
CachedImage(url: player.current?.artwork)
            .frame(width: width, height: width)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .shadow(radius: 20)

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(player.current?.trackName ?? "").font(.system(size: 17, weight: .bold)).lineLimit(1)
                    Text(player.current?.artistName ?? "").font(.system(size: 15)).opacity(0.75).lineLimit(1)
                }
                Spacer()
                if let c = player.current {
                    Button { player.toggleFavorite(c) } label: {
                        Image(systemName: player.isFavorite(c) ? "heart.fill" : "heart").font(.system(size: 20))
                    }
                    optionsMenu(c)
                }
            }.frame(width: width)

            VStack(spacing: 4) {
                Slider(value: Binding(get: { clock.time }, set: { player.seek($0) }),
                       in: 0...max(clock.duration, 1))
                .tint(.white)
                HStack {
                    Text(fmt(clock.time)).font(.system(size: 11))
                    Spacer(); Text(player.loadingFull ? "جارٍ جلب الكاملة…" : (player.isFull ? "كاملة · YouTube" : (player.fullError ?? "معاينة ٣٠ ثانية"))).font(.system(size: 11)).opacity(0.8); Spacer()
                    Text("-" + fmt(max(clock.duration - clock.time, 0))).font(.system(size: 11))
                }
            }.frame(width: width)

            HStack(spacing: 44) {
                Button { player.previous() } label: {
                    Image(systemName: "backward.fill").font(.system(size: 34))
                }
                Button { player.toggle() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 44))
                }
                Button { player.next() } label: {
                    Image(systemName: "forward.fill").font(.system(size: 34))
                }
            }

            HStack(spacing: 8) {
                Image(systemName: "speaker.fill").font(.system(size: 12))
                Slider(value: Binding(get: { Double(player.volume) },
                                      set: { player.volume = Float($0); YTEngine.shared.setVolume(Float($0)) }), in: 0...1)
                .tint(.white)
                Image(systemName: "speaker.wave.3.fill").font(.system(size: 12))
            }.frame(width: width)

            HStack(spacing: 40) {
                modeButton(icon: "quote.bubble", tag: 0)
                modeButton(icon: "headphones", tag: 2)
                modeButton(icon: "list.bullet", tag: 1)
            }
            if player.isFull || player.loadingFull {
                YTView().frame(width: 200, height: 112)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.3), lineWidth: 1))
            }
        }
    }

    func modeButton(icon: String, tag: Int) -> some View {
        Button { mode = tag } label: {
            Image(systemName: icon).font(.system(size: 22)).padding(10)
                .background(mode == tag ? AnyShapeStyle(.white.opacity(0.25)) : AnyShapeStyle(.clear),
                            in: Circle())
        }
    }

    @ViewBuilder var rightPane: some View {
        if mode == 1 { queuePane } else { lyricsPane }
    }

    var lyricsPane: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    if player.lyrics.isEmpty {
                        Text("الكلمات غير متوفرة لهذي الأغنية")
                            .font(.system(size: 28, weight: .bold)).opacity(0.7)
                    }
                    ForEach(Array(player.lyrics.enumerated()), id: \.element.id) { i, line in
                        lyricText(line, index: i)
                            .id(i)
                            .onTapGesture { player.seek(line.time) }
                    }
                }
                .padding(.vertical, 120).frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: activeIndex) { _, v in
                withAnimation(.easeInOut(duration: 0.4)) { proxy.scrollTo(v, anchor: .center) }
            }
        }
    }

    func lyricText(_ line: LyricLine, index: Int) -> some View {
        let active = index == activeIndex
        let distance = abs(index - activeIndex)
        let nextTime = index + 1 < player.lyrics.count ? player.lyrics[index + 1].time : line.time + 4
        let progress = active ? min(max((clock.time - line.time) / max(nextTime - line.time, 0.1), 0), 1) : 0
        let words = line.text.split(separator: " ").map(String.init)
        let lit = Int(progress * Double(words.count))
        var attr = AttributedString()
        for (wi, w) in words.enumerated() {
            var run = AttributedString(w + (wi < words.count - 1 ? " " : ""))
            run.foregroundColor = active
                ? (wi < lit ? .white : .white.opacity(0.45))
                : .white.opacity(distance == 1 ? 0.55 : 0.32)
            attr += run
        }
        return Text(attr)
            .font(.system(size: lyricsSize, weight: .bold))
            .lineSpacing(10)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .blur(radius: active ? 0 : min(Double(distance) * 1.1, 3.5))
            .animation(.easeInOut(duration: 0.25), value: activeIndex)
    }

    var queuePane: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                capsule(icon: "shuffle", on: player.shuffle) { player.shuffle.toggle() }
                capsule(icon: "repeat", on: player.repeatMode > 0) { player.repeatMode = (player.repeatMode + 1) % 3 }
                capsule(icon: "infinity", on: false) {}
                capsule(icon: "trash", on: false) { player.queue = [] }
            }
            List {
                ForEach(player.queue) { t in
                    HStack(spacing: 10) {
CachedImage(url: t.artwork)
                        .frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 6))
                        VStack(alignment: .leading) {
                            Text(t.trackName).bold().lineLimit(1)
                            Text(t.artistName).font(.caption).opacity(0.8).lineLimit(1)
                        }
                        Spacer()
                        if t == player.current { Image(systemName: "waveform") }
                    }
                    .foregroundStyle(.white)
                    .listRowBackground(Color.clear)
                    .onTapGesture { player.play(t) }
                }
                .onMove { from, to in player.queue.move(fromOffsets: from, toOffset: to) }
            }
            .listStyle(.plain).scrollContentBackground(.hidden)
            .environment(\.editMode, .constant(.active))
        }
    }

    func capsule(icon: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 16)).padding(.horizontal, 18).padding(.vertical, 10)
                .foregroundStyle(on ? .black : .white)
        }
        .glassEffect(.regular.interactive(), in: Capsule())
    }

    func optionsMenu(_ c: Track) -> some View {
        Menu {
            Section(c.artistName) {}
            Button { } label: { Label("View Credits", systemImage: "person.text.rectangle") }
            Button { mode = 0 } label: { Label("View Full Lyrics", systemImage: "quote.bubble") }
            ShareLink(item: c.trackName + " - " + c.artistName) {
                Label("Share Lyrics", systemImage: "square.and.arrow.up")
            }
            Button { } label: { Label("Music Video", systemImage: "play.rectangle") }
            Divider()
            Button { } label: { Label("Suggest Less", systemImage: "hand.thumbsdown") }
            Button { } label: { Label("Suggest Less Artist", systemImage: "person.crop.circle.badge.minus") }
            Divider()
            Button { } label: { Label("Dolby Atmos ✓", systemImage: "waveform") }
            Button { player.toggleFavorite(c) } label: { Label("Download", systemImage: "arrow.down.circle") }
            Menu {
                Button("0.5×") {}; Button("1×") {}; Button("1.5×") {}; Button("2×") {}
            } label: { Label("Playback Speed", systemImage: "gauge.with.dots.needle.33percent") }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 20)).padding(6)
        }
    }

    func fmt(_ t: Double) -> String {
        let s = Int(t); return "\(s / 60):" + String(format: "%02d", s % 60)
    }
}
