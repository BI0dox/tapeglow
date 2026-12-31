import WebKit
setvbuf(stdout, nil, _IONBF, 0)
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let page = """
<body style="background:#174a50;color:#fff;font:40px system-ui">Hello text<div style="background:#c33;width:200px;height:80px">red box</div>
<div style="position:absolute;left:300px;top:20px;padding:20px;border-radius:40px;background:rgba(18,24,28,.62);-webkit-backdrop-filter:blur(22px)">glass text</div>
<canvas id=a width=200 height=100></canvas><canvas id=b width=200 height=100></canvas><script>
a.getContext('2d').fillStyle='#fb0';a.getContext('2d').fillRect(0,0,200,100);const g=b.getContext('webgl2');let n=0;const f=()=>{g.clearColor(.2,.8,.3,1);g.clear(16384);n++;requestAnimationFrame(f)};f();
</script>
"""
let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
window.contentView = view
window.setFrameOrigin(NSPoint(x: 100, y: 200))
window.makeKeyAndOrderFront(nil); app.activate(ignoringOtherApps: true)
view.loadHTMLString(page, baseURL: nil)
DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
    for (name, args) in [("fenster", ["-x", "-o", "-l\(window.windowNumber)"]), ("schirm", ["-x"])] {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = args + ["build/bilder/einfach-\(name).png"]
        try! p.run(); p.waitUntilExit()
    }
    view.takeSnapshot(with: nil) { image, error in
        if let data = image?.tiffRepresentation, let rep = NSBitmapImageRep(data: data) { try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "build/bilder/einfach-snapshot.png")) } else { print("ERR", error as Any) }
        exit(0)
    }
}
app.run()
