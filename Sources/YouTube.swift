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
    private var ready = false
    private var pending: String?
    private var pollTimer: Timer?

    override init() {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 180), configuration: config)
        super.init()
        webView.configuration.userContentController.add(self, name: "yt")
        webView.scrollView.isScrollEnabled = false
        let html = """
        <!DOCTYPE html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">
        <style>html,body{margin:0;padding:0;background:#000;overflow:hidden}#p{width:100vw;height:100vh}</style></head>
        <body><div id="p"></div>
        <script src="https://www.youtube.com/iframe_api"></script>
        <script>
        var player;
        function onYouTubeIframeAPIReady(){
          player = new YT.Player('p',{width:'100%',height:'100%',
            playerVars:{playsinline:1,controls:1,rel:0,modestbranding:1,autoplay:1,mute:1,origin:'https://www.youtube.com'},
            events:{onReady:function(){window.webkit.messageHandlers.yt.postMessage({type:'ready'})},
                    onStateChange:function(e){window.webkit.messageHandlers.yt.postMessage({type:'state',state:e.data})},
                    onError:function(e){window.webkit.messageHandlers.yt.postMessage({type:'error',code:e.data})}}});
        }
        function load(id){ if(player&&player.loadVideoById){player.mute();player.loadVideoById(id);player.playVideo();} }
        function play(){ if(player)player.playVideo(); }
        function pause(){ if(player)player.pauseVideo(); }
        function seek(t){ if(player)player.seekTo(t,true); }
        function vol(v){ if(player){player.unMute();player.setVolume(v);} }
        function info(){ if(!player||!player.getCurrentTime)return null;
          return {t:player.getCurrentTime(),d:player.getDuration()}; }
        </script></body></html>
        """
        webView.loadHTMLString(html, baseURL: URL(string: "https://www.youtube.com"))
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
    }

    func load(videoId: String) {
        if ready { webView.evaluateJavaScript("load('\(videoId)')") }
        else { pending = videoId }
    }
    func play() { webView.evaluateJavaScript("play()") }
    func pause() { webView.evaluateJavaScript("pause()") }
    func seek(_ t: Double) { webView.evaluateJavaScript("seek(\(t))") }
    func setVolume(_ v: Float) { webView.evaluateJavaScript("vol(\(Int(v * 100)))") }

    private func poll() {
        webView.evaluateJavaScript("info()") { [weak self] result, _ in
            guard let self, let dict = result as? [String: Any],
                  let t = dict["t"] as? Double, let d = dict["d"] as? Double, d > 0 else { return }
            Task { @MainActor in self.onTime?(t, d) }
        }
    }

    nonisolated func userContentController(_ controller: WKUserContentController,
                                           didReceive message: WKScriptMessage) {
        guard let dict = message.body as? [String: Any],
              let type = dict["type"] as? String else { return }
        Task { @MainActor in
            switch type {
            case "ready":
                self.ready = true
                if let v = self.pending { self.pending = nil; self.load(videoId: v) }
            case "state":
                if (dict["state"] as? Int) == 0 { self.onEnded?() }
                if (dict["state"] as? Int) == 1 { self.onPlaying?() }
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
