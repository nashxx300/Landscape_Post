import AppKit
import SwiftUI
import WebKit

// Hilfe: die Bedienungsanleitung (docs/Bedienungsanleitung.md) in einem eigenen Fenster, mit Kapiteln links, Suche
// und den Bildschirmfotos der Stationen. make-app.sh legt Anleitung und Bilder nach Contents/Resources/Hilfe; beim
// Start aus dem Repository (swift run) liest die App sie direkt aus docs/.

@MainActor @Observable
final class HelpModel {
    static let shared = HelpModel()
    static let windowID = "help"
    /// Kapitel, das beim nächsten Öffnen gezeigt wird (Anker wie in der Anleitung), z. B. "6-station-3--kombinieren".
    var target: String?
    var revision = 0

    func show(_ anchor: String?) {
        target = anchor
        revision += 1
    }

    /// Kapitel der Anleitung zur Station.
    static func anchor(for station: Station) -> String {
        switch station {
        case .library: tr("4-station-1--sichten")
        case .develop: tr("5-station-2--entwickeln")
        case .combine: tr("6-station-3--kombinieren")
        case .light: tr("7-station-4--licht--farbe")
        case .export: tr("8-station-5--export")
        }
    }

    /// Ordner mit Bedienungsanleitung.md und screenshots/. Ohne App-Bündel (`swift run` im Projektordner) ist es `docs`.
    static var folder: URL {
        if let r = Bundle.main.resourceURL?.appendingPathComponent("Hilfe"),
           FileManager.default.fileExists(atPath: r.appendingPathComponent("Bedienungsanleitung.md").path) { return r }
        return URL(fileURLWithPath: "docs", isDirectory: true)
    }

    static func page() -> String {
        // Die Anleitung in der Sprache der App, ersatzweise die deutsche.
        let md = [tr("Bedienungsanleitung.md"), "Bedienungsanleitung.md"].lazy
            .compactMap { try? String(contentsOf: folder.appendingPathComponent($0), encoding: .utf8) }.first
            ?? tr("# Bedienungsanleitung\n\nDie Anleitung wurde nicht gefunden.")
        // Bilder eingebettet: WebKit lädt aus einer HTML-Zeichenkette keine lokalen Dateien.
        return HelpRenderer.page(md) { name in
            (try? Data(contentsOf: folder.appendingPathComponent("screenshots/\(name).jpg")))
                .map { "data:image/jpeg;base64," + $0.base64EncodedString() }
        }
    }
}

struct HelpView: View {
    @State private var model = HelpModel.shared

    var body: some View {
        HelpWebView(target: model.target, revision: model.revision)
            .frame(minWidth: 760, minHeight: 480)
    }
}

private struct HelpWebView: NSViewRepresentable {
    let target: String?
    let revision: Int

    final class Coordinator: NSObject, WKNavigationDelegate {
        var loaded = false
        var pending: String?
        var revision = -1

        func webView(_ w: WKWebView, didFinish navigation: WKNavigation!) {
            loaded = true
            if let a = pending { go(w, a) }
        }

        func go(_ w: WKWebView, _ anchor: String) {
            guard loaded else { pending = anchor; return }
            pending = nil
            let js = "showAnchor(\"\(anchor.replacingOccurrences(of: "\"", with: ""))\")"
            w.evaluateJavaScript(js)
        }

        /// Links nach außen im Browser öffnen, Anker bleiben in der Seite.
        func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction,
                     decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
            if a.navigationType == .linkActivated, let u = a.request.url, u.scheme == "http" || u.scheme == "https" {
                NSWorkspace.shared.open(u)
                decisionHandler(.cancel)
            } else {
                decisionHandler(.allow)
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let w = WKWebView()
        w.navigationDelegate = context.coordinator
        w.setValue(false, forKey: "drawsBackground")
        w.loadHTMLString(HelpModel.page(), baseURL: HelpModel.folder.appendingPathComponent("/"))
        return w
    }

    func updateNSView(_ w: WKWebView, context: Context) {
        guard context.coordinator.revision != revision else { return }
        context.coordinator.revision = revision
        if let target { context.coordinator.go(w, target) }
    }
}

// MARK: Markdown → HTML

/// Genau das Markdown, das die Anleitung benutzt: Überschriften, Absätze, Listen (verschachtelt), Tabellen,
/// Code-Blöcke, Trennlinien, fett/kursiv/Code/Links.
enum HelpRenderer {
    /// Anker wie bei GitHub: klein, Satzzeichen weg, Leerzeichen → Bindestrich.
    static func slug(_ s: String) -> String {
        let plain = s.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "").lowercased()
        let kept = plain.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == " " || $0 == "-" }
        return String(String.UnicodeScalarView(kept)).replacingOccurrences(of: " ", with: "-")
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    static func inline(_ s: String) -> String {
        var codes: [String] = []
        var t = escape(s)
        t = t.replacing(#/`([^`]+)`/#) { m in
            codes.append("<code>\(m.1)</code>")
            return "\u{1}\(codes.count - 1)\u{2}"
        }
        t = t.replacing(#/\[([^\]]+)\]\(([^)]+)\)/#) { m in "<a href=\"\(m.2)\">\(m.1)</a>" }
        t = t.replacing(#/\*\*(.+?)\*\*/#) { m in "<strong>\(m.1)</strong>" }
        t = t.replacing(#/(^|[^\w*])\*([^\s*](?:[^*]*[^\s*])?)\*(?![\w*])/#) { m in "\(m.1)<em>\(m.2)</em>" }
        t = t.replacing(#/\u{1}(\d+)\u{2}/#) { m in codes[Int(m.1)!] }
        return t
    }

    struct Chapter { var id: String; var title: String; var subs: [(String, String)] }

    /// Bildschirmfoto zu Beginn eines Stationskapitels.
    static let screenshots = ["4": "1-sichten", "5": "2-entwickeln", "6": "3-kombinieren", "7": "4-licht-farbe", "8": "5-export"]

    static let flow = """
    <ol class="flow">\([tr("Sichten"), tr("Entwickeln"), tr("Kombinieren"), tr("Licht & Farbe"), tr("Export")].map { "<li>\(escape($0))</li>" }.joined())</ol>
    """

    static func body(_ md: String) -> (String, [Chapter], String) {
        var reader = Reader()
        for raw in md.components(separatedBy: "\n") { reader.read(raw) }
        return reader.finish()
    }

    /// Liest Zeile für Zeile; was noch offen ist (Absatz, Liste, Tabelle, Code), steht hier bis zum Abschluss.
    private struct Reader {
        // Was vor dem ersten Kapitel steht, wird das Kapitel „Überblick“.
        var out = "<section id=\"sec-ueberblick\" data-chapter=\"ueberblick\">\n<h2 id=\"ueberblick\">\(tr("Überblick"))</h2>\n"
        var title = tr("Bedienungsanleitung")
        var chapters = [Chapter(id: "ueberblick", title: tr("Überblick"), subs: [])]
        var inToc = false, inIntro = true
        var para: [String] = []
        var lists: [(indent: Int, tag: String)] = []
        var itemOpen = false
        /// Text des laufenden Listenpunkts (über mehrere Zeilen, erst am Ende formatiert).
        var item: String?
        var table: [String] = []
        var code: [String]?

        mutating func flushPara() {
            guard !para.isEmpty else { return }
            out += "<p>\(inline(para.joined(separator: " ")))</p>\n"
            para = []
        }
        mutating func emitItem() {
            if let t = item { out += inline(t) }
            item = nil
        }
        mutating func closeLists(to indent: Int = -1) {
            emitItem()
            while let l = lists.last, l.indent > indent {
                if itemOpen { out += "</li>" }
                out += "</\(l.tag)>\n"
                lists.removeLast()
                itemOpen = !lists.isEmpty
            }
        }
        mutating func flushTable() {
            guard table.count >= 2 else { table = []; return }
            func cells(_ r: String) -> [String] {
                var c = r.trimmingCharacters(in: .whitespaces)
                if c.hasPrefix("|") { c.removeFirst() }
                if c.hasSuffix("|") { c.removeLast() }
                return c.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            }
            out += "<div class=\"table\"><table><thead><tr>"
            for c in cells(table[0]) { out += "<th>\(inline(c))</th>" }
            out += "</tr></thead><tbody>"
            for r in table.dropFirst(2) {
                out += "<tr>" + cells(r).map { "<td>\(inline($0))</td>" }.joined() + "</tr>"
            }
            out += "</tbody></table></div>\n"
            table = []
        }
        mutating func flushAll() { flushPara(); closeLists(); flushTable() }

        mutating func read(_ raw: String) {
            let line = raw.replacingOccurrences(of: "\t", with: "    ")
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if code != nil { readCode(line, trimmed); return }
            if trimmed.hasPrefix("```") { flushAll(); code = []; return }
            if trimmed.hasPrefix("|") {
                flushPara(); closeLists()
                table.append(trimmed)
                return
            } else if !table.isEmpty {
                flushTable()
            }
            if trimmed.isEmpty { flushPara(); return }
            if trimmed == "---" { flushAll(); return }
            if let m = trimmed.wholeMatch(of: #/(#{1,4})\s+(.+)/#) {
                heading(level: m.1.count, String(m.2))
                return
            }
            // Inhaltsverzeichnis der Datei: ersetzt die Seitenleiste.
            if inToc { return }
            let indent = line.prefix { $0 == " " }.count
            if let m = trimmed.wholeMatch(of: #/([-*]|\d+\.)\s+(.*)/#) {
                listItem(tag: m.1.first!.isNumber ? "ol" : "ul", text: String(m.2), indent: indent)
                return
            }
            if !lists.isEmpty, indent > 0 {
                item = (item ?? "") + " " + trimmed
                return
            }
            closeLists()
            para.append(trimmed)
        }

        private mutating func readCode(_ line: String, _ trimmed: String) {
            guard var c = code else { return }
            if trimmed.hasPrefix("```") {
                // Die Ablaufgrafik im Überblick wird zur Stationsleiste.
                out += inIntro ? flow : "<pre>\(escape(c.joined(separator: "\n")))</pre>\n"
                code = nil
            } else {
                c.append(line); code = c
            }
        }

        /// Ebene 1 ist der Titel, Ebene 2 beginnt ein Kapitel, Ebene 3 steht in der Seitenleiste darunter.
        private mutating func heading(level: Int, _ text: String) {
            flushAll()
            let id = slug(text)
            if level == 1 { title = text; return }
            inToc = text == "Inhalt" || text == "Contents"
            if inToc { return }
            if level == 2 {
                out += "</section>\n"
                inIntro = false
                chapters.append(Chapter(id: id, title: text, subs: []))
                out += "<section id=\"sec-\(id)\" data-chapter=\"\(id)\">\n<h2 id=\"\(id)\">\(inline(text))</h2>\n"
                if let n = text.split(separator: ".").first, let shot = screenshots[String(n)] {
                    out += "<figure><img src=\"screenshots/\(shot).jpg\" alt=\"\"></figure>\n"
                }
            } else {
                if level == 3, !chapters.isEmpty { chapters[chapters.count - 1].subs.append((id, text)) }
                out += "<h\(level) id=\"\(id)\">\(inline(text))</h\(level)>\n"
            }
        }

        private mutating func listItem(tag: String, text: String, indent: Int) {
            flushPara()
            emitItem()
            if let l = lists.last, indent > l.indent {
                lists.append((indent, tag)); out += "<\(tag)>"
            } else {
                closeLists(to: indent)
                if let l = lists.last, l.indent == indent {
                    if itemOpen { out += "</li>" }
                } else {
                    lists.append((indent, tag)); out += "<\(tag)>"
                }
            }
            out += "<li>"
            item = text
            itemOpen = true
        }

        mutating func finish() -> (String, [Chapter], String) {
            flushAll()
            out += "</section>\n"
            return (out, chapters, title)
        }
    }

    static func page(_ md: String, image: (String) -> String? = { _ in nil }) -> String {
        var (content, chapters, title) = body(md)
        for name in screenshots.values {
            let src = "screenshots/\(name).jpg"
            if content.contains(src) { content = content.replacingOccurrences(of: src, with: image(name) ?? src) }
        }
        var nav = ""
        for c in chapters {
            nav += "<div class=\"chap\"><a class=\"c\" href=\"#\(c.id)\" data-target=\"\(c.id)\">\(inline(c.title))</a>"
            if !c.subs.isEmpty {
                nav += "<div class=\"subs\">" + c.subs.map { "<a href=\"#\($0.0)\" data-target=\"\($0.0)\">\(inline($0.1))</a>" }.joined() + "</div>"
            }
            nav += "</div>"
        }
        return """
        <!doctype html><html lang="\(tr("de"))"><head><meta charset="utf-8"><style>\(css)</style></head><body>
        <nav><div class="brand">\(inline(title))</div>
        <input id="q" type="search" placeholder="\(tr("Suchen (⌘F)"))" autocomplete="off">
        <div id="hits"></div><div id="toc">\(nav)</div></nav>
        <main>\(content)</main><script>\(script)</script></body></html>
        """
    }

    static let css = """
    :root { --bg:#fbfaf8; --side:#f1eee9; --text:#23232a; --muted:#6b6b76; --line:#e2ded7; --accent:#d9603b;
            --accent2:#7a4fd0; --code:#efebe5; --mark:#ffe08a; }
    @media (prefers-color-scheme: dark) {
      :root { --bg:#1d1d22; --side:#25252b; --text:#e9e7e3; --muted:#9a98a2; --line:#38373f; --accent:#ff8a5c;
              --accent2:#b394ff; --code:#2e2d35; --mark:#7a5d10; } }
    * { box-sizing:border-box }
    html,body { margin:0; height:100%; background:var(--bg); color:var(--text);
                font:14px/1.55 -apple-system, "SF Pro Text", sans-serif; -webkit-font-smoothing:antialiased }
    body { display:flex }
    nav { width:270px; flex:none; height:100vh; overflow-y:auto; background:var(--side); border-right:1px solid var(--line);
          padding:18px 12px 30px }
    .brand { font-weight:700; font-size:15px; margin:0 6px 12px; background:linear-gradient(90deg,var(--accent),var(--accent2));
             -webkit-background-clip:text; color:transparent }
    #q { width:100%; padding:7px 10px; border-radius:8px; border:1px solid var(--line); background:var(--bg); color:var(--text);
         font-size:13px; margin-bottom:12px; outline:none }
    #q:focus { border-color:var(--accent) }
    nav a { display:block; text-decoration:none; color:var(--text); padding:4px 8px; border-radius:6px; font-size:13px }
    nav a:hover { background:color-mix(in srgb, var(--accent) 12%, transparent) }
    nav a.c { font-weight:600; margin-top:2px }
    nav a.active { background:color-mix(in srgb, var(--accent) 22%, transparent) }
    .subs { display:none; margin:2px 0 6px 10px; border-left:2px solid var(--line) }
    .chap.open .subs { display:block }
    .subs a { color:var(--muted); font-size:12.5px; padding:3px 8px }
    #hits a { font-size:12.5px } #hits .ctx { display:block; color:var(--muted); font-size:11.5px; font-weight:400 }
    #hits .none { color:var(--muted); font-size:12.5px; padding:4px 8px }
    main { flex:1; height:100vh; overflow-y:auto; padding:30px 48px 80px }
    main > * { max-width:900px }
    .flow { display:flex; flex-wrap:wrap; gap:6px; list-style:none; padding:0; margin:0 0 20px; counter-reset:s }
    .flow li { counter-increment:s; padding:5px 12px 5px 8px; border-radius:20px; font-size:12.5px; font-weight:600;
               background:color-mix(in srgb, var(--accent2) 14%, transparent) }
    .flow li::before { content:counter(s); display:inline-block; width:18px; height:18px; line-height:18px; text-align:center;
                       border-radius:50%; margin-right:6px; color:white; font-size:11px;
                       background:linear-gradient(135deg,var(--accent),var(--accent2)) }
    section { display:none } section.show { display:block }
    body.searching section { display:block }
    h2 { font-size:26px; margin:6px 0 14px; letter-spacing:-.01em }
    h3 { font-size:17px; margin:30px 0 8px; padding-top:12px; border-top:1px solid var(--line) }
    h4 { font-size:14.5px; margin:20px 0 6px }
    h2,h3,h4 { scroll-margin-top:16px }
    p { margin:8px 0 } ul,ol { padding-left:22px; margin:6px 0 } li { margin:3px 0 }
    strong { font-weight:650 }
    code { font:12.5px "SF Mono", Menlo, monospace; background:var(--code); padding:1px 5px; border-radius:4px }
    pre { font:12px/1.45 "SF Mono", Menlo, monospace; background:var(--code); padding:12px 14px; border-radius:8px; overflow-x:auto }
    .table { overflow-x:auto; margin:10px 0 }
    table { border-collapse:collapse; font-size:13px; width:100% }
    th { text-align:left; font-weight:600; color:var(--muted); font-size:12px; text-transform:none }
    th,td { padding:6px 10px; border-bottom:1px solid var(--line); vertical-align:top }
    tr:hover td { background:color-mix(in srgb, var(--accent) 5%, transparent) }
    td:first-child { white-space:nowrap }
    figure { margin:4px 0 18px } img { max-width:100%; border-radius:10px; box-shadow:0 6px 24px rgba(0,0,0,.22) }
    a { color:var(--accent) }
    mark { background:var(--mark); color:inherit; border-radius:2px }
    .hidden { display:none !important }
    """

    static let script = """
    const sections = [...document.querySelectorAll('section')];
    const navLinks = [...document.querySelectorAll('#toc a')];
    function sectionOf(id) {
      const el = document.getElementById(id);
      return el ? el.closest('section') : null;
    }
    function showAnchor(id) {
      clearSearch();
      const s = sectionOf(id) || sections[0];
      if (!s) return;
      sections.forEach(x => x.classList.toggle('show', x === s));
      document.querySelectorAll('.chap').forEach(c =>
        c.classList.toggle('open', c.querySelector('a.c').dataset.target === s.dataset.chapter));
      navLinks.forEach(a => a.classList.toggle('active', a.dataset.target === id));
      const el = document.getElementById(id);
      if (el && el.tagName !== 'H2') el.scrollIntoView(); else document.querySelector('main').scrollTop = 0;
      history.replaceState(null, '', '#' + id);
    }
    document.addEventListener('click', e => {
      const a = e.target.closest('a[href^="#"]');
      if (!a) return;
      e.preventDefault();
      showAnchor(decodeURIComponent(a.getAttribute('href').slice(1)));
    });
    // Suche: Treffer markieren, links als Liste mit Kapitel.
    const q = document.getElementById('q'), hits = document.getElementById('hits'), toc = document.getElementById('toc');
    function unmark() {
      document.querySelectorAll('main mark').forEach(m => m.replaceWith(document.createTextNode(m.textContent)));
      document.querySelector('main').normalize();
    }
    function clearSearch() {
      if (!document.body.classList.contains('searching')) return;
      q.value = ''; document.body.classList.remove('searching'); unmark();
      hits.innerHTML = ''; toc.classList.remove('hidden');
      document.querySelectorAll('main .hidden').forEach(e => e.classList.remove('hidden'));
    }
    function search() {
      const term = q.value.trim().toLowerCase();
      unmark();
      document.querySelectorAll('main .hidden').forEach(e => e.classList.remove('hidden'));
      if (term.length < 2) {
        document.body.classList.remove('searching'); hits.innerHTML = ''; toc.classList.remove('hidden');
        const a = document.querySelector('#toc a.active'); showAnchor(a ? a.dataset.target : sections[0].dataset.chapter);
        return;
      }
      document.body.classList.add('searching'); toc.classList.add('hidden');
      let list = '', n = 0;
      for (const s of sections) {
        const blocks = [...s.children].filter(b => b.tagName !== 'H2' && b.tagName !== 'FIGURE');
        let any = false, lastHead = s.querySelector('h2');
        for (const b of blocks) {
          if (/^H[34]$/.test(b.tagName)) lastHead = b;
          const hit = b.textContent.toLowerCase().includes(term);
          if (hit) {
            any = true; n++;
            if (n <= 60) list += `<a href="#${lastHead.id}">${lastHead.textContent}<span class="ctx">${s.querySelector('h2').textContent}</span></a>`;
            mark(b, term);
          } else if (!/^H[34]$/.test(b.tagName)) b.classList.add('hidden');
        }
        s.classList.toggle('hidden', !any);
        s.querySelectorAll('figure').forEach(f => f.classList.add('hidden'));
        // Überschriften ohne Treffer darunter ausblenden.
        s.querySelectorAll('h3, h4').forEach(h => {
          let e = h.nextElementSibling, keep = false;
          while (e && !/^H[234]$/.test(e.tagName)) { if (!e.classList.contains('hidden')) keep = true; e = e.nextElementSibling; }
          h.classList.toggle('hidden', !keep && !h.textContent.toLowerCase().includes(term));
        });
      }
      hits.innerHTML = list || '<div class="none">\(tr("Nichts gefunden"))</div>';
      const seen = new Set();
      hits.innerHTML = [...hits.querySelectorAll('a')].filter(a => !seen.has(a.getAttribute('href')) && seen.add(a.getAttribute('href')))
        .map(a => a.outerHTML).join('') || hits.innerHTML;
      document.querySelector('main').scrollTop = 0;
    }
    function mark(el, term) {
      const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT);
      const nodes = []; while (walker.nextNode()) nodes.push(walker.currentNode);
      for (const t of nodes) {
        const i = t.textContent.toLowerCase().indexOf(term);
        if (i < 0) continue;
        const r = document.createRange(); r.setStart(t, i); r.setEnd(t, i + term.length);
        const m = document.createElement('mark'); r.surroundContents(m);
      }
    }
    q.addEventListener('input', search);
    q.addEventListener('keydown', e => { if (e.key === 'Escape') { q.value = ''; search(); } });
    document.addEventListener('keydown', e => { if (e.metaKey && e.key === 'f') { e.preventDefault(); q.focus(); q.select(); } });
    showAnchor(location.hash ? location.hash.slice(1) : (sections[0] ? sections[0].dataset.chapter : ''));
    """
}
