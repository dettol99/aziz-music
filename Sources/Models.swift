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
    private var playToken = 0

    init() {
        load(); setupAudio()
        YTEngine.shared.onTime = { [weak self] t, d in
            guard let self, self.isFull else { return }
            self.time = t; self.duration = d
        }
        YTEngine.shared.onEnded = { [weak self] in
            guard let self, self.isFull else { return }
            self.next(auto: true)
        }
        YTEngine.shared.onError = { [weak self] in
            guard let self, self.isFull, let c = self.current else { return }
            self.isFull = false; self.loadingFull = false
            self.playPreview(c)
        }
    }

    func setupAudio() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.isFull else { return }
                self.time = self.av.currentTime().seconds.isFinite ? self.av.currentTime().seconds : 0
                if let d = self.av.currentItem?.duration.seconds, d.isFinite, d > 0 { self.duration = d }
                if self.duration > 0, self.time >= self.duration - 0.15, self.isPlaying { self.next(auto: true) }
            }
        }
    }

    func play(_ track: Track, in list: [Track] = []) {
        current = track
        if !list.isEmpty { queue = list }
        playToken += 1
        let token = playToken
        isFull = false; loadingFull = true; time = 0
        duration = track.duration > 0 ? track.duration : 30
        Task { await fetchLyrics(track) }
        updateNowPlaying()
        let previewOnly = UserDefaults.standard.string(forKey: "quality") == "معاينة فقط"
        if previewOnly {
            loadingFull = false
            playPreview(track)
            return
        }
        Task {
            let match = await searchYouTube(track)
            guard token == self.playToken, self.current == track else { return }
            self.loadingFull = false
            if let match {
                self.av.pause()
                self.isFull = true
                self.duration = match.duration
                YTEngine.shared.load(videoId: match.videoId)
                YTEngine.shared.setVolume(self.volume)
                self.isPlaying = true
            } else {
                self.playPreview(track)
            }
        }
    }

    func playPreview(_ track: Track) {
        guard let s = track.previewUrl, let url = URL(string: s) else { return }
        av.replaceCurrentItem(with: AVPlayerItem(url: url))
        av.volume = volume
        av.play(); isPlaying = true; time = 0
    }

    func toggle() {
        if isFull {
            if isPlaying { YTEngine.shared.pause() } else { YTEngine.shared.play() }
        } else {
            if isPlaying { av.pause() } else { av.play() }
        }
        isPlaying.toggle()
    }

    func seek(_ t: Double) {
        if isFull { YTEngine.shared.seek(t) }
        else { av.seek(to: CMTime(seconds: t, preferredTimescale: 600)) }
        time = t
    }

    func next(auto: Bool = false) {
        guard let c = current, let i = queue.firstIndex(of: c) else { return }
        if auto && repeatMode == 2 { seek(0); if isFull { YTEngine.shared.play() } else { av.play() }; isPlaying = true; return }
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
        var comps = URLComponents(string: "https://lrclib.net/api/get")!
        comps.queryItems = [
            .init(name: "artist_name", value: track.artistName),
            .init(name: "track_name", value: track.trackName),
            .init(name: "album_name", value: track.collectionName ?? ""),
            .init(name: "duration", value: String(Int(track.duration)))
        ]
        guard let url = comps.url,
              let (data, _) = try? await URLSession.shared.data(from: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let synced = obj["syncedLyrics"] as? String else { return }
        lyrics = synced.split(separator: "\n").compactMap { line in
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
    guard let url = comps.url, let (data, _) = try? await URLSession.shared.data(from: url),
          let r = try? JSONDecoder().decode(SearchResponse.self, from: data) else { return [] }
    var seen = Set<Int>(); var artists = [String: Int](); var out: [Track] = []
    for t in r.results where t.previewUrl != nil && !seen.contains(t.trackId) {
        if (artists[t.artistName] ?? 0) >= 2 { continue }
        seen.insert(t.trackId); artists[t.artistName, default: 0] += 1; out.append(t)
    }
    return out
}
