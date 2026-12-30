#!/usr/bin/env python3
"""playroom scan: harvest UI components from HTML files or repos into *.playroom.json shelves.

Uses headless Google Chrome (--headless=new --dump-dom) against a local HTTP server that injects
a small DOM/CSS collector, so zero external Python packages are required.
"""
import argparse, datetime, http.server, json, os, re, socketserver, subprocess, sys, threading
from pathlib import Path
from urllib.parse import unquote

CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
PLAYROOM_DIR = Path.home() / "Projects" / "playroom"
SHELVES_DIR = PLAYROOM_DIR / "shelves"

# Default targets for `playroom scan --all`
ALL_TARGETS = [
    ("website-1", Path.home() / "Projects" / "website-1"),
    ("scout-mockups", Path.home() / "Projects" / "scout-app" / "mockups"),
    ("roundtable", Path.home() / "Projects" / "models" / "room.html"),
    ("brain-app", Path.home() / "Notes" / ".brain" / "app" / "index.html"),
    # brain-mobile is left out: it shows only its "Connect your notes" sheet until it has a GitHub key, so it scans empty.
]

COLLECTOR_JS = r"""
<script id="__pr_collector__">
(function() {
  function run() {
    var cssParts = [];
    for (var i = 0; i < document.styleSheets.length; i++) {
      var sheet = document.styleSheets[i];
      try {
        var rules = sheet.cssRules || [];
        var buf = [];
        for (var j = 0; j < rules.length; j++) buf.push(rules[j].cssText);
        if (buf.length) cssParts.push(buf.join("\n"));
      } catch (e) {}
    }
    var css = cssParts.join("\n");

    var sel = [
      "header", "nav", "aside", "footer", "article",
      "section", "main > div", "[class*='card']", "[class*='tile']",
      "[class*='hero']", "[class*='bento']", "[class*='pill']",
      "[class*='modal']", "[class*='sheet']", "[class*='bar']",
      "[class*='composer']", "[class*='confirm']", "[class*='chip']",
      "[class*='app']", "[class*='project']", "[class*='btn']"
    ].join(",");

    var nodes = Array.from(document.querySelectorAll(sel));
    var picked = [];
    var seenHtml = new Set();

    function cleanClone(el) {
      var c = el.cloneNode(true);
      c.querySelectorAll("script,iframe,object,embed,link,meta,base,noscript").forEach(function(n){ n.remove(); });
      var all = [c].concat(Array.from(c.querySelectorAll("*")));
      all.forEach(function(n) {
        if (!n.attributes) return;
        Array.from(n.attributes).forEach(function(a) {
          if (/^on/i.test(a.name) || (a.name === "href" && /^\s*javascript:/i.test(a.value))) {
            n.removeAttribute(a.name);
          }
        });
      });
      return c;
    }

    function guessName(el, idx) {
      var h = el.querySelector("h1,h2,h3,h4,.title,[class*='title'],[class*='name']");
      var txt = (h ? h.textContent : el.getAttribute("aria-label") || el.id || "").trim().replace(/\s+/g, " ");
      if (txt && txt.length <= 42) return txt;
      var cls = (typeof el.className === "string" ? el.className : "").trim().split(/\s+/).filter(Boolean)[0];
      if (cls) return cls.replace(/[-_]+/g, " ").replace(/\b\w/g, function(m){ return m.toUpperCase(); });
      return el.tagName.toLowerCase() + " " + (idx + 1);
    }

    for (var k = 0; k < nodes.length; k++) {
      var el = nodes[k];
      if (el.id === "__pr_collector__" || el.id === "__pr_scan__") continue;
      var r = el.getBoundingClientRect();
      if (r.width < 48 || r.height < 24 || r.width > 1280 || r.height > 1000) continue;
      var cs = getComputedStyle(el);
      if (cs.display === "none" || cs.visibility === "hidden" || parseFloat(cs.opacity) < 0.05) continue;
      // Skip giant wrappers that cover almost the entire viewport
      if (r.width > window.innerWidth * 0.96 && r.height > window.innerHeight * 0.92) continue;
      var html = cleanClone(el).outerHTML;
      if (html.length < 30 || html.length > 28000) continue;
      if (seenHtml.has(html)) continue;
      seenHtml.add(html);
      picked.push({
        name: guessName(el, picked.length),
        w: Math.round(r.width),
        h: Math.round(r.height),
        html: html
      });
      if (picked.length >= 24) break;
    }

    var out = document.createElement("script");
    out.id = "__pr_scan__";
    out.type = "application/json";
    out.textContent = JSON.stringify({ css: css, items: picked });
    document.body.appendChild(out);
  }
  if (document.readyState === "complete") setTimeout(run, 300);
  else window.addEventListener("load", function(){ setTimeout(run, 300); });
})();
</script>
"""


def slug(s: str) -> str:
    s = re.sub(r"[^a-z0-9]+", "-", s.lower()).strip("-")
    return s or "item"


def find_html_files(target: Path) -> list[Path]:
    if target.is_file():
        return [target]
    skip = {"node_modules", ".git", "dist", "build", ".next", "review", "shelves"}
    found = []
    for root, dirs, files in os.walk(target):
        dirs[:] = [d for d in dirs if d not in skip and not d.startswith(".")]
        for f in sorted(files):
            if f.endswith(".html"):
                found.append(Path(root) / f)
    # Keep it tight: prioritize index.html and top-level html files, max 6 per repo
    found.sort(key=lambda p: (len(p.relative_to(target).parts), 0 if p.name == "index.html" else 1, p.name))
    return found[:6]


def scan_html_file(html_path: Path) -> dict:
    root_dir = html_path.parent.resolve()
    target_name = html_path.name

    class Handler(http.server.SimpleHTTPRequestHandler):
        def __init__(self, *args, **kwargs):
            super().__init__(*args, directory=str(root_dir), **kwargs)

        def log_message(self, fmt, *args):
            pass

        def do_GET(self):
            req_path = unquote(self.path.split("?", 1)[0]).lstrip("/")
            if req_path == "" or req_path == target_name:
                try:
                    raw = html_path.read_text(encoding="utf-8", errors="replace")
                except OSError as e:
                    self.send_error(404, str(e))
                    return
                if "</body>" in raw.lower():
                    raw = re.sub(r"</body>", lambda _: COLLECTOR_JS + "\n</body>", raw, count=1, flags=re.I)
                else:
                    raw += COLLECTOR_JS
                data = raw.encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)
                return
            super().do_GET()

    with socketserver.TCPServer(("127.0.0.1", 0), Handler) as httpd:
        port = httpd.server_address[1]
        t = threading.Thread(target=httpd.serve_forever, daemon=True)
        t.start()
        try:
            url = f"http://127.0.0.1:{port}/{target_name}"
            cmd = [
                CHROME,
                "--headless=new",
                "--disable-gpu",
                "--no-sandbox",
                "--window-size=1440,900",
                "--virtual-time-budget=3500",
                "--dump-dom",
                url,
            ]
            try:
                p = subprocess.run(cmd, capture_output=True, text=True, timeout=30)
            except subprocess.TimeoutExpired:
                return {"css": "", "items": [], "error": f"Chrome timed out after 30s on {html_path}"}
            except OSError as e:
                return {"css": "", "items": [], "error": f"Failed to launch Chrome on {html_path}: {e}"}
            m = re.search(r'<script id="__pr_scan__" type="application/json">(.*?)</script>', p.stdout, re.S)
            if not m:
                stderr_lines = [ln.strip() for ln in (p.stderr or "").splitlines() if ln.strip()]
                detail = stderr_lines[-1] if stderr_lines else "no __pr_scan__ output"
                return {"css": "", "items": [], "error": f"Chrome failed on {html_path} (rc={p.returncode}): {detail}"}
            try:
                return json.loads(m.group(1))
            except json.JSONDecodeError as e:
                return {"css": "", "items": [], "error": f"Invalid collector JSON from {html_path}: {e}"}
        finally:
            httpd.shutdown()


def smart_filter(name: str, items: list[dict]) -> list[dict]:
    if not items:
        return items
    brief = [{"i": idx, "name": it["name"], "w": it["w"], "h": it["h"],
              "text": re.sub(r"<[^>]+>", " ", it["html"])[:120].strip()}
             for idx, it in enumerate(items)]
    prompt = (
        f"You are curating reusable UI components for a design playground shelf from '{name}'.\n"
        f"Given this JSON list of candidate elements, return ONLY a JSON array of objects "
        f'[{{"i": index, "name": "Clean Short Name"}}] keeping the best 4-12 distinct UI components '
        f"(drop duplicates, empty wrappers, or junk):\n" + json.dumps(brief)
    )
    try:
        p = subprocess.run(["gem", prompt], capture_output=True, text=True, timeout=45)
        m = re.search(r"\[[\s\S]*\]", p.stdout)
        if m:
            picks = json.loads(m.group(0))
            out = []
            for pk in picks:
                i = pk.get("i")
                if isinstance(i, int) and 0 <= i < len(items):
                    it = dict(items[i])
                    if pk.get("name"):
                        it["name"] = str(pk["name"])[:60]
                    out.append(it)
            if out:
                return out
    except Exception:
        pass
    return items


def build_shelf(name: str, target: Path, smart: bool = False) -> tuple[dict, list[str]]:
    files = find_html_files(target)
    sections = []
    errors = []
    for f in files:
        res = scan_html_file(f)
        if res.get("error"):
            print(f"[{name}] error: {res['error']}", file=sys.stderr)
            errors.append(res["error"])
            continue
        items = res.get("items") or []
        if smart and items:
            items = smart_filter(f"{name}/{f.name}", items)
        if not items:
            continue
        seen_ids = set()
        clean_items = []
        for it in items:
            cid = slug(it.get("name") or "comp")
            base, n = cid, 2
            while cid in seen_ids:
                cid = f"{base}-{n}"
                n += 1
            seen_ids.add(cid)
            clean_items.append({
                "id": cid,
                "name": str(it.get("name") or "Component")[:60],
                "w": max(4, min(4000, int(it.get("w") or 300))),
                "h": max(4, min(4000, int(it.get("h") or 200))),
                "html": it["html"],
            })
        rel = f.name if target.is_file() else str(f.relative_to(target))
        sec_title = name if len(files) == 1 else f"{name} · {rel}"
        sections.append({
            "id": slug(f"pr-{sec_title}"),
            "title": sec_title[:60],
            "css": res.get("css") or "",
            "items": clean_items,
        })
    return {
        "playroom": 1,
        "name": name,
        "created": datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds"),
        "sections": sections,
    }, errors


def main():
    ap = argparse.ArgumentParser(description="Harvest UI components into Playroom shelves")
    ap.add_argument("target", nargs="?", help="HTML file or repo directory")
    ap.add_argument("--all", action="store_true", help="Scan all default Zac projects")
    ap.add_argument("--smart", action="store_true", help="Use a model (gem) to filter and name components")
    ap.add_argument("--name", help="Shelf name (default: target basename)")
    ap.add_argument("--out", help="Output .playroom.json path")
    args = ap.parse_args()

    if not Path(CHROME).exists():
        sys.exit(f"Chrome not found at {CHROME}")

    SHELVES_DIR.mkdir(parents=True, exist_ok=True)
    targets = []
    if args.all:
        targets = [(n, p) for n, p in ALL_TARGETS if p.exists()]
    elif args.target:
        p = Path(args.target).expanduser().resolve()
        if not p.exists():
            sys.exit(f"Target not found: {p}")
        targets = [(args.name or p.stem, p)]
    else:
        ap.error("Provide a target path or --all")

    had_failure = False
    for name, path in targets:
        shelf, errors = build_shelf(name, path, smart=args.smart)
        total = sum(len(s["items"]) for s in shelf["sections"])
        if total == 0:  # an empty shelf would look like a clean scan and skew drift; say so and keep the old one
            why = f"{len(errors)} file error(s)" if errors else "no components found (page rendered empty?)"
            print(f"{name}: FAILED: {why}; shelf not written", file=sys.stderr)
            had_failure = True
            continue
        out_path = Path(args.out).expanduser() if (args.out and len(targets) == 1) else SHELVES_DIR / f"{slug(name)}.playroom.json"
        out_path.write_text(json.dumps(shelf, indent=2), encoding="utf-8")
        suffix = f" ({len(errors)} file error(s))" if errors else ""
        print(f"{name}: {len(shelf['sections'])} section(s), {total} item(s){suffix} -> {out_path}")
    if had_failure:
        sys.exit(1)


if __name__ == "__main__":
    main()
