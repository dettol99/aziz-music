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
    // البحثان بالتوازي لا بالتتابع: التتابع كان يضاعف زمن الجلب عند فشل
    // الأول (Adele تأخرت ~16 ثانية)، والثاني يجلب الرسمي من قناة الفنان
    async let a = searchOnce("\(track.artistName) \(track.trackName) official audio -karaoke -instrumental", track: track)
    async let b = searchOnce("\(track.artistName) \(track.trackName) -karaoke -instrumental", track: track)
    let (first, second) = await (a, b)
    var seen = Set<String>(); var merged: [YTMatch] = []
    for m in first + second where !seen.contains(m.videoId) {
        seen.insert(m.videoId); merged.append(m)
    }
    if merged.isEmpty {
        // احتياط أخير بتسامح مدة أوسع للرسمي فقط (نتائج البحث تختلف بالمنطقة)
        merged = await searchOnce("\(track.trackName) \(track.artistName) topic",
                                  track: track, tolerance: 10)
    }
    // الأقرب مدة والأكثر رسمية أولًا (الترتيب داخل كل بحث محفوظ بالدرجة)
    return merged.sorted { score($0, track: track) < score($1, track: track) }
}

private func score(_ m: YTMatch, track: Track) -> Double {
    var s = abs(m.duration - track.duration)
    let t = m.title.lowercased()
    if t.contains("official audio") { s -= 15 }
    if t.contains("topic") { s -= 20 }
    if t.contains("official video") || t.contains("official music video") { s -= 10 }
    if t.contains("| " + track.artistName.lowercased()) { s -= 25 } // قناة الفنان نفسه
    if t.contains("lyrics") { s += 20 }
    return s
}


// استبعاد الكاريوكي/الموسيقى فقط نهائيًا من أي مصدر (يوتيوب وSaavn):
// عنوان أو قناة/فنان فيه كلمات كاريوكي = مرفوض، إلا إن كانت الأغنية نفسها كذلك.
func isKaraokeOrInstrumental(_ text: String, track: Track) -> Bool {
    let t = text.lowercased()
    let own = (track.trackName + " " + (track.collectionName ?? "")).lowercased()
    let keywords = ["karaoke", "instrumental", "no vocals", "without vocals",
                    "vocal removed", "off vocal", "minus one", "backing track",
                    "sing along", "sing-along", "piano karaoke", "guitar karaoke",
                    "كاريوكي", "بدون غناء", "موسيقى فقط", "نسخة موسيقية"]
    return keywords.contains { t.contains($0) && !own.contains($0) }
}

// نسخة مختلفة الترتيب عن الأصلية (ريميكس/مسرّعة/حية/كفر...) = كلمات لا تركب
// حتى لو تطابقت المدة (مثال Ride It: ريميكس David Puentez مدته 158 مقابل
// الأصلية 157.6 فكان يفوز بالمطابقة). تُرفض إلا إن كانت الأغنية نفسها كذلك.
func isAlternateVersion(_ text: String, track: Track) -> Bool {
    let t = text.lowercased()
    let own = track.trackName.lowercased()
    let keywords = ["remix", "remixed", "sped up", "slowed", "reverb", "nightcore",
                    "extended mix", "extended version", "radio edit", "club mix",
                    "dance mix", "acoustic", "unplugged", "live at", "live version",
                    "(live)", "cover", "tribute", "emulation", "8-bit", "16-bit",
                    "originally performed", "in the style of", "mashup", "bootleg",
                    "alternate", "demo version", "bass boosted", "8d audio",
                    "piano version", "guitar version", "karaoke version",
                    "432hz", "432 hz", "pitched", "high pitched", "low pitched",
                    "chipmunk", "deep voice", "screwed", "chopped",
                    "ريمكس", "نسخة حية", "مسرعة", "مبطأة"]
    return keywords.contains { t.contains($0) && !own.contains($0) }
}

private func searchOnce(_ query: String, track: Track, tolerance: Double = 3) async -> [YTMatch] {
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
    let clean = found.filter {
        !isKaraokeOrInstrumental($0.title, track: track)
            && !isAlternateVersion($0.title, track: track)
    }
    let scored = clean.map { ($0, score($0, track: track)) }
        .sorted { $0.1 < $1.1 }
    // مدة دقيقة: ±3 ثوانٍ عمومًا، وحتى ±6 فقط لقناة Topic/الصوت الرسمي
    // (نسخة بترتيب مختلف قد تطابق المدة تقريبًا وتفسد تركيب الكلمات)
    return scored.filter { m, _ in
        guard target > 0 else { return false }
        let diff = abs(m.duration - target)
        let t = m.title.lowercased()
        return diff <= tolerance || (diff <= tolerance + 3 && (t.contains("topic") || t.contains("official audio")
            || t.contains("| " + track.artistName.lowercased())))
    }.map { $0.0 }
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


// الأغنية الكاملة عبر عميل VISIONOS + visitorData: يرجع hlsManifestUrl
// يشغّله AVPlayer بمقاطع صغيرة، ورابط صوت مباشر احتياطًا من نفس الرد.
// (عميلا IOS/ANDROID_VR أُزيلا: الأول يرد 403 عند البث المفتوح والثاني LOGIN_REQUIRED.)

struct YouTubeStream {
    let hls: URL?
    let audio: URL?
}

// visitorData يُجلب من sw.js_data ويُحفظ ~12 ساعة؛ بدونه يرد VISIONOS بـLOGIN_REQUIRED.
enum VisitorData {
    static func get(forceRefresh: Bool = false) async -> String? {
        let defaults = UserDefaults.standard
        if !forceRefresh,
           let cached = defaults.string(forKey: "visitorData"),
           let date = defaults.object(forKey: "visitorDataDate") as? Date,
           Date().timeIntervalSince(date) < 12 * 3600 {
            return cached
        }
        guard let url = URL(string: "https://www.youtube.com/sw.js_data"),
              let (data, _) = try? await URLSession.shared.data(
                  for: URLRequest(url: url, timeoutInterval: 5)),
              let text = String(data: data, encoding: .utf8) else { return nil }
        let jsonText = text.hasPrefix(")]}'") ? String(text.drop(while: { $0 != "\n" }).dropFirst()) : text
        guard let jsonData = jsonText.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: jsonData) else { return nil }
        func at(_ node: Any?, _ i: Int) -> Any? { (node as? [Any])?[safe: i] }
        var vd = at(at(at(at(root, 0), 2), 0), 0).flatMap { at($0, 13) } as? String
        if vd == nil { vd = at(at(at(root, 0), 2), 6) as? String }
        if vd == nil { vd = findVisitorData(root) }
        guard let vd, vd.count > 50 else { return nil }
        defaults.set(vd, forKey: "visitorData")
        defaults.set(Date(), forKey: "visitorDataDate")
        return vd
    }

    private static func findVisitorData(_ node: Any) -> String? {
        if let s = node as? String, s.hasPrefix("Cgt"), s.count > 50 { return s }
        if let arr = node as? [Any] {
            for v in arr { if let hit = findVisitorData(v) { return hit } }
        }
        return nil
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

private enum PlayerReply {
    case ok(YouTubeStream)
    case loginRequired
    case failed
}

func fetchYouTubeStream(videoId: String, expectedDuration: Double) async -> YouTubeStream? {
    guard let vd = await VisitorData.get() else { return nil }
    switch await playerRequest(videoId: videoId, visitorData: vd,
                               expectedDuration: expectedDuration) {
    case .ok(let stream): return stream
    case .failed: return nil
    case .loginRequired:
        // تجديد visitorData وإعادة محاولة مرة واحدة
        guard let fresh = await VisitorData.get(forceRefresh: true),
              case .ok(let stream) = await playerRequest(videoId: videoId, visitorData: fresh,
                                                         expectedDuration: expectedDuration)
        else { return nil }
        return stream
    }
}

private func playerRequest(videoId: String, visitorData vd: String,
                           expectedDuration: Double) async -> PlayerReply {
    guard let url = URL(string: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false") else { return .failed }
    var req = URLRequest(url: url, timeoutInterval: 5)
    req.httpMethod = "POST"
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.setValue("101", forHTTPHeaderField: "X-YouTube-Client-Name")
    req.setValue("1.02", forHTTPHeaderField: "X-YouTube-Client-Version")
    req.setValue(vd, forHTTPHeaderField: "X-Goog-Visitor-Id")
    req.setValue("com.google.ios.youtube/1.02 (RealityDevice14,1; U; CPU visionOS 2_0 like Mac OS X;)",
                 forHTTPHeaderField: "User-Agent")
    let client: [String: Any] = [
        "clientName": "VISIONOS", "clientVersion": "1.02", "hl": "en", "gl": "US",
        "visitorData": vd, "deviceMake": "Apple", "deviceModel": "RealityDevice14,1",
        "osName": "visionOS", "osVersion": "2.0"
    ]
    req.httpBody = try? JSONSerialization.data(withJSONObject: [
        "context": ["client": client],
        "videoId": videoId,
        "playbackContext": ["contentPlaybackContext": ["html5Preference": "HTML5_PREF_WANTS"]]
    ])
    guard let (data, _) = try? await URLSession.shared.data(for: req),
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return .failed }
    let status = (root["playabilityStatus"] as? [String: Any])?["status"] as? String
    if status == "LOGIN_REQUIRED" { return .loginRequired }
    guard status == "OK", let sd = root["streamingData"] as? [String: Any] else { return .failed }
    // طول الفيديو الحقيقي من رد المشغّل نفسه: مدة البحث قد تكذب (Adele
    // ظهرت 4:45 بالبحث وبثّها 9:29 فتكررت الأغنية) — أي انحراف كبير مرفوض
    if expectedDuration > 0,
       let lenText = (root["videoDetails"] as? [String: Any])?["lengthSeconds"] as? String,
       let len = Double(lenText), abs(len - expectedDuration) > 8 {
        return .failed
    }
    let hls = (sd["hlsManifestUrl"] as? String).flatMap(URL.init(string:))
    let formats = sd["adaptiveFormats"] as? [[String: Any]] ?? []
    let audio = formats.filter {
        ($0["mimeType"] as? String)?.hasPrefix("audio/mp4") == true && $0["url"] is String
    }.sorted { ($0["bitrate"] as? Int ?? 0) > ($1["bitrate"] as? Int ?? 0) }
    let audioURL = (audio.first?["url"] as? String).flatMap(URL.init(string:))
    if hls == nil && audioURL == nil { return .failed }
    return .ok(YouTubeStream(hls: hls, audio: audioURL))
}

// فحص الرابط بطلب صغير قبل إعلان «كاملة» حتى لا يعلّق AVPlayer عند أول قراءة.
func probeStream(_ url: URL) async -> Bool {
    var req = URLRequest(url: url, timeoutInterval: 4)
    req.setValue("bytes=0-2047", forHTTPHeaderField: "Range")
    guard let (_, resp) = try? await URLSession.shared.data(for: req),
          let http = resp as? HTTPURLResponse else { return false }
    return http.statusCode == 200 || http.statusCode == 206
}

// مصدر بديل للأغنية الكاملة: JioSaavn عبر واجهة بحث عامة، رابط m4a مباشر.
func fetchSaavnURL(_ track: Track) async -> URL? {
    // بحث بالفنان والعنوان، ثم بالعنوان وحده: بعض الأغاني الأصلية (Adele)
    // لا تظهر إلا بالعنوان، والفلترة الصارمة تحت تحمي من الكفر/الكاريوكي
    for query in ["\(track.artistName) \(track.trackName)", track.trackName] {
        if let u = await fetchSaavnOnce(query, track: track) { return u }
    }
    return nil
}

private func fetchSaavnOnce(_ query: String, track: Track) async -> URL? {
    var comps = URLComponents(string: "https://jiosaavn-api-privatecvc2.vercel.app/search/songs")!
    comps.queryItems = [.init(name: "query", value: query)]
    guard let url = comps.url,
          let (data, _) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 5)),
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let d = root["data"] as? [String: Any],
          let results = d["results"] as? [[String: Any]] else { return nil }
    let scored = results.compactMap { r -> (Double, String)? in
        guard let name = r["name"] as? String,
              let links = r["downloadUrl"] as? [[String: Any]],
              let link = (links.first { ($0["quality"] as? String) == "160kbps" } ?? links.last)?["link"] as? String
        else { return nil }
        let album = (r["album"] as? [String: Any])?["name"] as? String ?? ""
        let artists = ((r["artists"] as? [String: Any])?["primary"] as? [[String: Any]] ?? [])
            .compactMap { $0["name"] as? String }.joined(separator: " ")
        let label = name + " " + album + " " + artists
        guard !isKaraokeOrInstrumental(label, track: track),
              !isAlternateVersion(label, track: track) else { return nil }
        // الاسم يجب أن يطابق اسم الأغنية نفسه (لا نسخة بعنوان ممتد)
        func norm(_ x: String) -> String {
            x.lowercased().filter { $0.isLetter || $0.isNumber || $0 == " " }
                .split(separator: " ").joined(separator: " ")
        }
        let nName = norm(name), nTrack = norm(track.trackName)
        guard nName == nTrack || nName.hasPrefix(nTrack + " feat")
                || nName.hasPrefix(nTrack + " featuring") else { return nil }
        let dur = Double(r["duration"] as? String ?? "") ?? 0
        // مدة دقيقة ±4 ثوانٍ ومدة مجهولة مرفوضة
        guard dur > 0, abs(dur - track.duration) <= 4 else { return nil }
        return (abs(dur - track.duration), link)
    }.sorted { $0.0 < $1.0 }
    guard let first = scored.first else { return nil }
    return URL(string: first.1)
}
