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
    // بحثان بالتوازي بدل ثلاثة بالتتابع
    let queries = ["\(track.artistName) \(track.trackName) official audio",
                   "\(track.artistName) \(track.trackName)"]
    return await withTaskGroup(of: [YTMatch].self) { group in
        for q in queries { group.addTask { await searchOnce(q, track: track) } }
        var out: [YTMatch] = []
        for await batch in group {
            for m in batch where !out.contains(where: { $0.videoId == m.videoId }) { out.append(m) }
        }
        return Array(out.prefix(6))
    }
}

private func searchOnce(_ query: String, track: Track) async -> [YTMatch] {
    guard let url = URL(string: "https://www.youtube.com/youtubei/v1/search?prettyPrint=false") else { return [] }
    var req = URLRequest(url: url, timeoutInterval: 5)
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


// استخراج رابط صوت مباشر عبر Innertube بعميل iOS: رابط m4a كامل يُشغَّل بـAVPlayer بلا مشغّل مرئي.
func fetchAudioURL(videoId: String) async -> URL? {
    let clients: [(String, String, String, [String: Any])] = [
        ("IOS", "20.10.4", "5", ["deviceMake": "Apple", "deviceModel": "iPhone16,2",
                                  "osName": "iOS", "osVersion": "18.3.2.22D82"]),
        ("ANDROID_VR", "1.65.10", "28", ["deviceMake": "Oculus", "deviceModel": "Quest 3",
                                          "osName": "Android", "osVersion": "12L", "androidSdkVersion": 32])
    ]
    // العميلان بالتوازي، أول رابط يرجع يفوز
    return await withTaskGroup(of: URL?.self) { group in
        for c in clients { group.addTask { await fetchAudioURL(videoId: videoId, client: c) } }
        for await u in group { if let u { group.cancelAll(); return u } }
        return nil
    }
}

private func fetchAudioURL(videoId: String,
                           client c: (String, String, String, [String: Any])) async -> URL? {
    let (name, version, cid, extra) = c
    guard let url = URL(string: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false") else { return nil }
    var client: [String: Any] = ["clientName": name, "clientVersion": version, "hl": "en", "gl": "US"]
    for (k, v) in extra { client[k] = v }
    var req = URLRequest(url: url, timeoutInterval: 5)
    req.httpMethod = "POST"
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.setValue(cid, forHTTPHeaderField: "X-YouTube-Client-Name")
    req.setValue(version, forHTTPHeaderField: "X-YouTube-Client-Version")
    req.setValue("com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)",
                 forHTTPHeaderField: "User-Agent")
    req.httpBody = try? JSONSerialization.data(withJSONObject: [
        "context": ["client": client], "videoId": videoId])
    guard let (data, _) = try? await URLSession.shared.data(for: req),
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          (root["playabilityStatus"] as? [String: Any])?["status"] as? String == "OK",
          let sd = root["streamingData"] as? [String: Any],
          let formats = sd["adaptiveFormats"] as? [[String: Any]] else { return nil }
    let audio = formats.filter {
        ($0["mimeType"] as? String)?.hasPrefix("audio/mp4") == true && $0["url"] is String
    }.sorted { ($0["bitrate"] as? Int ?? 0) > ($1["bitrate"] as? Int ?? 0) }
    if let best = audio.first, let s = best["url"] as? String { return URL(string: s) }
    return nil
}

// مصدر بديل للأغنية الكاملة: JioSaavn عبر واجهة بحث عامة، رابط m4a مباشر.
func fetchSaavnURL(_ track: Track) async -> URL? {
    var comps = URLComponents(string: "https://jiosaavn-api-privatecvc2.vercel.app/search/songs")!
    comps.queryItems = [.init(name: "query", value: "\(track.artistName) \(track.trackName)")]
    guard let url = comps.url,
          let (data, _) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 5)),
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let d = root["data"] as? [String: Any],
          let results = d["results"] as? [[String: Any]] else { return nil }
    let scored = results.compactMap { r -> (Double, String)? in
        guard let name = r["name"] as? String,
              let links = r["downloadUrl"] as? [[String: Any]],
              let best = links.last, let link = best["link"] as? String else { return nil }
        let dur = Double(r["duration"] as? String ?? "") ?? 0
        var score = abs(dur - track.duration)
        if !name.lowercased().contains(track.trackName.lowercased().prefix(12)) { score += 60 }
        return (score, link)
    }.sorted { $0.0 < $1.0 }
    guard let first = scored.first, first.0 <= 75 else { return nil }
    return URL(string: first.1)
}
