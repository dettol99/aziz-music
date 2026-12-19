import Foundation
import AVFoundation
import MediaPlayer
import SwiftUI

struct Track: Identifiable, Codable, Hashable {
    var id: Int { trackId }
    let trackId: Int
    let trackName: String
    let artistName: String
    let collectionName: String?
    let artworkUrl100: String?
    let previewUrl: String?
    let trackTimeMillis: Int?
    var artwork: String? { artworkUrl100?.replacingOccurrences(of: "100x100", with: "600x600") }
    var duration: Double { Double(trackTimeMillis ?? 0) / 1000 }
}

struct SearchResponse: Decodable { let results: [Track] }

struct LyricWord { let time: Double; var end: Double; let text: String }

struct LyricLine: Identifiable {
    let id = UUID()
    let time: Double
    let text: String
    var words: [LyricWord] = [] // توقيت كلمة-بكلمة إن وُجد بصيغة Enhanced LRC
}

@MainActor
final class PlaybackClock: ObservableObject {
    @Published var time: Double = 0
    @Published var duration: Double = 30
}

@MainActor
final class Player: ObservableObject {
    let clock = PlaybackClock()
    var time: Double { get { clock.time } set { clock.time = newValue } }
    var duration: Double { get { clock.duration } set { clock.duration = newValue } }
    @Published var current: Track?
    @Published var heroArtwork: String?
    @Published var queue: [Track] = []
    @Published var isPlaying = false
    @Published var lyrics: [LyricLine] = []
    @Published var lyricsLoading = false
    @Published var favorites: [Track] = []
    @Published var playlists: [String: [Track]] = [:]
    @Published var shuffle = false
    @Published var repeatMode = 0
    @Published var volume: Float = 0.8
    private var av = AVPlayer()
    private var timer: Timer?
    @Published var isFull = false
    @Published var loadingFull = false
    @Published var fullError: String?
    private var playToken = 0
    private var loadTask: Task<Void, Never>?
    private var lyricsTask: Task<Void, Never>?
    private var streamChain: [(URL, Double)] = []
    private var reResolveUsed = false
    private var streamAttempt = 0
    private var handledAttempt = 0
    private var advancing = false
    private var endObserver: NSObjectProtocol?
    @Published var lastStartMs: Int?
    private var playStartedAt: Date?
    private var resolveCache: [Int: (chain: [(URL, Double)], date: Date)] = [:]
    private var prefetching = Set<Int>()
    private var rejectedStreamURLs = Set<String>() // بث ثبت أنه غلط (مدة مضاعفة مثلًا)
    private var currentStreamURL: URL?

    init() {
        load(); setupAudio()
        Task { _ = await VisitorData.get() } // تسخين مسبق حتى لا ينتظر أول تشغيل
    }

    func setupAudio() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
        timer = Timer.scheduledTimer(withTimeInterval: 0.033, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let t = self.av.currentTime().seconds
                self.time = t.isFinite ? max(t, 0) : 0
                // المدة المعروضة هي مدة البث الفعلية متى عرفها المشغّل، بشرط
                // أن تركب مع مدة الأغنية: بث مدته ضعفها (Adele ‏9:29 بدل
                // 4:45) مرشح غلط يُرفض ويُجرَّب البديل، لا يُعرض ولا يتكرر
                if let d = self.av.currentItem?.duration.seconds, d.isFinite, d > 0 {
                    let expected = self.current?.duration ?? 0
                    if self.isFull, expected > 0, abs(d - expected) > 12 {
                        if let cur = self.current {
                            self.handleStreamFailure(track: cur, token: self.playToken,
                                                     attempt: self.streamAttempt)
                        }
                    } else {
                        self.duration = d
                    }
                }
                if self.time > self.duration { self.time = self.duration }
                if self.loadingFull, self.time > 0.3 {
                    self.loadingFull = false
                    if let start = self.playStartedAt {
                        self.lastStartMs = Int(Date().timeIntervalSince(start) * 1000)
                    }
                }
                // نهاية فعلية حتى لو تأخر إشعار الانتهاء: أوقف العد وانتقل
                if self.isPlaying, self.duration > 10, self.time >= self.duration - 0.25 {
                    self.next(auto: true)
                }
            }
        }
    }

    func play(_ track: Track, in list: [Track] = []) {
        current = track
        if !list.isEmpty { queue = list }
        playToken += 1
        let token = playToken
        loadTask?.cancel(); lyricsTask?.cancel()
        isFull = false; loadingFull = true; time = 0; fullError = nil; advancing = false
        playStartedAt = Date(); lastStartMs = nil
        streamChain = []; reResolveUsed = false
        av.pause(); av.replaceCurrentItem(with: nil)
        duration = track.duration > 0 ? track.duration : 30
        lyricsTask = Task { await fetchLyrics(track) }
        updateNowPlaying()
        if UserDefaults.standard.string(forKey: "quality") == "معاينة فقط" {
            loadingFull = false
            playPreview(track)
            return
        }
        // لا تخزين لروابط googlevideo: إعادة الحل رخيصة والرابط المخزن قد يموت
        loadTask = Task { await self.resolveAndPlay(track, token: token) }
    }

    // سباق مصادر: أول مصدر جاهز يبدأ فورًا (لا انتظار للثاني ولا فحص إضافي)،
    // والباقي يبقى بدائل عند الفشل. الحلّ المسبق يجعل أغاني الرئيسية فورية.
    private func resolveChain(_ track: Track) async -> [(URL, Double)] {
        if let hit = resolveCache[track.trackId],
           Date().timeIntervalSince(hit.date) < 25 * 60, !hit.chain.isEmpty {
            return hit.chain
        }
        let banned = rejectedStreamURLs
        let chain: [(URL, Double)] = await withTaskGroup(of: [(URL, Double)].self) { group in
            group.addTask {
                if let u = await fetchSaavnURL(track),
                   !banned.contains(u.absoluteString) { return [(u, track.duration)] }
                return []
            }
            group.addTask {
                let cands = await searchYouTube(track)
                let top = Array(cands.prefix(4))
                return await withTaskGroup(of: [(URL, Double)].self) { inner in
                    for c in top {
                        inner.addTask {
                            guard let st = await fetchYouTubeStream(
                                videoId: c.videoId, expectedDuration: track.duration)
                            else { return [] }
                            var ch: [(URL, Double)] = []
                            if let hls = st.hls, !banned.contains(hls.absoluteString) {
                                ch.append((hls, c.duration))
                            }
                            if let audio = st.audio, !banned.contains(audio.absoluteString) {
                                ch.append((audio, c.duration))
                            }
                            return ch
                        }
                    }
                    for await r in inner where !r.isEmpty {
                        inner.cancelAll()
                        return r
                    }
                    return []
                }
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                return []
            }
            for await r in group where !r.isEmpty {
                group.cancelAll()
                return r
            }
            return []
        }
        if !chain.isEmpty { resolveCache[track.trackId] = (chain, Date()) }
        return chain
    }

    // حلّ مسبق هادئ لأغاني ظاهرة حتى تبدأ فورًا عند الضغط — بحد أقصى ٣
    // بالتوازي: عشرة دفعة واحدة كانت تزحم الشبكة وتبطئ الأغنية المضغوطة
    func prefetch(_ tracks: [Track]) {
        let pending = tracks.prefix(10).filter {
            resolveCache[$0.trackId] == nil && !prefetching.contains($0.trackId)
        }
        for t in pending { prefetching.insert(t.trackId) }
        guard !pending.isEmpty else { return }
        Task(priority: .utility) {
            var queue = Array(pending)
            await withTaskGroup(of: Void.self) { group in
                func launchNext() {
                    guard !queue.isEmpty else { return }
                    let t = queue.removeFirst()
                    group.addTask {
                        _ = await self.resolveChain(t)
                        await MainActor.run { self.prefetching.remove(t.trackId) }
                    }
                }
                for _ in 0..<3 { launchNext() }
                for await _ in group { launchNext() }
            }
        }
    }

    private func resolveAndPlay(_ track: Track, token: Int) async {
        let chain = await resolveChain(track)
        guard token == playToken, current == track, !Task.isCancelled else { return }
        guard let first = chain.first else {
            // فشل عابر (شبكة/مهلة) لا يعني معاينة فورًا: إعادة حلّ مرة واحدة
            if !reResolveUsed {
                reResolveUsed = true
                loadTask = Task { await self.resolveAndPlay(track, token: token) }
                return
            }
            isFull = false; loadingFull = false
            fullError = "ما لقينا نسخة كاملة مطابقة، معاينة ٣٠ ثانية"
            playPreview(track)
            return
        }
        streamChain = Array(chain.dropFirst())
        playStream(first.0, track: track, duration: first.1, token: token)
        // جهّز الأغنية التالية في الخلفية
        if let i = queue.firstIndex(of: track), i + 1 < queue.count {
            prefetch([queue[i + 1]])
        }
    }

    private func playStream(_ url: URL, track: Track, duration: Double, token: Int) {
        streamAttempt += 1
        currentStreamURL = url
        let attempt = streamAttempt
        let item = AVPlayerItem(url: url)
        item.preferredForwardBufferDuration = 2
        item.preferredPeakBitRate = 300_000 // بداية سريعة بجودة صوتية منخفضة
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.next(auto: true) }
        }
        NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.handleStreamFailure(track: track, token: token, attempt: attempt) }
        }
        av.automaticallyWaitsToMinimizeStalling = false
        av.replaceCurrentItem(with: item)
        av.volume = volume
        isFull = true; loadingFull = true; fullError = nil
        self.duration = duration > 0 ? duration : track.duration
        time = 0
        av.play(); isPlaying = true
        updateNowPlaying()
        // حارس علوق: إن لم يتحرك الوقت خلال ٧ ثوانٍ جرّب البديل ثم إعادة الحل ثم المعاينة
        Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard token == self.playToken, self.current == track, attempt == self.streamAttempt else { return }
            if self.time < 0.5 {
                self.handleStreamFailure(track: track, token: token, attempt: attempt)
            }
        }
    }

    // فشل البث: البديل التالي في السلسلة، ثم إعادة حلّ مرة واحدة، والمعاينة أخيرًا
    private func handleStreamFailure(track: Track, token: Int, attempt: Int) {
        guard token == playToken, current == track, attempt == streamAttempt,
              handledAttempt != attempt else { return }
        handledAttempt = attempt
        if let bad = currentStreamURL { rejectedStreamURLs.insert(bad.absoluteString) }
        resolveCache[track.trackId] = nil
        if !streamChain.isEmpty {
            let next = streamChain.removeFirst()
            playStream(next.0, track: track, duration: next.1, token: token)
        } else if !reResolveUsed {
            reResolveUsed = true
            loadingFull = true
            loadTask = Task { await self.resolveAndPlay(track, token: token) }
        } else {
            isFull = false; loadingFull = false
            fullError = "علّق البث الكامل، معاينة ٣٠ ثانية"
            playPreview(track)
        }
    }

    func playPreview(_ track: Track) {
        guard let s = track.previewUrl, let url = URL(string: s) else { return }
        let item = AVPlayerItem(url: url)
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.next(auto: true)
            }
        }
        av.replaceCurrentItem(with: item)
        av.volume = volume
        duration = 30
        av.play(); isPlaying = true; time = 0
    }

    // وقت المشغّل الحقيقي الآن — للكلمات إطارًا بإطار بلا تأخير مؤقّت
    func currentTimeNow() -> Double {
        let t = av.currentTime().seconds
        return t.isFinite ? max(t, 0) : time
    }

    func toggle() {
        if isPlaying { av.pause() } else { av.play() }
        isPlaying.toggle()
    }
    func setVolume(_ v: Float) { volume = v; av.volume = v }

    func seek(_ t: Double) {
        av.seek(to: CMTime(seconds: t, preferredTimescale: 600))
        time = t
    }

    func next(auto: Bool = false) {
        if auto {
            guard !advancing else { return }
            advancing = true
        }
        guard let c = current, let i = queue.firstIndex(of: c) else { advancing = false; return }
        if auto && repeatMode == 2 { seek(0); av.play(); isPlaying = true; return }
        var n = i + 1
        if shuffle { n = Int.random(in: 0..<max(queue.count, 1)) }
        if n >= queue.count { if repeatMode == 1 { n = 0 } else { isPlaying = false; return } }
        play(queue[n])
    }

    func previous() {
        guard let c = current, let i = queue.firstIndex(of: c), i > 0 else { seek(0); return }
        play(queue[i - 1])
    }

    func fetchLyrics(_ track: Track) async {
        lyrics = []
        lyricsLoading = true
        defer { if current == track { lyricsLoading = false } }
        // ٠) توقيت كلمات حقيقي (Apple/Musixmatch عبر LyricsPlus) — يركب مع
        // الغناء فعلًا ويبدأ معه لا مع المقدمة الموسيقية
        if let lines = await fetchWordTimedLyrics(track), !lines.isEmpty {
            lyrics = lines; return
        }
        // 1) تطابق دقيق
        var comps = URLComponents(string: "https://lrclib.net/api/get")!
        comps.queryItems = [
            .init(name: "artist_name", value: track.artistName),
            .init(name: "track_name", value: track.trackName),
            .init(name: "album_name", value: track.collectionName ?? ""),
            .init(name: "duration", value: String(Int(track.duration)))
        ]
        if let url = comps.url, let lines = await lyricsFrom(url) { lyrics = lines; return }
        // 2) بحث بديل بلا ألبوم/مدة: أقرب مدة فيها كلمات متزامنة
        var sc = URLComponents(string: "https://lrclib.net/api/search")!
        sc.queryItems = [.init(name: "track_name", value: track.trackName),
                         .init(name: "artist_name", value: track.artistName)]
        if let url = sc.url,
           let (data, _) = try? await URLSession.shared.data(from: url),
           let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            let cands = arr.filter {
                    ($0["syncedLyrics"] as? String)?.isEmpty == false
                        && abs(($0["duration"] as? Double ?? 0) - track.duration) <= 4
                        && !isAlternateVersion(
                            (($0["trackName"] as? String) ?? "") + " "
                                + (($0["albumName"] as? String) ?? ""), track: track)
                }
                .sorted { abs(($0["duration"] as? Double ?? 0) - track.duration)
                        < abs(($1["duration"] as? Double ?? 0) - track.duration) }
            if let best = cands.first, let synced = best["syncedLyrics"] as? String {
                lyrics = parseLRC(synced); return
            }
        }
        // 3) بحث عام بالاسم فقط
        var qc = URLComponents(string: "https://lrclib.net/api/search")!
        qc.queryItems = [.init(name: "q", value: "\(track.artistName) \(track.trackName)")]
        if let url = qc.url,
           let (data, _) = try? await URLSession.shared.data(from: url),
           let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            let cands = arr.filter { item in
                (item["syncedLyrics"] as? String)?.isEmpty == false
                    && abs((item["duration"] as? Double ?? 0) - track.duration) <= 4
                    && !isAlternateVersion(
                        ((item["trackName"] as? String) ?? "") + " "
                            + ((item["albumName"] as? String) ?? ""), track: track)
            }.sorted { a, b in
                abs((a["duration"] as? Double ?? 0) - track.duration)
                    < abs((b["duration"] as? Double ?? 0) - track.duration)
            }
            if let synced = cands.first?["syncedLyrics"] as? String {
                lyrics = parseLRC(synced)
            }
        }
    }

    // LyricsPlus: كلمات بتوقيت كل كلمة/مقطع من Apple Music وغيرها
    private func fetchWordTimedLyrics(_ track: Track) async -> [LyricLine]? {
        var comps = URLComponents(string: "https://lyricsplus.binimum.org/v2/lyrics/get")!
        comps.queryItems = [
            .init(name: "title", value: track.trackName),
            .init(name: "artist", value: track.artistName),
            .init(name: "source", value: "apple,lyricsplus,musixmatch-word,qq,deezer,musixmatch")
        ]
        guard let url = comps.url,
              let (data, resp) = try? await URLSession.shared.data(
                for: URLRequest(url: url, timeoutInterval: 10)),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let arr = obj["lyrics"] as? [[String: Any]], !arr.isEmpty else { return nil }
        // هوية ومدة دقيقة: نسخة مختلفة (ريميكس بمدة قريبة) = توقيت لا يركب
        if let meta = obj["metadata"] as? [String: Any] {
            if let total = meta["totalDuration"] as? String {
                let parts = total.split(separator: ":").compactMap { Double($0) }
                if parts.count == 2, track.duration > 0,
                   abs(parts[0] * 60 + parts[1] - track.duration) > 4 { return nil }
            }
            func norm(_ x: String) -> String {
                x.lowercased().filter { $0.isLetter || $0.isNumber || $0 == " " }
                    .split(separator: " ").joined(separator: " ")
            }
            if let t = meta["title"] as? String, norm(t) != norm(track.trackName),
               isAlternateVersion(t, track: track) { return nil }
            if let a = meta["artist"] as? String {
                let primary = norm(track.artistName).split(separator: " ").first.map(String.init) ?? ""
                if !primary.isEmpty, !norm(a).contains(primary) { return nil }
            }
            if let album = meta["album"] as? String,
               isAlternateVersion(album, track: track) { return nil }
        }
        let lines: [LyricLine] = arr.compactMap { item in
            guard let ms = item["time"] as? Double,
                  let text = item["text"] as? String,
                  !text.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            var words: [LyricWord] = []
            if let syl = item["syllabus"] as? [[String: Any]] {
                for w in syl {
                    guard let wt = w["time"] as? Double,
                          let wd = w["duration"] as? Double,
                          let wx = w["text"] as? String, !wx.isEmpty else { continue }
                    words.append(LyricWord(time: wt / 1000, end: (wt + wd) / 1000, text: wx))
                }
            }
            return LyricLine(time: ms / 1000, text: text, words: words)
        }
        // لا نقبلها إلا إن حملت توقيت كلمات فعليًا في أغلب الأسطر
        let timed = lines.filter { $0.words.count > 1 }.count
        return timed >= max(lines.count / 2, 1) ? lines : nil
    }

    private func lyricsFrom(_ url: URL) async -> [LyricLine]? {
        guard let (data, _) = try? await URLSession.shared.data(from: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let synced = obj["syncedLyrics"] as? String, !synced.isEmpty else { return nil }
        let lines = parseLRC(synced)
        return lines.isEmpty ? nil : lines
    }

    private func parseLRC(_ synced: String) -> [LyricLine] {
        synced.split(separator: "\n").compactMap { raw in
            let s = String(raw)
            guard s.hasPrefix("["), let close = s.firstIndex(of: "]") else { return nil }
            let stamp = s[s.index(after: s.startIndex)..<close]
            let parts = stamp.split(separator: ":")
            guard parts.count == 2, let m = Double(parts[0]), let sec = Double(parts[1]) else { return nil }
            var rest = String(s[s.index(after: close)...])
            // Enhanced LRC: <mm:ss.xx>كلمة — توقيت حقيقي لكل كلمة إن توفر
            var words: [LyricWord] = []
            while let lt = rest.firstIndex(of: "<"), let gt = rest.firstIndex(of: ">"), lt < gt {
                let tag = rest[rest.index(after: lt)..<gt].split(separator: ":")
                let after = String(rest[rest.index(after: gt)...])
                let word = after.split(separator: "<").first.map(String.init) ?? ""
                if tag.count == 2, let wm = Double(tag[0]), let ws = Double(tag[1]),
                   !word.trimmingCharacters(in: .whitespaces).isEmpty {
                    words.append(LyricWord(time: wm * 60 + ws, end: wm * 60 + ws + 1.5, text: word))
                }
                rest = String(rest[..<lt]) + after
            }
            let text = rest.trimmingCharacters(in: .whitespaces)
            for k in words.indices where k + 1 < words.count {
                words[k].end = words[k + 1].time
            }
            return text.isEmpty ? nil : LyricLine(time: m * 60 + sec, text: text, words: words)
        }
    }

    func toggleFavorite(_ t: Track) {
        if favorites.contains(t) { favorites.removeAll { $0 == t } } else { favorites.append(t) }
        save()
    }
    func isFavorite(_ t: Track) -> Bool { favorites.contains(t) }

    func addToPlaylist(_ name: String, _ t: Track) {
        playlists[name, default: []].append(t); save()
    }

    func save() {
        let enc = JSONEncoder()
        UserDefaults.standard.set(try? enc.encode(favorites), forKey: "favorites")
        UserDefaults.standard.set(try? enc.encode(playlists), forKey: "playlists")
    }
    func load() {
        let dec = JSONDecoder()
        if let d = UserDefaults.standard.data(forKey: "favorites"),
           let v = try? dec.decode([Track].self, from: d) { favorites = v }
        if let d = UserDefaults.standard.data(forKey: "playlists"),
           let v = try? dec.decode([String: [Track]].self, from: d) { playlists = v }
    }

    func updateNowPlaying() {
        guard let c = current else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: c.trackName,
            MPMediaItemPropertyArtist: c.artistName,
            MPMediaItemPropertyPlaybackDuration: duration
        ]
    }
}

func searchTracks(_ term: String) async -> [Track] {
    var comps = URLComponents(string: "https://itunes.apple.com/search")!
    comps.queryItems = [.init(name: "term", value: term), .init(name: "media", value: "music"),
                        .init(name: "entity", value: "song"), .init(name: "limit", value: "50"), .init(name: "country", value: "SA")]
    guard let url = comps.url, let (data, _) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 8)),
          let r = try? JSONDecoder().decode(SearchResponse.self, from: data) else { return [] }
    var seen = Set<Int>(); var artists = [String: Int](); var out: [Track] = []
    for t in r.results where t.previewUrl != nil && !seen.contains(t.trackId) {
        if (artists[t.artistName] ?? 0) >= 2 { continue }
        seen.insert(t.trackId); artists[t.artistName, default: 0] += 1; out.append(t)
    }
    return out
}
