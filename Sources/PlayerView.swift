import SwiftUI

struct PlayerView: View {
    @EnvironmentObject var player: Player
    @ObservedObject var clock: PlaybackClock
    var onClose: () -> Void = {}
    @State var mode = 0 // 0 lyrics, 1 queue
    @AppStorage("lyricsSize2") var lyricsSize = 44.0
    @State var dominant = Color(red: 0.25, green: 0.12, blue: 0.2)
    @State var dominantBottom = Color(red: 0.18, green: 0.09, blue: 0.15)
    @State var lyricsEntered = false

    // وقت الكلمات = وقت المشغّل الحقيقي (بلا تقديم مصطنع يسبق الغناء)
    var lyricTime: Double { clock.time }
    var activeIndex: Int {
        // قبل أول سطر (مقدمة موسيقية) لا سطر نشط — الكلمات تبدأ مع الغناء
        var idx = -1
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
            // الحجم الكامل شامل مناطق الأمان: الخلفية تملأ الشاشة لحوافها
            // فلا تطلع حافة مستطيل داخل الشاشة (مشكلة build-75)
            let insets = geo.safeAreaInsets
            let full = CGSize(width: geo.size.width + insets.leading + insets.trailing,
                              height: geo.size.height + insets.top + insets.bottom)
            ZStack {
                // خلفية Octave: صورة البوستر نفسها مكبرة وضبابية بقوة وتتنفس
                // ببطء (انجراف ألوان مع الوقت) — لا لون سادة ولا ضبابية ثابتة،
                // واللون المستخرج تحتها قاعدة فقط أثناء التحميل
                LinearGradient(colors: [dominant, dominantBottom],
                               startPoint: .top, endPoint: .bottom)
                .frame(width: full.width, height: full.height)
                .offset(x: (insets.trailing - insets.leading) / 2,
                        y: (insets.bottom - insets.top) / 2)
                .animation(.easeInOut(duration: 0.8), value: dominant)
                ArtworkBackdrop(url: player.current?.artwork, size: full)
                    .offset(x: (insets.trailing - insets.leading) / 2,
                            y: (insets.bottom - insets.top) / 2)

                if geo.size.width > geo.size.height {
                    // البوستر محدود بالارتفاع أيضًا: عمود التحكم لا يفيض فوق
                    // الشاشة أثناء صعود المشغّل (كان البوستر يطلع ضخمًا فوق
                    // الرئيسية والنصوص بأماكن غلط)
                    let art = min(geo.size.width * 0.40, geo.size.height * 0.54)
                    HStack(alignment: .center, spacing: 32) {
                        controls(width: art)
                        rightPane
                    }
                    .padding(.horizontal, 32).padding(.vertical, 24)
                    .frame(width: geo.size.width, height: geo.size.height)
                } else {
                    VStack(spacing: 8) {
                        controls(width: min(geo.size.width * 0.58, 430,
                                            geo.size.height * 0.42))
                        rightPane
                    }.padding()
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .background(dominant.ignoresSafeArea())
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
        GeometryReader { pane in
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 36) {
                    if player.lyrics.isEmpty {
                        if player.lyricsLoading {
                            Text("···").font(.system(size: 34, weight: .bold)).opacity(0.55)
                        } else {
                            Text("الكلمات غير متوفرة لهذي الأغنية")
                                .font(.system(size: 28, weight: .bold)).opacity(0.7)
                        }
                    }
                    ForEach(Array(player.lyrics.enumerated()), id: \.element.id) { i, line in
                        // دخول ناعم متدرج من حول السطر النشط، لا انكباب دفعة
                        // واحدة بعد البوستر
                        lyricText(line, index: i)
                            .id(i)
                            .opacity(lyricsEntered ? 1 : 0)
                            .offset(y: lyricsEntered ? 0 : 30)
                            .blur(radius: lyricsEntered ? 0 : 7)
                            .animation(.spring(response: 0.72, dampingFraction: 0.9)
                                .delay(0.12 + Double(min(abs(i - max(activeIndex, 0)), 10)) * 0.055),
                                       value: lyricsEntered)
                            .onTapGesture { player.seek(line.time) }
                    }
                }
                // حشوة نصف الشاشة تقريبًا: السطر النشط يتمركز دائمًا ولا
                // ينقصّ عند حافة الشاشة قرب نهاية الأغنية
                .padding(.vertical, max(pane.size.height * 0.42, 120))
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onAppear {
                lyricsEntered = false
                DispatchQueue.main.async { lyricsEntered = true }
            }
            .onChange(of: player.lyrics.first?.id) { _, _ in
                lyricsEntered = false
                DispatchQueue.main.async { lyricsEntered = true }
            }
            .onChange(of: activeIndex) { _, v in
                guard v >= 0 else { return }
                withAnimation(.spring(response: 0.75, dampingFraction: 0.92)) {
                    proxy.scrollTo(v, anchor: .center)
                }
            }
        }
        }
    }

    // سطر كلمات مرسوم بـCanvas بتخطيط ثابت محسوب مرة واحدة:
    // مواضع الحروف لا تتغير أبدًا، والتكبير تحويل بصري فقط — لا اهتزاز.
    func lyricText(_ line: LyricLine, index: Int) -> some View {
        let nextTime = index + 1 < player.lyrics.count ? player.lyrics[index + 1].time : line.time + 4
        return LyricLineView(line: line, nextTime: nextTime,
                             state: index == activeIndex ? .active
                                  : (index < activeIndex ? .past : .future),
                             distance: abs(index - max(activeIndex, 0)),
                             fontSize: lyricsSize, player: player)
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
        // متوسط ألوان البوستر من شبكة 16×16
        let n = 16
        let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8,
                            bytesPerRow: n * 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        ctx?.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
        guard let buf = ctx?.data else { return }
        let px = buf.bindMemory(to: UInt8.self, capacity: n * n * 4)
        var r = 0.0, g = 0.0, b = 0.0
        for i in 0..<(n * n) {
            r += Double(px[i * 4]); g += Double(px[i * 4 + 1]); b += Double(px[i * 4 + 2])
        }
        let avg = UIColor(red: r / Double(n * n) / 255, green: g / Double(n * n) / 255,
                          blue: b / Double(n * n) / 255, alpha: 1)
        var h: CGFloat = 0, sat: CGFloat = 0, bri: CGFloat = 0, a: CGFloat = 0
        avg.getHue(&h, saturation: &sat, brightness: &bri, alpha: &a)
        // إضاءة البوستر كما هي تقريبًا: الفاتح يبقى فاتحًا والغامق يغمق شوي بس
        let topBri = min(max(bri, 0.3), 0.72)
        let satC = min(sat * 0.8, 0.5)
        withAnimation(.easeInOut(duration: 0.8)) {
            dominant = Color(hue: h, saturation: satC, brightness: topBri)
            dominantBottom = Color(hue: h, saturation: satC, brightness: topBri * 0.86)
        }
    }

    func fmt(_ t: Double) -> String {
        let s = Int(t); return "\(s / 60):" + String(format: "%02d", s % 60)
    }
}

// MARK: - رسم سطر الكلمات (أسلوب AMLL: تخطيط ثابت + تحويل بصري)

enum LyricLineState { case past, active, future }

struct LyricLineView: View {
    let line: LyricLine
    let nextTime: Double
    let state: LyricLineState
    let distance: Int
    let fontSize: Double
    let player: Player
    @State private var measuredHeight: CGFloat = 54

    var body: some View {
        GeometryReader { geo in
            let layout = LyricLayout(text: line.text, width: geo.size.width, fontSize: fontSize)
            Group {
                if state == .active {
                    // إطار بصرية ناعمة: الوقت يُقرأ من المشغّل مباشرة كل إطار
                    TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { _ in
                        canvas(layout: layout, time: player.currentTimeNow())
                    }
                } else {
                    canvas(layout: layout, time: state == .past ? .infinity : -.infinity)
                }
            }
            .onAppear { measuredHeight = layout.height }
            .onChange(of: geo.size.width) { _, _ in measuredHeight = layout.height }
        }
        .frame(height: measuredHeight)
        .blur(radius: state == .active ? 0 : min(Double(distance) * 1.0, 3.2))
        .scaleEffect(state == .active ? 1 : 0.98, anchor: .leading)
        .opacity(state == .active ? 1 : 0.92)
        .animation(.spring(response: 0.65, dampingFraction: 0.92), value: state == .active)
        .animation(.spring(response: 0.65, dampingFraction: 0.92), value: distance)
    }

    // موضع التعبئة بالحروف (كسري) عند لحظة معينة
    func fill(at time: Double, charCount: Int) -> Double {
        if time == .infinity { return Double(charCount) }
        if time == -.infinity || time < line.time { return 0 }
        if line.words.count > 1 {
            // توقيت كلمات حقيقي: امشِ داخل الكلمة الجارية بحروفها الموزونة
            var pos = 0.0
            for w in line.words {
                let wChars = Double(w.text.count)
                if time >= w.end { pos += wChars }
                else if time > w.time {
                    pos += wChars * weightedProgress(text: w.text,
                        fraction: (time - w.time) / max(w.end - w.time, 0.05))
                    break
                } else { break }
            }
            return min(pos, Double(charCount))
        }
        // بلا توقيت كلمات: مدة غناء مقدّرة من طول السطر، لا تُمدد على
        // فجوة موسيقية طويلة (هذا كان يبطئها أو يسرّعها بشكل متقلب)
        let gap = max(nextTime - line.time, 0.4)
        let sung = min(max(Double(charCount) / 10.5, 1.4), 6.5)
        let span = min(gap * 0.95, sung)
        let fraction = min(max((time - line.time) / span, 0), 1)
        return weightedProgress(text: line.text, fraction: fraction) * Double(charCount)
    }

    // تقدم موزون: المسافة أخف، علامة الترقيم وقفة أطول
    func weightedProgress(text: String, fraction: Double) -> Double {
        let chars = Array(text)
        guard !chars.isEmpty else { return 0 }
        let weights = chars.map { c -> Double in
            if c == " " { return 0.5 }
            if ",.!?؟،؛:".contains(c) { return 2.0 }
            return 1.0
        }
        let total = weights.reduce(0, +)
        var target = min(max(fraction, 0), 1) * total
        var pos = 0.0
        for w in weights {
            if target >= w { target -= w; pos += 1 }
            else { pos += target / w; break }
        }
        return pos / Double(chars.count)
    }

    func canvas(layout: LyricLayout, time: Double) -> some View {
        let fillPos = fill(at: time, charCount: layout.charCount)
        return Canvas { ctx, _ in
            for unit in layout.units {
                if unit.text == " " { continue }
                let frac = min(max((fillPos - Double(unit.charStart))
                                   / Double(max(unit.charCount, 1)), 0), 1)
                let alpha: Double
                switch state {
                case .active: alpha = 0.48 + 0.52 * frac
                case .past: alpha = 0.58
                case .future: alpha = distance == 1 ? 0.66 : 0.5
                }
                // الوحدة الجارية تكبر ثم تصغر — تحويل بصري حول مركزها فقط،
                // لا يمسّ مواضع البقية فلا يهتز السطر
                let bump = (state == .active && frac > 0 && frac < 1)
                    ? sin(frac * .pi) : 0
                var c = ctx
                if bump > 0 {
                    let scale = 1 + 0.14 * bump
                    c.translateBy(x: unit.center.x, y: unit.center.y)
                    c.scaleBy(x: scale, y: scale)
                    c.translateBy(x: -unit.center.x, y: -unit.center.y)
                }
                // توهّج ظلام خفيف حول الحرف مثل Octave (هالة ضبابية متمركزة
                // حول الحرف نفسه، لا ظل مزاح): طبقة عريضة ناعمة ثم أضيق
                var wide = c
                wide.addFilter(.blur(radius: 9))
                wide.draw(Text(unit.text)
                        .font(.system(size: fontSize, weight: .bold))
                        .foregroundColor(.black.opacity(alpha * 0.42)),
                       at: unit.center, anchor: .center)
                var tight = c
                tight.addFilter(.blur(radius: 3))
                tight.draw(Text(unit.text)
                        .font(.system(size: fontSize, weight: .bold))
                        .foregroundColor(.black.opacity(alpha * 0.38)),
                       at: unit.center, anchor: .center)
                c.draw(Text(unit.text)
                        .font(.system(size: fontSize, weight: .bold))
                        .foregroundColor(.white.opacity(alpha)),
                       at: unit.center, anchor: .center)
            }
        }
    }
}

// تخطيط ثابت: مواضع وحدات محسوبة من قياس الخط مرة واحدة لكل عرض.
// لاتيني: وحدة لكل حرف. عربي: وحدة لكل كلمة حتى لا تنفصل الحروف المتصلة.
struct LyricLayout {
    struct Unit { let text: String; let center: CGPoint
                  let charStart: Int; let charCount: Int }
    let units: [Unit]
    let charCount: Int
    let height: CGFloat

    init(text: String, width: CGFloat, fontSize: Double) {
        let font = UIFont.systemFont(ofSize: fontSize, weight: .bold)
        let rtl = text.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) }
        let lineH = fontSize * 1.32
        func w(_ s: String) -> CGFloat {
            (s as NSString).size(withAttributes: [.font: font]).width
        }
        // وحدات: كلمات ومسافات (عربي) أو حروف (لاتيني)
        var rawUnits: [String] = []
        if rtl {
            var cur = ""
            for c in text {
                if c == " " { if !cur.isEmpty { rawUnits.append(cur); cur = "" }
                              rawUnits.append(" ") }
                else { cur.append(c) }
            }
            if !cur.isEmpty { rawUnits.append(cur) }
        } else {
            rawUnits = text.map(String.init)
        }
        // التفاف بالكلمات حتى لا تنكسر كلمة بين سطرين
        var placed: [Unit] = []
        var row = 0
        var x: CGFloat = rtl ? width : 0
        var charPos = 0
        var i = 0
        while i < rawUnits.count {
            // اجمع الكلمة التالية (وحدات حتى مسافة) لقياس التفافها
            var j = i
            var wordW: CGFloat = 0
            while j < rawUnits.count && rawUnits[j] != " " {
                wordW += w(rawUnits[j]); j += 1
            }
            let atStart = rtl ? x == width : x == 0
            if j > i && !atStart && ((rtl && x - wordW < 0) || (!rtl && x + wordW > width)) {
                row += 1
                x = rtl ? width : 0
                if rawUnits[i] == " " { i += 1; charPos += 1; continue }
            }
            let unit = rawUnits[i]
            let uw = w(unit)
            let cx = rtl ? x - uw / 2 : x + uw / 2
            placed.append(Unit(text: unit,
                center: CGPoint(x: cx, y: CGFloat(row) * lineH + fontSize * 0.62),
                charStart: charPos, charCount: unit.count))
            charPos += unit.count
            x += rtl ? -uw : uw
            i += 1
        }
        units = placed
        charCount = text.count
        height = CGFloat(row + 1) * lineH + 6
    }
}


// MARK: - خلفية البوستر الضبابية المتحركة (أسلوب Octave/Apple Music)
// الصورة نفسها مصغّرة (التصغير نفسه ضبابية رخيصة) ثم مكبرة فوق الشاشة
// بضبابية قوية، تنجرف وتتنفس ببطء فتتبدل أماكن الألوان مع الوقت.
// طبقتان بانجراف مختلف الاتجاه/الفترة تعطيان إحساس تنفس الألوان،
// والتبديل بين أغنية وأخرى تلاشٍ متقاطع ناعم.
struct ArtworkBackdrop: View {
    let url: String?
    let size: CGSize
    @State private var current: UIImage?
    @State private var previous: UIImage?
    @State private var fade = 1.0

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            ZStack {
                if let previous, fade < 1 {
                    layer(previous, t: t, seed: 0)
                }
                if let current {
                    layer(current, t: t, seed: 1).opacity(fade)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
        .task(id: url) { await load() }
        .allowsHitTesting(false)
    }

    func layer(_ img: UIImage, t: Double, seed: Double) -> some View {
        // انجراف بطيء غير متزامن: فترات ~23 و~31 ثانية وتنفس مقياس ~19 ثانية
        let dx = sin(t / 23 * 2 * .pi + seed) * size.width * 0.055
        let dy = cos(t / 31 * 2 * .pi + seed * 2) * size.height * 0.05
        let dx2 = cos(t / 29 * 2 * .pi + seed) * size.width * 0.04
        let dy2 = sin(t / 19 * 2 * .pi + seed * 3) * size.height * 0.045
        let breathe = 1.72 + 0.13 * sin(t / 19 * 2 * .pi + seed)
        // إطار الصورة أكبر من الشاشة بهامش واسع: تلاشي حواف الضبابية يقع
        // خارج الشاشة فلا تظهر حافة مستطيل الخلفية داخلها
        let over = CGSize(width: size.width + 360, height: size.height + 360)
        return ZStack {
            Image(uiImage: img).resizable().scaledToFill()
                .frame(width: over.width, height: over.height)
                .scaleEffect(breathe)
                .offset(x: dx, y: dy)
                .blur(radius: 72)
                .saturation(0.72)
                .brightness(-0.06)
            Image(uiImage: img).resizable().scaledToFill()
                .frame(width: over.width, height: over.height)
                .scaleEffect(breathe * 1.18)
                .rotationEffect(.degrees(180))
                .offset(x: dx2, y: dy2)
                .blur(radius: 88)
                .saturation(0.78)
                .brightness(-0.05)
                .opacity(0.34)
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }

    func load() async {
        guard let url, let u = URL(string: url) else { return }
        let img: UIImage?
        if let hit = ImageCache.shared.object(forKey: url as NSString) { img = hit }
        else if let (data, _) = try? await URLSession.shared.data(from: u) {
            img = UIImage(data: data)
            if let img { ImageCache.shared.setObject(img, forKey: url as NSString) }
        } else { img = nil }
        guard let img else { return }
        // تصغير إلى 160px: ضبابية طبيعية وأداء خفيف رغم الحركة المستمرة
        let small = UIGraphicsImageRenderer(size: CGSize(width: 160, height: 160)).image { _ in
            img.draw(in: CGRect(x: 0, y: 0, width: 160, height: 160))
        }
        previous = current
        current = small
        fade = 0
        withAnimation(.easeInOut(duration: 1.1)) { fade = 1 }
    }
}
