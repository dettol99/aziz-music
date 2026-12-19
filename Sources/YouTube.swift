import Foundation
import SwiftUI

struct YTMatch {
    let videoId: String
    let title: String
    let duration: Double
}

// Search YouTube via the public Innertube endpoint (no API key) and pick
// the video whose duration best matches the track.
func searchYouTube(_ track: Track) async -> [YTMatch] {
    var out: [YTMatch] = []
    for query in ["\(track.artistName) \(track.trackName) official audio",
                  "\(track.artistName) \(track.trackName) audio",
                  "\(track.artistName) \(track.trackName)"] {
        for m in await searchOnce(query, track: track) where !out.contains(where: { $0.videoId == m.videoId }) {
            out.append(m)
        }
        if out.count >= 6 { break }
    }
    return Array(out.prefix(6))
}

private func searchOnce(_ query: String, track: Track) async -> [YTMatch] {
    guard let url = URL(string: "https://www.youtube.com/youtubei/v1/search?prettyPrint=false") else { return [] }
    var req = URLRequest(url: url)
    req.httpMethod = "POST"
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    let body: [String: Any] = [
        "context": ["client": ["clientName": "WEB", "clientVersion": "2.20241201.00.00"]],
        "query": query
    ]
    req.httpBody = try? JSONSerialization.data(withJSONObject: body)
    guard let (data, _) = try? await URLSession.shared.data(for: req),
          let root = try? JSONSerialization.jsonObject(with: data) else { return [] }
    var found: [YTMatch] = []
    collectVideos(root, into: &found)
    guard !found.isEmpty else { return [] }
    let target = track.duration
    let scored = found.map { m -> (YTMatch, Double) in
        var score = abs(m.duration - target)
        let t = m.title.lowercased()
        if t.contains("official audio") { score -= 15 }
        if t.contains("topic") { score -= 20 }
        if t.contains("official video") || t.contains("official music video") { score += 15 }
        if t.contains("lyrics") || t.contains("live") || t.contains("cover") || t.contains("remix") { score += 20 }
        return (m, score)
    }.sorted { $0.1 < $1.1 }
    return scored.filter { target == 0 || abs($0.0.duration - target) <= 45 }.map { $0.0 }
}

private func collectVideos(_ node: Any, into found: inout [YTMatch]) {
    if let dict = node as? [String: Any] {
        if let vr = dict["videoRenderer"] as? [String: Any],
           let vid = vr["videoId"] as? String {
            let title = ((vr["title"] as? [String: Any])?["runs"] as? [[String: Any]])?.first?["text"] as? String ?? ""
            let owner = ((vr["ownerText"] as? [String: Any])?["runs"] as? [[String: Any]])?.first?["text"] as? String ?? ""
            let lenText = (vr["lengthText"] as? [String: Any])?["simpleText"] as? String ?? ""
            let parts = lenText.split(separator: ":").compactMap { Double($0) }
            var dur = 0.0
            for p in parts { dur = dur * 60 + p }
            if dur > 0 { found.append(YTMatch(videoId: vid, title: title + " | " + owner, duration: dur)) }
        }
        for v in dict.values { collectVideos(v, into: &found) }
    } else if let arr = node as? [Any] {
        for v in arr { collectVideos(v, into: &found) }
    }
}

