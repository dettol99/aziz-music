import Foundation
import WebKit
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

@MainActor
final class YTEngine: NSObject, ObservableObject, WKScriptMessageHandler {
    static let shared = YTEngine()
    let webView: WKWebView
    var onTime: ((Double, Double) -> Void)?
    var onEnded: (() -> Void)?
    var onError: (() -> Void)?
    var onPlaying: (() -> Void)?
    private var currentId: String?

    override init() {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        let script = WKUserScript(source: """
        setInterval(function(){
          var v=document.querySelector('video');
          if(v&&v.duration>0){
            window.webkit.messageHandlers.yt.postMessage({type:'time',t:v.currentTime,d:v.duration,paused:v.paused});
            if(!v.paused&&!window.__playing){window.__playing=true;
              window.webkit.messageHandlers.yt.postMessage({type:'playing'});}
          }
        },250);
        setInterval(function(){
          var t=document.body?document.body.innerText:'';
          if((t.indexOf('unavailable')>=0||t.indexOf('Error code')>=0||t.indexOf('152')>=0)&&!window.__err){
            window.__err=true;
            window.webkit.messageHandlers.yt.postMessage({type:'error'});}
        },500);
        document.addEventListener('ended',function(){
          window.webkit.messageHandlers.yt.postMessage({type:'ended'});},true);
        """, injectionTime: .atDocumentEnd, forMainFrameOnly: false)
        config.userContentController.addUserScript(script)
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 180), configuration: config)
        super.init()
        webView.configuration.userContentController.add(self, name: "yt")
        webView.scrollView.isScrollEnabled = false
        webView.customUserAgent = "Mozilla/5.0 (iPad; CPU OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
    }

    func load(videoId: String) {
        currentId = videoId
        guard let url = URL(string: "https://www.youtube-nocookie.com/embed/\(videoId)?autoplay=1&playsinline=1&controls=1&rel=0&modestbranding=1") else { return }
        var req = URLRequest(url: url)
        req.setValue("https://www.youtube.com/", forHTTPHeaderField: "Referer")
        webView.load(req)
    }
    func play() { webView.evaluateJavaScript("document.querySelector('video')?.play()") }
    func pause() { webView.evaluateJavaScript("document.querySelector('video')?.pause()") }
    func seek(_ t: Double) { webView.evaluateJavaScript("var v=document.querySelector('video'); if(v)v.currentTime=\(t);") }
    func setVolume(_ v: Float) { webView.evaluateJavaScript("var v=document.querySelector('video'); if(v)v.volume=\(v);") }

    nonisolated func userContentController(_ controller: WKUserContentController,
                                           didReceive message: WKScriptMessage) {
        guard let dict = message.body as? [String: Any],
              let type = dict["type"] as? String else { return }
        Task { @MainActor in
            switch type {
            case "time":
                if let t = dict["t"] as? Double, let d = dict["d"] as? Double, d > 0 {
                    self.onTime?(t, d)
                }
            case "playing": self.onPlaying?()
            case "ended": self.onEnded?()
            case "error": self.onError?()
            default: break
            }
        }
    }
}

struct YTView: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView { YTEngine.shared.webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
