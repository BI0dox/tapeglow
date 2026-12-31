// Temporary check: can a web view read local video through a private address, seek in it and use its pictures?
import AVFoundation
import WebKit

func makeVideo(_ codec: AVVideoCodecType, _ url: URL) async throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: codec, AVVideoWidthKey: 768, AVVideoHeightKey: 576])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 768, kCVPixelBufferHeightKey as String: 576])
    writer.add(input); writer.startWriting(); writer.startSession(atSourceTime: .zero)
    for i in 0..<500 {
        while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
        CVPixelBufferLockBaseAddress(buffer!, [])
        let p = CVPixelBufferGetBaseAddress(buffer!)!.assumingMemoryBound(to: UInt32.self)
        let n = CVPixelBufferGetBytesPerRow(buffer!) / 4 * 576
        for k in 0..<n { p[k] = i < 250 ? 0xFFFF2010 : 0xFF10C020 }
        CVPixelBufferUnlockBaseAddress(buffer!, [])
        adaptor.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 25))
    }
    input.markAsFinished(); await writer.finishWriting()
}

final class Handler: NSObject, WKURLSchemeHandler, WKScriptMessageHandler {
    var files: [String: URL] = [:]
    var stopped = Set<ObjectIdentifier>()
    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        let url = task.request.url!
        if url.path == "/index.html" {
            task.didReceive(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "text/html"])!)
            task.didReceive(Data(page.utf8)); task.didFinish(); return
        }
        guard let file = files[url.path], let handle = try? FileHandle(forReadingFrom: file) else { task.didFailWithError(URLError(.fileDoesNotExist)); return }
        let size = Int(try! handle.seekToEnd())
        let range = task.request.value(forHTTPHeaderField: "Range")
        print("REQUEST", url.path, range ?? "no range", "size", size)
        var from = 0, to = size - 1
        if let parts = range?.replacingOccurrences(of: "bytes=", with: "").split(separator: "-", omittingEmptySubsequences: false), let a = Int(parts[0]) { from = a; if parts.count > 1, let b = Int(parts[1]) { to = min(b, size - 1) } }
        var headers = ["Content-Type": "video/quicktime", "Accept-Ranges": "bytes", "Content-Length": "\(to - from + 1)", "Access-Control-Allow-Origin": "*"]
        if range != nil { headers["Content-Range"] = "bytes \(from)-\(to)/\(size)" }
        task.didReceive(HTTPURLResponse(url: url, statusCode: range == nil ? 200 : 206, httpVersion: "HTTP/1.1", headerFields: headers)!)
        try! handle.seek(toOffset: UInt64(from))
        task.didReceive(handle.readData(ofLength: to - from + 1)); task.didFinish()
    }
    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) { stopped.insert(ObjectIdentifier(task)) }
    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        print("RESULT", message.body)
        if "\(message.body)" == "end" { exit(0) }
    }
}
let page = #"""
<!DOCTYPE html><canvas id=c width=64 height=64></canvas><script>
const say=x=>webkit.messageHandlers.log.postMessage(String(x));
addEventListener('error',e=>say('error '+e.message));
const wait=(v,n)=>new Promise((r,x)=>{v.addEventListener(n,r,{once:true});v.addEventListener('error',()=>x('media error '+v.error?.code+' '+v.error?.message),{once:true});setTimeout(()=>x('timeout '+n+' ready '+v.readyState),12000)});
(async()=>{const gl=document.createElement('canvas').getContext('webgl2');say('webgl2 '+!!gl+' '+(gl&&gl.getParameter(gl.RENDERER)));
let n=0,t0=performance.now();await new Promise(r=>{const f=()=>++n<60?requestAnimationFrame(f):r();f()});say('frames per second '+(60000/(performance.now()-t0)).toFixed(0));
const g=document.getElementById('c').getContext('2d',{willReadFrequently:true});
const T=async(l,f)=>{try{say(l+': '+await f())}catch(e){say(l+' FAILED '+e+' line '+e.line)}};
await T('plain 2d',()=>{g.fillStyle='#123456';g.fillRect(0,0,64,64);return [...g.getImageData(32,32,1,1).data]});
const fb=gl.createFramebuffer(),tx=gl.createTexture();
const glpx=v=>{gl.bindTexture(gl.TEXTURE_2D,tx);gl.texImage2D(gl.TEXTURE_2D,0,gl.RGBA,gl.RGBA,gl.UNSIGNED_BYTE,v);const e=gl.getError();gl.bindFramebuffer(gl.FRAMEBUFFER,fb);gl.framebufferTexture2D(gl.FRAMEBUFFER,gl.COLOR_ATTACHMENT0,gl.TEXTURE_2D,tx,0);const o=new Uint8Array(4);gl.readPixels(32,32,1,1,gl.RGBA,gl.UNSIGNED_BYTE,o);return [...o]+' err '+e};
for(const name of ['h264','hevc'])for(const mode of ['muted','sound']){const v=document.createElement('video'),l=name+' '+mode;v.crossOrigin='anonymous';v.muted=mode=='muted';v.playsInline=true;v.src='/'+name+'.mov';
await T(l+' load',async()=>{v.load();await wait(v,'loadeddata');return v.readyState+' '+v.videoWidth+'x'+v.videoHeight+' '+v.duration});
await T(l+' play',async()=>{await v.play();await new Promise(r=>setTimeout(r,1200));return v.currentTime+' paused '+v.paused});
await T(l+' webgl',()=>glpx(v));
await T(l+' draw',()=>{g.drawImage(v,0,0,64,64);return 'ok'});
await T(l+' read',()=>[...g.getImageData(32,32,1,1).data]);
await T(l+' seek',async()=>{const w=wait(v,'seeked');v.currentTime=15;await w;return v.currentTime});
await T(l+' webgl after',()=>glpx(v));
await T(l+' bitmap',async()=>{const b=await createImageBitmap(v);return b.width});
v.pause()}
say('storage '+(()=>{try{localStorage.setItem('a','1');return localStorage.getItem('a')}catch(e){return e}})());say('end')})();
</script>
"""#
setvbuf(stdout, nil, _IONBF, 0)
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let handler = Handler()
var window: NSWindow!
Task { @MainActor in
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    for (codec, name) in [(AVVideoCodecType.h264, "h264"), (.hevc, "hevc")] {
        let url = dir.appendingPathComponent("\(name).mov")
        try await makeVideo(codec, url); handler.files["/\(name).mov"] = url
    }
    let configuration = WKWebViewConfiguration()
    configuration.setURLSchemeHandler(handler, forURLScheme: "tapeglow")
    configuration.userContentController.add(handler, name: "log")
    configuration.mediaTypesRequiringUserActionForPlayback = []
    let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
    window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
    window.contentView = view; window.makeKeyAndOrderFront(nil); app.activate(ignoringOtherApps: true)
    view.load(URLRequest(url: URL(string: "tapeglow://app/index.html")!))
}
DispatchQueue.main.asyncAfter(deadline: .now() + 120) { print("RESULT gave up"); exit(1) }
app.run()
