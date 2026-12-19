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

struct LyricLine: Identifiable {
    let id = UUID()
    let time: Double
    let text: String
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

    init() {
        load(); setupAudio()
    }

    func setupAudio() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.time = self.av.currentTime().seconds.isFinite ? self.av.currentTime().seconds : 0
                if let d = self.av.currentItem?.duration.seconds, d.isFinite, d > 0 { self.duration = d }
                if self.loadingFull, self.time > 0.3 { self.loadingFull = false }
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

    // يوتيوب (VISIONOS+HLS) وSaavn بالتوازي بمهلة قصوى ٨ ثوانٍ؛
    // التفضيل: HLS ثم رابط الصوت المباشر ثم Saavn ثم المعاينة أخيرًا بشارة واضحة.
    private func resolveAndPlay(_ track: Track, token: Int) async {
        struct Resolved { let chain: [(URL, Double)]; let isYouTube: Bool; let timeout: Bool; var tick = false }
        let results: [Resolved] = await withTaskGroup(of: Resolved.self) { group in
            group.addTask {
                if let u = await fetchSaavnURL(track) {
                    return Resolved(chain: [(u, track.duration)], isYouTube: false, timeout: false)
                }
                return Resolved(chain: [], isYouTube: false, timeout: false)
            }
            group.addTask {
                let cands = await searchYouTube(track)
                let top = Array(cands.prefix(3))
                let found: [(Int, YouTubeStream, Double)] = await withTaskGroup(
                    of: (Int, YouTubeStream, Double)?.self) { inner in
                    for (i, c) in top.enumerated() {
                        inner.addTask {
                            if let st = await fetchYouTubeStream(videoId: c.videoId) {
                                return (i, st, c.duration)
                            }
                            return nil
                        }
                    }
                    var out: [(Int, YouTubeStream, Double)] = []
                    for await r in inner { if let r { out.append(r) } }
                    return out.sorted { $0.0 < $1.0 }
                }
                if let best = found.first {
                    var chain: [(URL, Double)] = []
                    if let hls = best.1.hls { chain.append((hls, best.2)) }
                    if let audio = best.1.audio { chain.append((audio, best.2)) }
                    return Resolved(chain: chain, isYouTube: true, timeout: false)
                }
                return Resolved(chain: [], isYouTube: true, timeout: false)
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                return Resolved(chain: [], isYouTube: false, timeout: true)
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                return Resolved(chain: [], isYouTube: false, timeout: false, tick: true)
            }
            var got: [Resolved] = []
            for await r in group {
                if r.timeout { group.cancelAll(); break }
                if r.tick {
                    // بعد ٣ ثوانٍ: إن عندنا مصدر جاهز نبدأ فورًا ولا ننتظر الثاني
                    if got.contains(where: { !$0.chain.isEmpty }) { group.cancelAll(); break }
                    continue
                }
                got.append(r)
                if got.count >= 2 { group.cancelAll(); break }
            }
            return got
        }
        guard token == playToken, current == track, !Task.isCancelled else { return }
        let yt = results.first { $0.isYouTube }?.chain ?? []
        let saavn = results.first { !$0.isYouTube }?.chain ?? []
        var chain = yt + saavn
        // فحص أول رابط بطلب صغير قبل إعلان «كاملة»؛ الفاشل يُحذف ونجرّب التالي
        while let first = chain.first {
            if await probeStream(first.0) { break }
            chain.removeFirst()
            guard token == playToken, current == track else { return }
        }
        guard let first = chain.first else {
            isFull = false; loadingFull = false
            fullError = "ما لقينا نسخة كاملة، معاينة ٣٠ ثانية"
            playPreview(track)
            return
        }
        streamChain = Array(chain.dropFirst())
        playStream(first.0, track: track, duration: first.1, token: token)
    }

    private func playStream(_ url: URL, track: Track, duration: Double, token: Int) {
        streamAttempt += 1
        let attempt = streamAttempt
        let item = AVPlayerItem(url: url)
        item.preferredForwardBufferDuration = 4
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
            try? await Task.sleep(nanoseconds: 7_000_000_000)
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
            let cands = arr.filter { ($0["syncedLyrics"] as? String)?.isEmpty == false }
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
           let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
           let best = arr.first(where: { ($0["syncedLyrics"] as? String)?.isEmpty == false }),
           let synced = best["syncedLyrics"] as? String {
            lyrics = parseLRC(synced)
        }
    }

    private func lyricsFrom(_ url: URL) async -> [LyricLine]? {
        guard let (data, _) = try? await URLSession.shared.data(from: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let synced = obj["syncedLyrics"] as? String, !synced.isEmpty else { return nil }
        let lines = parseLRC(synced)
        return lines.isEmpty ? nil : lines
    }

    private func parseLRC(_ synced: String) -> [LyricLine] {
        synced.split(separator: "\n").compactMap { line in
            let s = String(line)
            guard s.hasPrefix("["), let close = s.firstIndex(of: "]") else { return nil }
            let stamp = s[s.index(after: s.startIndex)..<close]
            let parts = stamp.split(separator: ":")
            guard parts.count == 2, let m = Double(parts[0]), let sec = Double(parts[1]) else { return nil }
            let text = String(s[s.index(after: close)...]).trimmingCharacters(in: .whitespaces)
            return text.isEmpty ? nil : LyricLine(time: m * 60 + sec, text: text)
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
