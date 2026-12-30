// Playroom for the Mac: a window around ~/Projects/playroom/index.html, loaded live from the project folder,
// so the same page runs here and in the Brain app's Boards tab on the iPad. Shelves in ../shelves are imported
// on launch (once each). Build: ./build.sh → ~/Applications/Playroom.app
import Cocoa
import WebKit

let ROOT = URL(fileURLWithPath: NSHomeDirectory() + "/Projects/playroom")

/// The shelves as one script: import each *.playroom.json whose sections aren't on the shelf yet (same rule as the Scout listener).
func shelvesScript() -> String {
    let dir = ROOT.appendingPathComponent("shelves")
    var all: [String: Any] = [:]
    for f in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
    where f.lastPathComponent.hasSuffix(".playroom.json") {
        if let d = try? Data(contentsOf: f), let j = try? JSONSerialization.jsonObject(with: d) {
            all[f.lastPathComponent.components(separatedBy: ".")[0]] = j
        }
    }
    let json = String(decoding: (try? JSONSerialization.data(withJSONObject: all)) ?? Data("{}".utf8), as: UTF8.self)
    return "for (const [n, d] of Object.entries(\(json))) if (Array.isArray(d.sections) && d.sections.length && "
        + "!d.sections.every(s => SHELF.some(x => x.title === String(s.title || d.name || n).slice(0, 60)))) importShelf(d, n)"
}

/// Page-side glue for the Mac window: room for the traffic lights, drag from the bar's empty space, and syncFolder().
let GLUE = """
document.head.insertAdjacentHTML('beforeend', '<style>#top{padding-left:84px!important}</style>');
document.getElementById('top').addEventListener('mousedown', e => {
  if (e.button || e.target.closest('button,input,select,textarea,a,[contenteditable]')) return;
  webkit.messageHandlers.win.postMessage(e.detail === 2 ? 'zoom' : 'drag');
});
window.syncFolder = d => {  // one shelf section per folder; replaced wholesale on every change
  const keep = new Set(d.map(x => x.id));
  for (let i = SHELF.length - 1; i >= 0; i--) if (SHELF[i].folder && !keep.has(SHELF[i].id)) SHELF.splice(i, 1);
  d.forEach((x, n) => {
    const sec = { id: x.id, title: x.title, folder: true, dir: x.dir, css: cleanCss(x.css),
      items: x.items.map(it => ({ id: slug(it.name), name: it.name.slice(0, 60), w: it.w, h: it.h, html: sanitize(it.html), file: it.file })) };
    const i = SHELF.findIndex(s => s.id === x.id);
    if (i < 0) SHELF.splice(n, 0, sec); else SHELF[i] = sec;
  });
  saveShelf(); renderShelf(); folderBase = folderNow();
};
// Playroom -> disk. ponytail: polls the shelf once a second instead of hooking every mutation; fine at shelf sizes.
const folderNow = () => new Map(SHELF.filter(s => s.folder).flatMap(s => s.items.map(it => [it.file || "", [it.name, s.id]])));
let folderBase = new Map();
const send = m => webkit.messageHandlers.files.postMessage(m);
setInterval(() => {
  for (const s of SHELF.filter(s => s.folder)) for (const it of s.items) if (!it.file) {  // added from Playroom
    it.file = (s.dir ? s.dir + "/" : "") + slug(it.name) + ".html";
    send({ op: "write", file: it.file, html: it.html, w: it.w, h: it.h, isNew: true }); saveShelf();
  }
  const now = folderNow();
  for (const [f, [name, sec]] of folderBase) {
    // Removing one component trashes its file; deleting a whole section only hides it (it comes back on reload).
    if (!now.has(f)) { if (SHELF.some(s => s.id === sec)) send({ op: "trash", file: f }); }
    else if (now.get(f)[0] !== name) send({ op: "rename", file: f, name: now.get(f)[0] });
  }
  folderBase = now;
}, 1000);
// Board -> disk: "Save to shelf" on pieces that came from a folder writes them back to their file.
const shelfSave = $("#eSaveShelf").onclick;
$("#eSaveShelf").onclick = () => {
  const S = selItems(), back = S.filter(el => SHELF.find(s => s.id === el.dataset.sec && s.folder));
  for (const el of back) {
    const it = SHELF.find(s => s.id === el.dataset.sec).items.find(i => i.name === el.dataset.name);
    if (it?.file) send({ op: "write", file: it.file, html: rootOf(el).outerHTML, w: Math.round(el._m.w), h: Math.round(el._m.h) });
  }
  if (back.length) toast(back.length === 1 ? "Saved back to its file" : `Saved ${back.length} pieces back to their files`);
  if (back.length < S.length) { sel.clear(); S.filter(el => !back.includes(el)).forEach(el => sel.add(el)); shelfSave(); }
};
"""

/// Keeps the last mouse-down so a drag asked for by the page can start from it.
final class PlayWeb: WKWebView {
    var lastDown: NSEvent?
    override func mouseDown(with e: NSEvent) { lastDown = e; super.mouseDown(with: e) }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
}

/// Components folder: every .html file is a component, each folder (the top one included) a shelf section.
/// <style> blocks become the section's CSS. Optional size: <!-- playroom: 360x240 -->.
enum Folder {
    static var url: URL {
        get { URL(fileURLWithPath: UserDefaults.standard.string(forKey: "componentsDir") ?? ROOT.appendingPathComponent("components").path) }
        set { UserDefaults.standard.set(newValue.path, forKey: "componentsDir") }
    }
    static func files() -> [URL] {
        let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])
        return (e?.allObjects as? [URL] ?? []).filter { $0.pathExtension.lowercased() == "html" }.sorted { $0.path < $1.path }
    }
    /// Names + mtimes: cheap to compare every couple of seconds.
    static func signature() -> String {
        files().map { "\($0.path)@\((try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970) ?? 0)" }.joined(separator: "|")
    }
    /// A path from the page, only if it stays inside the folder and is an .html file.
    static func inside(_ rel: String) -> URL? {
        let u = url.appendingPathComponent(rel).standardizedFileURL
        return u.path.hasPrefix(url.standardizedFileURL.path + "/") && u.pathExtension.lowercased() == "html" ? u : nil
    }
    /// Playroom -> disk. Writes keep the file's own <style> blocks; deletes go to the Trash.
    static func apply(_ m: [String: Any]) {
        guard let op = m["op"] as? String, let rel = m["file"] as? String, var f = inside(rel) else { return }
        let fm = FileManager.default
        switch op {
        case "write":
            guard let html = m["html"] as? String else { return }
            if m["isNew"] as? Bool == true {
                var n = 2; let base = f.deletingPathExtension().lastPathComponent
                while fm.fileExists(atPath: f.path) { f = f.deletingLastPathComponent().appendingPathComponent("\(base)-\(n).html"); n += 1 }
            }
            let old = (try? String(contentsOf: f, encoding: .utf8)) ?? ""
            let re = try! NSRegularExpression(pattern: "<style[^>]*>[\\s\\S]*?</style>", options: .caseInsensitive)
            let styles = re.matches(in: old, range: NSRange(location: 0, length: (old as NSString).length)).map { (old as NSString).substring(with: $0.range) }
            let size = "<!-- playroom: \(m["w"] as? Int ?? 360)x\(m["h"] as? Int ?? 220) -->"
            try? fm.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? ([size] + styles + [html]).joined(separator: "\n").write(to: f, atomically: true, encoding: .utf8)
        case "rename":
            guard let name = m["name"] as? String, let to = inside(f.deletingLastPathComponent().path
                .replacingOccurrences(of: url.path, with: "") + "/" + name.replacingOccurrences(of: "/", with: "-") + ".html"),
                  !fm.fileExists(atPath: to.path) else { return }
            try? fm.moveItem(at: f, to: to)
        case "trash":
            try? fm.trashItem(at: f, resultingItemURL: nil)
        default: return
        }
    }
    static func sections() -> [[String: Any]] {
        var out: [String: (css: String, items: [[String: Any]])] = [:]
        let styleRe = try! NSRegularExpression(pattern: "<style[^>]*>([\\s\\S]*?)</style>", options: .caseInsensitive)
        let sizeRe = try! NSRegularExpression(pattern: "playroom:\\s*(\\d+)\\s*x\\s*(\\d+)")
        for f in files() {
            guard let html = try? String(contentsOf: f, encoding: .utf8) else { continue }
            let rel = f.deletingLastPathComponent().path.replacingOccurrences(of: url.path, with: "")
            let key = rel.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let ns = html as NSString, all = NSRange(location: 0, length: ns.length)
            let css = styleRe.matches(in: html, range: all).map { ns.substring(with: $0.range(at: 1)) }.joined(separator: "\n")
            var w = 360, h = 220
            if let m = sizeRe.firstMatch(in: html, range: all) { w = Int(ns.substring(with: m.range(at: 1))) ?? w; h = Int(ns.substring(with: m.range(at: 2))) ?? h }
            let body = styleRe.stringByReplacingMatches(in: html, range: all, withTemplate: "")
            var sec = out[key] ?? (css: "", items: [])
            sec.css += css + "\n"
            let file = f.path.replacingOccurrences(of: url.path + "/", with: "")
            sec.items.append(["name": f.deletingPathExtension().lastPathComponent, "w": w, "h": h, "html": body, "file": file])
            out[key] = sec
        }
        return out.keys.sorted().map { k in
            ["id": "folder-" + (k.isEmpty ? url.lastPathComponent : k).lowercased().replacingOccurrences(of: "/", with: "-"),
             "title": "Folder · " + (k.isEmpty ? url.lastPathComponent : k), "dir": k, "css": out[k]!.css, "items": out[k]!.items]
        }
    }
}

final class App: NSObject, NSApplicationDelegate, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate, WKScriptMessageHandler {
    var win: NSWindow!
    var web: PlayWeb!
    var folderSig = ""

    func applicationDidFinishLaunching(_ n: Notification) {
        let cfg = WKWebViewConfiguration()
        addScripts(cfg.userContentController)
        cfg.userContentController.add(self, name: "win")
        cfg.userContentController.add(self, name: "files")
        web = PlayWeb(frame: .zero, configuration: cfg)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.isInspectable = true
        load()
        win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 880),
                       styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        win.title = "Playroom"
        win.titlebarAppearsTransparent = true; win.titleVisibility = .hidden  // Playroom's own bar is the title bar
        win.minSize = NSSize(width: 900, height: 560)
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.contentView = web
        win.center(); win.setFrameAutosaveName("Playroom"); win.makeKeyAndOrderFront(nil)
        buildMenu()
        placeLights()
        try? FileManager.default.createDirectory(at: Folder.url, withIntermediateDirectories: true)
        // ponytail: polls names+mtimes every 2 s; switch to FSEvents if the folder gets big.
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.syncFolder() }
        NSApp.activate(ignoringOtherApps: true)
    }

    func addScripts(_ c: WKUserContentController) {
        c.addUserScript(WKUserScript(source: shelvesScript() + "\n" + GLUE, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
    }

    func syncFolder(force: Bool = false) {
        let sig = Folder.signature()
        guard force || sig != folderSig else { return }
        folderSig = sig
        let json = String(decoding: (try? JSONSerialization.data(withJSONObject: Folder.sections())) ?? Data("[]".utf8), as: UTF8.self)
        web.evaluateJavaScript("window.syncFolder && syncFolder(\(json))")
    }
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) { syncFolder(force: true) }

    /// Traffic lights centred in Playroom's 46 px bar instead of the 28 px system title bar.
    func placeLights() {
        guard let close = win.standardWindowButton(.closeButton), let bar = close.superview?.superview else { return }
        let h: CGFloat = 46
        bar.frame = NSRect(x: 0, y: win.frame.height - h, width: bar.frame.width, height: h)
        for (i, t) in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].enumerated() {
            guard let b = win.standardWindowButton(t) else { continue }
            b.setFrameOrigin(NSPoint(x: 16 + CGFloat(i) * 20, y: (h - b.frame.height) / 2))
        }
    }
    func windowDidResize(_ n: Notification) { placeLights() }
    func windowDidExitFullScreen(_ n: Notification) { placeLights() }

    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        if m.name == "files" {
            if let d = m.body as? [String: Any] { Folder.apply(d); syncFolder() }
            return
        }
        if m.body as? String == "zoom" { win.performZoom(nil) }
        else if let e = web.lastDown { win.performDrag(with: e) }
    }

    func load() {
        web.loadFileURL(ROOT.appendingPathComponent("index.html"), allowingReadAccessTo: ROOT)
    }

    // Export (PNG/SVG/JSON) uses <a download>; WKWebView only saves it if asked to. Files go to ~/Downloads.
    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        if a.shouldPerformDownload { return decisionHandler(.download) }
        if let u = a.request.url, ["http", "https", "mailto"].contains(u.scheme ?? ""), a.navigationType == .linkActivated {
            NSWorkspace.shared.open(u); return decisionHandler(.cancel)  // links leave for the browser; the page stays
        }
        decisionHandler(.allow)
    }
    func webView(_ w: WKWebView, navigationAction a: WKNavigationAction, didBecome d: WKDownload) { d.delegate = self }
    func download(_ d: WKDownload, decideDestinationUsing r: URLResponse, suggestedFilename name: String) async -> URL? {
        let dl = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        var url = dl.appendingPathComponent(name), n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = dl.appendingPathComponent("\((name as NSString).deletingPathExtension) \(n).\((name as NSString).pathExtension)"); n += 1
        }
        return url
    }
    func downloadDidFinish(_ d: WKDownload) {
        if let u = d.progress.fileURL { NSWorkspace.shared.activateFileViewerSelecting([u]) }
    }

    // Import buttons (<input type=file>) and confirm()/alert() need a real Mac panel.
    func webView(_ w: WKWebView, runOpenPanelWith p: WKOpenPanelParameters, initiatedByFrame f: WKFrameInfo,
                 completionHandler: @escaping @MainActor ([URL]?) -> Void) {
        let o = NSOpenPanel(); o.allowsMultipleSelection = p.allowsMultipleSelection; o.canChooseDirectories = false
        o.beginSheetModal(for: win) { completionHandler($0 == .OK ? o.urls : nil) }
    }
    func webView(_ w: WKWebView, runJavaScriptConfirmPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo,
                 completionHandler: @escaping @MainActor (Bool) -> Void) {
        let a = NSAlert(); a.messageText = m; a.addButton(withTitle: "OK"); a.addButton(withTitle: "Cancel")
        a.beginSheetModal(for: win) { completionHandler($0 == .alertFirstButtonReturn) }
    }
    func webView(_ w: WKWebView, runJavaScriptTextInputPanelWithPrompt p: String, defaultText: String?, initiatedByFrame f: WKFrameInfo,
                 completionHandler: @escaping @MainActor (String?) -> Void) {
        let a = NSAlert(); a.messageText = p; a.addButton(withTitle: "OK"); a.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24)); field.stringValue = defaultText ?? ""
        a.accessoryView = field; a.window.initialFirstResponder = field
        a.beginSheetModal(for: win) { completionHandler($0 == .alertFirstButtonReturn ? field.stringValue : nil) }
    }
    func webView(_ w: WKWebView, runJavaScriptAlertPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo,
                 completionHandler: @escaping @MainActor () -> Void) {
        let a = NSAlert(); a.messageText = m; a.beginSheetModal(for: win) { _ in completionHandler() }
    }

    func buildMenu() {
        let main = NSMenu()
        func menu(_ title: String, _ items: [NSMenuItem]) {
            let it = NSMenuItem(); let m = NSMenu(title: title); items.forEach(m.addItem); it.submenu = m; main.addItem(it)
        }
        func item(_ t: String, _ a: Selector?, _ k: String, _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: a, keyEquivalent: k); i.keyEquivalentModifierMask = mods; return i
        }
        menu("Playroom", [item("About Playroom", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""), .separator(),
                          item("Hide Playroom", #selector(NSApplication.hide(_:)), "h"),
                          item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]), .separator(),
                          item("Quit Playroom", #selector(NSApplication.terminate(_:)), "q")])
        menu("Edit", [item("Undo", Selector(("undo:")), "z"), item("Redo", Selector(("redo:")), "z", [.command, .shift]), .separator(),
                      item("Cut", #selector(NSText.cut(_:)), "x"), item("Copy", #selector(NSText.copy(_:)), "c"),
                      item("Paste", #selector(NSText.paste(_:)), "v"), item("Select All", #selector(NSText.selectAll(_:)), "a")])
        menu("Shelves", [item("Rescan All Projects", #selector(rescan), "r", [.command, .shift]),
                         item("Show Shelves Folder", #selector(showShelves), ""), .separator(),
                         item("Open Components Folder", #selector(openFolder), "o", [.command, .shift]),
                         item("Choose Components Folder…", #selector(chooseFolder), "")])
        menu("View", [item("Reload", #selector(reload), "r"), item("Show Drift", #selector(drift), "d", [.command, .shift])])
        menu("Window", [item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
                        item("Zoom", #selector(NSWindow.performZoom(_:)), ""), item("Close", #selector(NSWindow.performClose(_:)), "w")])
        NSApp.mainMenu = main
        NSApp.windowsMenu = main.items.last?.submenu
    }

    /// Re-imports shelves too: the script is rebuilt from the files on disk.
    @objc func reload() {
        let c = web.configuration.userContentController
        c.removeAllUserScripts()
        addScripts(c)
        load()
    }
    @objc func drift() { web.evaluateJavaScript("driftReport()") }
    @objc func openFolder() { NSWorkspace.shared.open(Folder.url) }
    @objc func chooseFolder() {
        let o = NSOpenPanel(); o.canChooseDirectories = true; o.canChooseFiles = false; o.directoryURL = Folder.url
        o.message = "Every .html file in this folder becomes a component; each subfolder a shelf section."
        o.beginSheetModal(for: win) { r in
            guard r == .OK, let u = o.urls.first else { return }
            Folder.url = u; self.syncFolder(force: true)
        }
    }
    @objc func showShelves() { NSWorkspace.shared.open(ROOT.appendingPathComponent("shelves")) }
    /// `playroom scan --all` (headless Chrome, ~1 min), then reload so new shelves come in.
    @objc func rescan() {
        win.title = "Playroom: rescanning…"
        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            p.arguments = [ROOT.appendingPathComponent("scan/scan.py").path, "--all"]
            let err = Pipe(); p.standardError = err; p.standardOutput = FileHandle.nullDevice
            try? p.run()
            let msg = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            p.waitUntilExit()
            DispatchQueue.main.async {
                self.win.title = "Playroom"
                // Note: shelves whose sections are already on the shelf aren't re-imported; delete the old section to refresh it.
                self.reload()
                if p.terminationStatus != 0 {
                    let a = NSAlert(); a.messageText = "Some projects didn't scan"; a.informativeText = String(msg.suffix(1500))
                    a.beginSheetModal(for: self.win)
                }
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { false }
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { win.makeKeyAndOrderFront(nil) }
        return true
    }
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
