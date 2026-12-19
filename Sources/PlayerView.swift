import SwiftUI

struct PlayerView: View {
    @EnvironmentObject var player: Player
    @ObservedObject var clock: PlaybackClock
    var onClose: () -> Void = {}
    @State var mode = 0 // 0 lyrics, 1 queue
    @AppStorage("lyricsSize") var lyricsSize = 36.0
    @State var dominant = Color(red: 0.25, green: 0.12, blue: 0.2)

    // تقديم الكلمات ٠٫٤ ثانية لتعويض زمن عرض البث حتى تركب مع الصوت
    var lyricTime: Double { clock.time + 0.5 }
    var activeIndex: Int {
        var idx = 0
        for (i, l) in player.lyrics.enumerated() where l.time <= lyricTime { idx = i }
        return idx
    }

    var statusText: String {
        if player.loadingFull { return "جارٍ جلب الكاملة…" }
        if ProcessInfo.processInfo.arguments.contains("-demoPlayer"), let ms = player.lastStartMs {
            return "كاملة · بدأت في \(ms)ms"
        }
        return player.isFull ? "كاملة" : (player.fullError ?? "معاينة ٣٠ ثانية")
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                // خلفية متناسقة مع البوستر: لون مستخرج من الغلاف يملأ الشاشة
                Color.black.ignoresSafeArea()
                LinearGradient(colors: [dominant, dominant.opacity(0.85),
                                        Color.black.opacity(0.88)],
                               startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 0.8), value: dominant)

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
        .task(id: player.current?.artwork) { await loadDominant() }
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
            .scaleEffect(player.isPlaying ? 1 : 0.94)
            .animation(.spring(response: 0.5, dampingFraction: 0.8), value: player.isPlaying)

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
                    Spacer(); Text(statusText).font(.system(size: 11)).opacity(0.8); Spacer()
                    Text("-" + fmt(max(clock.duration - clock.time, 0))).font(.system(size: 11))
                }
            }.frame(width: width)

            HStack(spacing: 44) {
                Button { player.previous() } label: {
                    Image(systemName: "backward.fill").font(.system(size: 34))
                }
                if player.loadingFull {
                    ProgressView().tint(.white).scaleEffect(1.6).frame(width: 44, height: 44)
                } else {
                    Button { player.toggle() } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 44))
                    }
                }
                Button { player.next() } label: {
                    Image(systemName: "forward.fill").font(.system(size: 34))
                }
            }

            HStack(spacing: 8) {
                Image(systemName: "speaker.fill").font(.system(size: 12))
                Slider(value: Binding(get: { Double(player.volume) },
                                      set: { player.setVolume(Float($0)) }), in: 0...1)
                .tint(.white)
                Image(systemName: "speaker.wave.3.fill").font(.system(size: 12))
            }.frame(width: width)

            HStack(spacing: 40) {
                modeButton(icon: "quote.bubble", tag: 0)
                modeButton(icon: "headphones", tag: 2)
                modeButton(icon: "list.bullet", tag: 1)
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
                withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(v, anchor: .center) }
            }
        }
    }

    // تعبئة حرفًا حرفًا مثل Octave: الحرف الجاري أكبر ثم يصغر،
    // وسرعة التعبئة متناسبة مع مدة السطر (السطر الطويل يمشي ببطء)
    func lyricText(_ line: LyricLine, index: Int) -> some View {
        let active = index == activeIndex
        let distance = abs(index - activeIndex)
        let chars = Array(line.text)
        // موضع التعبئة بالحروف (كسري) عند اللحظة الحالية
        var fill: Double = active ? 0 : (index < activeIndex ? Double(chars.count) : 0)
        if active {
            if line.words.count > 1 {
                // توقيت كلمات حقيقي: امشِ داخل الكلمة الجارية بحروفها
                var pos = 0.0
                for (wi, w) in line.words.enumerated() {
                    let wEnd = wi + 1 < line.words.count ? line.words[wi + 1].time : w.time + 1.5
                    let wChars = Double(w.text.count)
                    if lyricTime >= wEnd { pos += wChars }
                    else if lyricTime > w.time {
                        pos += wChars * (lyricTime - w.time) / max(wEnd - w.time, 0.05)
                        break
                    } else { break }
                }
                fill = min(pos, Double(chars.count))
            } else {
                // بلا توقيت كلمات: أوزان حروف (مسافة أخف، علامة ترقيم وقفة)
                // موزعة على مدة السطر كاملة حتى تنتهي قبل السطر التالي بقليل
                let nextTime = index + 1 < player.lyrics.count ? player.lyrics[index + 1].time : line.time + 4
                let span = max((nextTime - line.time) * 0.92, 0.3)
                let weights = chars.map { c -> Double in
                    if c == " " { return 0.55 }
                    if ",.!?؟،".contains(c) { return 2.2 }
                    return 1.0
                }
                let total = weights.reduce(0, +)
                var target = min(max((lyricTime - line.time) / span, 0), 1) * total
                var pos = 0.0
                for w in weights {
                    if target >= w { target -= w; pos += 1 }
                    else { pos += target / w; break }
                }
                fill = pos
            }
        }
        var attr = AttributedString()
        for (ci, c) in chars.enumerated() {
            var run = AttributedString(String(c))
            let frac = min(max(fill - Double(ci), 0), 1) // نسبة تعبئة هذا الحرف
            if active {
                run.foregroundColor = .white.opacity(0.38 + 0.62 * frac)
                // الحرف الجاري (قيد التعبئة) يكبر ثم يصغر بعد اكتماله
                let bump = (frac > 0 && frac < 1) ? sin(frac * .pi) : 0
                run.font = .system(size: lyricsSize * (1 + 0.22 * bump), weight: .bold)
                run.baselineOffset = -lyricsSize * 0.11 * bump
            } else {
                run.foregroundColor = .white.opacity(distance == 1 ? 0.55 : 0.32)
                run.font = .system(size: lyricsSize, weight: .bold)
            }
            attr += run
        }
        return Text(attr)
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

    func loadDominant() async {
        guard let art = player.current?.artwork, let u = URL(string: art) else { return }
        let img: UIImage?
        if let hit = ImageCache.shared.object(forKey: art as NSString) { img = hit }
        else if let (data, _) = try? await URLSession.shared.data(from: u) { img = UIImage(data: data) }
        else { img = nil }
        guard let img, let cg = img.cgImage else { return }
        let ctx = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        ctx?.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        guard let buf = ctx?.data else { return }
        let px = buf.bindMemory(to: UInt8.self, capacity: 4)
        withAnimation(.easeInOut(duration: 0.8)) {
            dominant = Color(red: Double(px[0]) / 255 * 0.72,
                             green: Double(px[1]) / 255 * 0.72,
                             blue: Double(px[2]) / 255 * 0.72)
        }
    }

    func fmt(_ t: Double) -> String {
        let s = Int(t); return "\(s / 60):" + String(format: "%02d", s % 60)
    }
}
