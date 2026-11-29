// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import AppKit
import Vision
import FoundationModels

// The Designer: reads a slide, works out what kind of slide it is, and lays it out with our own design models.
// 1. SlideReader   — finds the title, subtitle, bullets, columns, photos, a headline number, a quote, dates/steps.
// 2. DesignAI      — (optional) Apple Intelligence on this Mac reads the meaning, and can tighten wordy bullets.
// 3. DesignModels  — layout recipes; each says which kinds of slide it suits and builds the elements in the deck's theme.
// 4. Scoring       — prefers designs that suit the slide's intent, keep text comfortably sized and photos well cropped.
// Everything runs on the Mac; nothing is uploaded.

enum SlideIntent: String, CaseIterable {
    case title, section, statement, list, steps, timeline, stat, quote, comparison, photo, gallery
    var label: String {
        switch self { case .title: return "Title slide"; case .section: return "Section header"; case .statement: return "Big statement"; case .list: return "List"; case .steps: return "Steps"
        case .timeline: return "Timeline"; case .stat: return "Key number"; case .quote: return "Quote"; case .comparison: return "Comparison"; case .photo: return "Photo and text"; case .gallery: return "Photo gallery" }
    }
}

struct SlideRead {
    var title = "", subtitle = ""
    var bullets: [String] = []
    var columns: [[String]] = []
    var images: [PEl] = []
    var stat: (value: String, label: String)?
    var quote: (text: String, by: String)?
    var dated: [(label: String, text: String)] = []
    var intent = SlideIntent.list
    var aiIntent: SlideIntent?
    var effectiveIntent: SlideIntent { aiIntent ?? intent }
    var isEmpty: Bool { title.isEmpty && subtitle.isEmpty && bullets.isEmpty && images.isEmpty && columns.isEmpty }
}

// MARK: - 1. Reading the slide

enum SlideReader {
    static let statRE = try! NSRegularExpression(pattern: "^\\s*((?:[£$€¥]\\s?)?[+−-]?\\d[\\d,.]*\\s?(?:%|k|K|m|M|bn|BN|x|×|pts?|\\+)?)(?=\\s|$|[.,:;!])")
    static let datedRE = try! NSRegularExpression(pattern: "^\\s*((?:19|20)\\d\\d(?:\\s*[-–]\\s*(?:19|20)?\\d\\d)?|Q[1-4](?:\\s*(?:19|20)?\\d\\d)?|H[12](?:\\s*(?:19|20)?\\d\\d)?|(?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Sept|Oct|Nov|Dec)[a-z]*(?:\\s+(?:19|20)?\\d\\d)?|(?:Step|Phase|Stage|Week|Day|Month|Year|Sprint|Milestone)\\s*\\d+)\\b", options: [.caseInsensitive])

    static func clean(_ line: String) -> String {
        var s = DocLinks.plain(line).trimmingCharacters(in: .whitespaces)
        for p in ["•", "◦", "▪", "–", "-", "*", "·"] where s.hasPrefix(p) { s = String(s.dropFirst(p.count)).trimmingCharacters(in: .whitespaces) }
        if let r = s.range(of: "^\\d{1,2}[.)]\\s+", options: .regularExpression) { s.removeSubrange(r) }
        return s
    }
    static func lines(_ e: PEl) -> [String] { DocLinks.plain(e.text).components(separatedBy: "\n").map(clean).filter { !$0.isEmpty } }

    /// A slide laid out by the Designer is turned back into plain content (title, lines, columns, photos) before reading,
    /// so applying one design never confuses the next — big quote marks and "01"s are decoration, not titles.
    static func canonical(_ els: [PEl]) -> [PEl]? {
        let roled = els.filter { $0.type == "text" && !$0.role.isEmpty }
        guard !roled.isEmpty else { return nil }
        func get(_ r: String) -> [PEl] { roled.filter { $0.role == r }.sorted { $0.id < $1.id } }
        func plain(_ e: PEl) -> String { DocLinks.plain(e.text).trimmingCharacters(in: .whitespacesAndNewlines) }
        var out: [PEl] = [], nid = 1
        func add(_ text: String, _ x: Double, _ y: Double, _ w: Double, size: Double, italic: Bool = false, bullets: Bool = false) {
            guard !text.isEmpty else { return }
            var e = PEl(id: nid, type: "text", x: x, y: y, w: w, h: 100); nid += 1; e.text = text; e.size = size; e.italic = italic; e.bullets = bullets; out.append(e)
        }
        let title = get("title").first.map(plain) ?? "", quote = get("quote").first.map(plain), stat = get("stat").first.map(plain)
        let body = get("body").map(plain).filter { !$0.isEmpty }.joined(separator: "\n")
        let labels = get("label").map(plain), items = get("item").map(plain)
        if let q = quote { add("“" + q + "”", 0, 0, 900, size: 60, italic: true) } else if !title.isEmpty { add(title, 0, 0, 900, size: 60, italic: get("title").first?.italic ?? false) }
        if let by = get("by").first.map(plain) { add("— " + by.trimmingCharacters(in: CharacterSet(charactersIn: "—–- ")), 0, 420, 900, size: 20) }
        var lines: [String] = []
        if labels.count == items.count && !labels.isEmpty { lines = zip(labels, items).map { "\($0) \($1)" } } else { lines = items }
        if let s = stat {
            if title.isEmpty || quote != nil { add(s, 0, 0, 900, size: 60); if !body.isEmpty { add(body, 0, 200, 900, size: 24) } }
            else { lines.insert(s + (body.isEmpty ? "" : " " + body), at: 0) }
        } else if !body.isEmpty { lines += body.components(separatedBy: "\n") }
        let heads = get("colhead").map(plain), cols = get("colbody").map(plain)
        if cols.count == 2 {
            for i in 0..<2 { add(([heads.indices.contains(i) ? heads[i] : ""] + cols[i].components(separatedBy: "\n")).filter { !$0.isEmpty }.joined(separator: "\n"), Double(i) * 480, 200, 400, size: 24, bullets: true) }
        }
        if !lines.isEmpty { add(lines.joined(separator: "\n"), 0, 200, 900, size: 24, bullets: lines.count > 1) }
        out += els.filter { $0.type == "image" && !$0.fit }
        return out
    }

    static func read(_ els: [PEl]) -> SlideRead {
        if let c = canonical(els) { return read(c) }
        var r = SlideRead()
        let texts = els.filter { $0.type == "text" && !DocLinks.plain($0.text).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.size >= 12 }.sorted { ($0.y, $0.x) < ($1.y, $1.x) }
        r.images = els.filter { $0.type == "image" && !$0.src.isEmpty && $0.w * $0.h > 120 * 90 }
        guard !texts.isEmpty else { r.intent = r.images.count > 1 ? .gallery : r.images.isEmpty ? .title : .photo; return r }
        // the title: the biggest text, preferring heading fonts and the top of the slide
        let title = texts.max { a, b in
            func s(_ e: PEl) -> Double { e.size + (e.font == "@heading" ? 6 : 0) + (e.bold ? 3 : 0) - e.y / 200 - (e.bullets ? 20 : 0) }
            return s(a) < s(b)
        }!
        r.title = lines(title).joined(separator: " ")
        var others = texts.filter { $0.id != title.id }
        // attribution line (— Name) belongs to a quote
        var attribution = ""
        if let a = others.first(where: { let t = DocLinks.plain($0.text).trimmingCharacters(in: .whitespaces); return t.hasPrefix("—") || t.hasPrefix("–") || t.hasPrefix("- ") || t.hasPrefix("~") }) {
            attribution = DocLinks.plain(a.text).trimmingCharacters(in: CharacterSet(charactersIn: "—–-~ \n")); others.removeAll { $0.id == a.id }
        }
        // two text blocks side by side = columns
        let body = others.filter { lines($0).count > 1 || $0.bullets }
        if body.count == 2, abs(body[0].y - body[1].y) < 60, body[0].x + body[0].w <= body[1].x + 20 || body[1].x + body[1].w <= body[0].x + 20 {
            r.columns = body.sorted { $0.x < $1.x }.map(lines); others.removeAll { o in body.contains { $0.id == o.id } }
        }
        for o in others {
            let ls = lines(o)
            if r.subtitle.isEmpty, ls.count == 1, !o.bullets, r.bullets.isEmpty, ls[0].count <= 110 { r.subtitle = ls[0] } else { r.bullets += ls }
        }
        // a quote?
        let rawTitle = DocLinks.plain(title.text).trimmingCharacters(in: .whitespacesAndNewlines)
        let quoteMarks = ["“", "\"", "‘", "«"]
        if quoteMarks.contains(where: rawTitle.hasPrefix) || (title.italic && rawTitle.count > 30) || (!attribution.isEmpty && rawTitle.count > 25) {
            r.quote = (rawTitle.trimmingCharacters(in: CharacterSet(charactersIn: "“”\"‘’«» ")), attribution.isEmpty ? r.subtitle : attribution)
        }
        // a headline number?
        for candidate in [r.title] + r.bullets.prefix(1) + [r.subtitle] where !candidate.isEmpty && candidate.count <= 90 {
            let ns = candidate as NSString
            if let m = statRE.firstMatch(in: candidate, range: NSRange(location: 0, length: ns.length)) {
                let v = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
                let rest = ns.substring(from: m.range.location + m.range.length).trimmingCharacters(in: CharacterSet(charactersIn: " :–—-,."))
                if v.count <= 9, v.rangeOfCharacter(from: .decimalDigits) != nil, !(candidate == r.title && datedRE.firstMatch(in: v, range: NSRange(location: 0, length: (v as NSString).length)) != nil && v.count == 4) {
                    let label = !rest.isEmpty ? rest : (candidate == r.title ? (r.subtitle.isEmpty ? (r.bullets.first ?? "") : r.subtitle) : r.title)
                    r.stat = (v, label); break
                }
            }
        }
        // dates or steps at the start of each bullet = a timeline
        let items = r.bullets
        if items.count >= 3 {
            var dated: [(String, String)] = []
            for b in items {
                let ns = b as NSString
                if let m = datedRE.firstMatch(in: b, range: NSRange(location: 0, length: ns.length)) {
                    let label = ns.substring(with: m.range(at: 1)); var rest = ns.substring(from: m.range.location + m.range.length)
                    rest = rest.trimmingCharacters(in: CharacterSet(charactersIn: " :–—-,.")); dated.append((label, rest))
                }
            }
            if Double(dated.count) >= Double(items.count) * 0.66 { r.dated = dated }
        }
        // decide
        let numbered = texts.contains { DocLinks.plain($0.text).range(of: "(^|\\n)\\s*\\d{1,2}[.)]\\s", options: .regularExpression) != nil }
        if r.quote != nil { r.intent = .quote }
        else if r.stat != nil && r.bullets.count <= 2 { r.intent = .stat }
        else if !r.dated.isEmpty { r.intent = .timeline }
        else if r.columns.count == 2 || r.title.range(of: "\\b(vs\\.?|versus)\\b", options: [.regularExpression, .caseInsensitive]) != nil { r.intent = .comparison }
        else if r.images.count >= 2 { r.intent = .gallery }
        else if r.images.count == 1 { r.intent = .photo }
        else if numbered && r.bullets.count >= 2 { r.intent = .steps }
        else if r.bullets.count >= 2 { r.intent = .list }
        else if !r.subtitle.isEmpty || r.bullets.count == 1 { r.intent = .title; if r.subtitle.isEmpty { r.subtitle = r.bullets.removeFirst() } }
        else if r.title.count > 45 { r.intent = .statement }
        else { r.intent = .section }
        if r.intent == .comparison && r.columns.isEmpty { let b = r.bullets; let h = (b.count + 1) / 2; r.columns = [Array(b.prefix(h)), Array(b.dropFirst(h))] }
        return r
    }
}

// MARK: - 2. Apple Intelligence (optional, on-device)

enum DesignAI {
    static var available: Bool { if case .available = SystemLanguageModel.default.availability { return true }; return false }
    static func withTimeout<T: Sendable>(_ s: Double, _ work: @escaping @Sendable () async -> T?) async -> T? {
        await withTaskGroup(of: T?.self) { g in
            g.addTask { await work() }; g.addTask { try? await Task.sleep(for: .seconds(s)); return nil }
            let first = await g.next() ?? nil; g.cancelAll(); return first
        }
    }
    /// Asks the on-device model which kind of slide this is. Returns nil when unavailable or unsure.
    static func classify(_ r: SlideRead) async -> SlideIntent? {
        guard available, !r.isEmpty else { return nil }
        let body = ([r.title, r.subtitle] + r.bullets + r.columns.flatMap { $0 }).filter { !$0.isEmpty }.joined(separator: "\n")
        let prompt = """
        Here is the text of a presentation slide:
        \(body)

        Which ONE kind of slide is it?
        title — an opening slide: a title and maybe a subtitle
        section — a short header introducing a part of the talk
        statement — one bold sentence that is the whole point
        list — several separate points of similar weight
        steps — an ordered process the audience follows
        timeline — things in time order: history, a journey, a roadmap, dates or phases
        stat — one key number is the point
        quote — words someone said
        comparison — two sides or options compared
        Reply with the one word only.
        """
        let answer: String? = await withTimeout(8) {
            let s = LanguageModelSession(instructions: "You classify presentation slides. Reply with a single word from the list given.")
            return try? await s.respond(to: prompt).content
        }
        guard let a = answer?.lowercased(), let i = SlideIntent.allCases.first(where: { a.contains($0.rawValue) }) else { return nil }
        // only trust answers the content can support
        switch i {
        case .stat: return r.stat != nil ? i : nil
        case .quote: return r.quote != nil || r.title.count > 25 ? i : nil
        case .timeline, .steps: return r.bullets.count >= 3 ? i : nil
        case .list: return r.bullets.count >= 2 ? i : nil
        case .comparison: return r.columns.count == 2 || r.bullets.count >= 2 ? i : nil
        case .title, .section, .statement: return r.bullets.count <= 1 ? i : nil
        case .photo, .gallery: return nil
        }
    }
    /// Rewrites bullets to be short and punchy (same meaning, same count).
    static func tighten(_ lines: [String]) async -> [String]? {
        guard available, !lines.isEmpty else { return nil }
        let prompt = "Rewrite each of these presentation bullet points to be short and punchy, at most 8 words each, keeping the meaning. Return exactly \(lines.count) lines, one per bullet, with no numbering or bullet symbols:\n" + lines.joined(separator: "\n")
        let answer: String? = await withTimeout(20) {
            let s = LanguageModelSession(instructions: "You edit presentation slides. Be concise and keep the author's meaning and tone.")
            return try? await s.respond(to: prompt).content
        }
        let out = (answer ?? "").components(separatedBy: "\n").map(SlideReader.clean).filter { !$0.isEmpty }
        return out.count == lines.count ? out : nil
    }
}

// MARK: - Photos: keep the subject in frame (Vision saliency)

enum Saliency {
    private static var cache: [Int: (Double, Double)] = [:]
    /// The focal point of a photo as fractions (0…1 from the left and top).
    static func focus(_ src: String) -> (Double, Double) {
        let key = src.hashValue; if let f = cache[key] { return f }
        var f = (0.5, 0.5)
        if let comma = src.firstIndex(of: ","), let d = Data(base64Encoded: String(src[src.index(after: comma)...])), let img = NSImage(data: d),
           let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            let req = VNGenerateAttentionBasedSaliencyImageRequest()
            if (try? VNImageRequestHandler(cgImage: cg).perform([req])) != nil, let objs = req.results?.first?.salientObjects, !objs.isEmpty {
                let box = objs.map(\.boundingBox).reduce(objs[0].boundingBox) { $0.union($1) }
                f = (Double(box.midX), 1 - Double(box.midY))
            }
        }
        cache[key] = f; return f
    }
    static func aspect(_ src: String) -> Double {
        guard let comma = src.firstIndex(of: ","), let d = Data(base64Encoded: String(src[src.index(after: comma)...])), let rep = NSBitmapImageRep(data: d), rep.pixelsHigh > 0 else { return 1.5 }
        return Double(rep.pixelsWide) / Double(rep.pixelsHigh)
    }
}

// MARK: - Icons that match the words

enum IconPicker {
    static let stop: Set<String> = ["the", "and", "for", "with", "our", "your", "you", "are", "was", "were", "that", "this", "from", "into", "over", "more", "less", "than", "have", "has", "will", "can", "all", "new", "get", "make", "use", "per", "via", "not", "but", "its", "their", "they", "them", "who", "how", "why", "what", "when", "where", "which", "about", "each", "every", "also", "just", "very", "most"]
    private static var index: [String: [String]] = {
        var idx: [String: [String]] = [:]
        let allowed = Set(SymbolCatalogue.names)
        for (name, words) in SymbolCatalogue.keywords where allowed.contains(name) { for w in words { idx[w.lowercased(), default: []].append(name) } }
        for name in SymbolCatalogue.names { for part in name.split(separator: ".") where part.count > 2 { idx[String(part), default: []].append(name) } }
        return idx
    }()
    /// Everyday presentation words → a clear icon. Checked before the full catalogue.
    static let vocab: [String: String] = [
        "price": "tag", "prices": "tag", "pricing": "tag", "cost": "tag", "costs": "tag", "cheap": "tag", "affordable": "tag", "discount": "percent", "sale": "percent",
        "payment": "creditcard", "payments": "creditcard", "pay": "creditcard", "money": "banknote", "revenue": "chart.line.uptrend.xyaxis", "profit": "chart.line.uptrend.xyaxis", "budget": "banknote", "funding": "banknote", "invest": "banknote", "investment": "banknote",
        "growth": "chart.line.uptrend.xyaxis", "grow": "chart.line.uptrend.xyaxis", "sales": "chart.bar", "results": "chart.bar", "data": "cylinder", "analytics": "chart.pie", "metrics": "chart.bar", "report": "doc.text",
        "secure": "lock.shield", "security": "lock.shield", "safe": "lock.shield", "safety": "shield", "privacy": "hand.raised", "private": "lock",
        "delivery": "shippingbox", "deliver": "shippingbox", "shipping": "shippingbox", "logistics": "truck.box", "order": "bag", "orders": "bag", "shop": "bag", "store": "storefront",
        "customer": "person.2", "customers": "person.2", "people": "person.3", "team": "person.3", "staff": "person.3", "hire": "person.badge.plus", "hiring": "person.badge.plus", "community": "person.3",
        "support": "questionmark.bubble", "help": "questionmark.circle", "service": "hand.thumbsup", "friendly": "face.smiling", "happy": "face.smiling", "feedback": "bubble.left.and.bubble.right",
        "fast": "bolt", "faster": "bolt", "speed": "bolt", "quick": "bolt", "instant": "bolt", "time": "clock", "hours": "clock", "schedule": "calendar", "deadline": "calendar", "plan": "calendar",
        "global": "globe", "world": "globe", "worldwide": "globe", "international": "globe", "countries": "globe", "travel": "airplane", "location": "mappin.and.ellipse", "local": "mappin.and.ellipse",
        "mobile": "iphone", "phone": "phone", "app": "app", "apps": "app", "web": "globe", "website": "safari", "cloud": "cloud", "server": "server.rack", "software": "laptopcomputer", "computer": "desktopcomputer",
        "email": "envelope", "message": "message", "chat": "bubble.left", "call": "phone", "contact": "envelope",
        "idea": "lightbulb", "ideas": "lightbulb", "innovation": "lightbulb", "creative": "paintbrush", "design": "paintpalette", "goal": "target", "goals": "target", "target": "target", "mission": "flag", "vision": "eye",
        "quality": "star", "award": "trophy", "win": "trophy", "success": "checkmark.seal", "launch": "paperplane", "start": "flag", "build": "hammer", "tools": "wrench.and.screwdriver", "research": "magnifyingglass", "search": "magnifyingglass",
        "learn": "book", "learning": "book", "education": "graduationcap", "training": "graduationcap", "school": "graduationcap", "health": "heart", "care": "heart", "love": "heart",
        "green": "leaf", "eco": "leaf", "environment": "leaf", "sustainable": "leaf", "energy": "bolt", "carbon": "leaf", "nature": "leaf", "food": "fork.knife", "coffee": "cup.and.saucer",
        "home": "house", "office": "building.2", "company": "building.2", "business": "briefcase", "partner": "handshake", "partners": "handshake", "partnership": "handshake", "deal": "handshake",
        "music": "music.note", "video": "play.rectangle", "photo": "photo", "camera": "camera", "news": "newspaper", "event": "calendar", "events": "calendar", "gift": "gift", "games": "gamecontroller",
    ]
    static func icon(for text: String) -> String? {
        let words = text.lowercased().components(separatedBy: CharacterSet.letters.inverted).filter { $0.count > 2 && !stop.contains($0) }
        let valid = Set(SymbolCatalogue.names)
        for w in words.sorted(by: { $0.count > $1.count }) { if let n = vocab[w], valid.contains(n) || NSImage(systemSymbolName: n, accessibilityDescription: nil) != nil { return n } }
        var best: (String, Int)?
        for (i, w) in words.sorted(by: { $0.count > $1.count }).enumerated() {
            for cand in [w, w.hasSuffix("s") ? String(w.dropLast()) : w, w.hasSuffix("ing") ? String(w.dropLast(3)) : w] {
                guard let names = index[cand], !names.isEmpty else { continue }
                let pick = names.min { a, b in (a.split(separator: ".").count, a.count) < (b.split(separator: ".").count, b.count) }!
                let score = i * 10 + pick.split(separator: ".").count
                if best == nil || score < best!.1 { best = (pick, score) }
            }
        }
        return best?.0
    }
}

// MARK: - 3. Design models

struct DesignIdea: Identifiable {
    let id: String, name: String
    var els: [PEl], bg: String
    var score: Double
}

struct DesignKit {
    let theme: SlideTheme
    var nid = 1
    init(theme: SlideTheme) { self.theme = theme }
    mutating func next() -> Int { defer { nid += 1 }; return nid }
    func font(_ f: String, _ size: Double, bold: Bool, italic: Bool = false) -> NSFont {
        let fm = NSFontManager.shared; var n = NSFont(name: slideFont(f, theme), size: size) ?? .systemFont(ofSize: size)
        if bold { n = fm.convert(n, toHaveTrait: .boldFontMask) }; if italic { n = fm.convert(n, toHaveTrait: .italicFontMask) }; return n
    }
    /// The largest size (≤ max) at which the text fits the box; `ok` is false if even `min` overflows.
    func fit(_ text: String, w: Double, h: Double, max: Double, min: Double, f: String = "@body", bold: Bool = false, italic: Bool = false, bullets: Bool = false) -> (size: Double, ok: Bool) {
        let shown = bullets ? text.components(separatedBy: "\n").map { "•  " + $0 }.joined(separator: "\n") : text
        var s = max
        while s >= min {
            let style = NSMutableParagraphStyle(); style.lineSpacing = 0
            let r = (shown as NSString).boundingRect(with: CGSize(width: w - 4, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font(f, s, bold: bold, italic: italic), .paragraphStyle: style])
            if r.height <= h * 0.98 { return (s, true) }
            s -= s > 40 ? 4 : 2
        }
        return (min, false)
    }
    mutating func text(_ t: String, _ x: Double, _ y: Double, _ w: Double, _ h: Double, max: Double, min: Double = 14, f: String = "@body", bold: Bool = false, italic: Bool = false,
                       color: String = "fg", align: String = "left", valign: String = "top", bullets: Bool = false, role: String = "", penalty: inout Double) -> PEl {
        let r = fit(t, w: w, h: h, max: max, min: min, f: f, bold: bold, italic: italic, bullets: bullets)
        if !r.ok { penalty += 25 } else if r.size < max * 0.6 { penalty += 6 }
        var e = PEl(id: next(), type: "text", x: x, y: y, w: w, h: h); e.text = t; e.size = r.size; e.font = f; e.bold = bold; e.italic = italic; e.color = color; e.align = align; e.valign = valign; e.bullets = bullets; e.role = role
        return e
    }
    mutating func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double, fill: String = "accent", rad: Double = 0, stroke: String = "", sw: Double = 0) -> PEl {
        var e = PEl(id: next(), type: "rect", x: x, y: y, w: w, h: h); e.fill = fill; e.rad = rad; e.stroke = stroke; e.sw = sw; return e
    }
    mutating func oval(_ x: Double, _ y: Double, _ d: Double, fill: String = "accent") -> PEl { var e = PEl(id: next(), type: "ellipse", x: x, y: y, w: d, h: d); e.fill = fill; return e }
    mutating func photo(_ src: PEl, _ x: Double, _ y: Double, _ w: Double, _ h: Double, rad: Double = 0, penalty: inout Double) -> PEl {
        var e = PEl(id: next(), type: "image", x: x, y: y, w: w, h: h); e.src = src.src; e.rad = rad
        let f = Saliency.focus(src.src); e.fx = f.0; e.fy = f.1
        let a = Saliency.aspect(src.src), box = w / Swift.max(h, 1)
        if Swift.max(a / box, box / a) > 2.4 { penalty += 8 }                    // a very different shape means a heavy crop
        return e
    }
    mutating func icon(_ name: String, _ x: Double, _ y: Double, _ d: Double, color: String = "accent") -> PEl? {
        guard let p = Media.symbolPNG(name, color: NSColor(Color(hex: slideHex(color, theme))), weight: .medium, px: 192) else { return nil }
        var e = PEl(id: next(), type: "image", x: x, y: y, w: d, h: d); e.src = p.dataURL; e.fit = true; return e
    }
}

enum DesignModels {
    typealias Build = (SlideRead, inout DesignKit, inout Double) -> (els: [PEl], bg: String)?
    struct Model { let id: String, name: String; let suits: [SlideIntent: Double]; let build: Build }
    static let W = slideW, H = slideH

    static func bulletsText(_ r: SlideRead) -> String { r.bullets.joined(separator: "\n") }
    static func bodyText(_ r: SlideRead) -> String { r.bullets.isEmpty ? r.subtitle : bulletsText(r) }

    static let all: [Model] = [
        Model(id: "hero", name: "Centred title", suits: [.title: 1, .section: 0.8, .statement: 0.6, .stat: 0.2]) { r, k, p in
            var els: [PEl] = [k.rect(W / 2 - 40, 150, 80, 6)]
            els.append(k.text(r.title, 90, 176, 780, 170, max: 66, min: 30, f: "@heading", bold: true, align: "center", valign: "bottom", role: "title", penalty: &p))
            if !r.subtitle.isEmpty || !r.bullets.isEmpty { els.append(k.text(r.subtitle.isEmpty ? r.bullets.joined(separator: " · ") : r.subtitle, 120, 360, 720, 80, max: 26, min: 16, color: "muted", align: "center", role: "body", penalty: &p)) }
            return (els, "")
        },
        Model(id: "band", name: "Colour block", suits: [.title: 0.9, .section: 1, .statement: 0.5]) { r, k, p in
            var els = [k.rect(0, 0, W * 0.38, H)]
            els.append(k.text(r.title, W * 0.38 + 56, 120, W * 0.62 - 110, 220, max: 58, min: 26, f: "@heading", bold: true, valign: "bottom", role: "title", penalty: &p))
            if !r.subtitle.isEmpty { els.append(k.text(r.subtitle, W * 0.38 + 56, 360, W * 0.62 - 110, 90, max: 24, min: 14, color: "muted", role: "body", penalty: &p)) }
            return (els, "")
        },
        Model(id: "statement", name: "Bold statement", suits: [.statement: 1, .section: 0.6, .quote: 0.3, .title: 0.3]) { r, k, p in
            guard r.bullets.count <= 1 else { return nil }
            let sub = r.subtitle.isEmpty ? (r.bullets.first ?? "") : r.subtitle
            var els = [k.text(r.title, 90, sub.isEmpty ? 90 : 70, 780, sub.isEmpty ? 360 : 300, max: 64, min: 30, f: "@heading", bold: true, color: "bg", align: "center", valign: "middle", role: "title", penalty: &p)]
            if !sub.isEmpty { els.append(k.text(sub, 120, 390, 720, 70, max: 24, min: 14, color: "bg@80", align: "center", role: "body", penalty: &p)) }
            return (els, "accent")
        },
        Model(id: "split-right", name: "Photo right", suits: [.photo: 1, .title: 0.5, .list: 0.4, .stat: 0.3]) { r, k, p in
            guard let img = r.images.first else { return nil }
            var els = [k.photo(img, W / 2, 0, W / 2, H, penalty: &p)]
            els.append(k.text(r.title, 56, 70, W / 2 - 100, 140, max: 44, min: 22, f: "@heading", bold: true, valign: "bottom", role: "title", penalty: &p))
            els.append(k.rect(56, 226, 56, 5))
            let b = bodyText(r); if !b.isEmpty { els.append(k.text(b, 56, 250, W / 2 - 100, 230, max: 24, min: 14, bullets: !r.bullets.isEmpty, role: "body", penalty: &p)) }
            return (els, "")
        },
        Model(id: "split-left", name: "Photo left", suits: [.photo: 0.95, .list: 0.35, .title: 0.45]) { r, k, p in
            guard let img = r.images.first else { return nil }
            var els = [k.photo(img, 0, 0, W * 0.45, H, penalty: &p)]
            els.append(k.text(r.title, W * 0.45 + 50, 70, W * 0.55 - 100, 140, max: 44, min: 22, f: "@heading", bold: true, valign: "bottom", role: "title", penalty: &p))
            els.append(k.rect(W * 0.45 + 50, 226, 56, 5))
            let b = bodyText(r); if !b.isEmpty { els.append(k.text(b, W * 0.45 + 50, 250, W * 0.55 - 100, 230, max: 24, min: 14, bullets: !r.bullets.isEmpty, role: "body", penalty: &p)) }
            return (els, "")
        },
        Model(id: "full-bleed", name: "Full-bleed photo", suits: [.photo: 0.9, .title: 0.6, .quote: 0.5, .statement: 0.6, .gallery: 0.2]) { r, k, p in
            guard let img = r.images.first, r.bullets.count <= 3 else { return nil }
            var els = [k.photo(img, 0, 0, W, H, penalty: &p), k.rect(0, 0, W, H, fill: "#000000@38")]
            els.append(k.text(r.quote?.text ?? r.title, 60, 250, W - 120, 160, max: 54, min: 24, f: "@heading", bold: r.quote == nil, italic: r.quote != nil, color: "#ffffff", valign: "bottom", role: "title", penalty: &p))
            let sub = r.quote?.by ?? (r.subtitle.isEmpty ? r.bullets.joined(separator: " · ") : r.subtitle)
            if !sub.isEmpty { els.append(k.text(r.quote != nil ? "— " + sub : sub, 60, 420, W - 120, 70, max: 24, min: 14, color: "#ffffffDD", role: r.quote != nil ? "by" : "body", penalty: &p)) }
            return (els, "")
        },
        Model(id: "cards", name: "Cards", suits: [.list: 1, .steps: 0.9, .comparison: 0.3]) { r, k, p in
            let items = r.bullets; guard (2...4).contains(items.count), items.allSatisfy({ $0.count <= 120 }) else { return nil }
            var els = [k.text(r.title, 56, 40, W - 112, 80, max: 40, min: 22, f: "@heading", bold: true, valign: "middle", role: "title", penalty: &p)]
            let gap = 22.0, cw = (W - 112 - gap * Double(items.count - 1)) / Double(items.count)
            let icons = items.map { IconPicker.icon(for: $0) }, useIcons = icons.allSatisfy { $0 != nil }        // icons for every card, or numbers for every card
            for (i, t) in items.enumerated() {
                let x = 56 + Double(i) * (cw + gap)
                els.append(k.rect(x, 150, cw, 320, fill: "accent@12", rad: 18))
                if useIcons, let ic = icons[i], let e = k.icon(ic, x + 24, 176, 44) { els.append(e) }
                else { els.append(k.text(String(format: "%02d", i + 1), x + 24, 170, 80, 50, max: 34, min: 20, f: "@heading", bold: true, color: "accent", role: "deco", penalty: &p)) }
                els.append(k.text(t, x + 24, 240, cw - 48, 210, max: 24, min: 13, role: "item", penalty: &p))
            }
            return (els, "")
        },
        Model(id: "icons", name: "Icon list", suits: [.list: 0.95, .steps: 0.6]) { r, k, p in
            let items = r.bullets; guard (2...6).contains(items.count) else { return nil }
            let icons = items.map { IconPicker.icon(for: $0) }; guard icons.compactMap({ $0 }).count >= (items.count + 1) / 2 else { return nil }
            var els = [k.text(r.title, 56, 40, W - 112, 80, max: 40, min: 22, f: "@heading", bold: true, valign: "middle", role: "title", penalty: &p)]
            let two = items.count > 3, rows = two ? (items.count + 1) / 2 : items.count, colW = two ? (W - 112 - 40) / 2 : W - 112, rowH = min(110, 340 / Double(rows))
            for (i, t) in items.enumerated() {
                let col = two ? i / rows : 0, row = two ? i % rows : i, x = 56 + Double(col) * (colW + 40), y = 150 + Double(row) * rowH
                els.append(k.oval(x, y + (rowH - 56) / 2 - 4, 56, fill: "accent@14"))
                if let n = icons[i], let e = k.icon(n, x + 13, y + (rowH - 56) / 2 + 9, 30) { els.append(e) }
                els.append(k.text(t, x + 76, y, colW - 80, rowH - 8, max: 24, min: 13, valign: "middle", role: "item", penalty: &p))
            }
            return (els, "")
        },
        Model(id: "numbered", name: "Numbered", suits: [.steps: 1, .list: 0.75]) { r, k, p in
            let items = r.bullets; guard (2...6).contains(items.count) else { return nil }
            var els = [k.text(r.title, 56, 40, W - 112, 80, max: 40, min: 22, f: "@heading", bold: true, valign: "middle", role: "title", penalty: &p)]
            let cols = items.count <= 3 ? items.count : 3, rows = (items.count + cols - 1) / cols, cw = (W - 112 - 30 * Double(cols - 1)) / Double(cols), rh = 340 / Double(rows)
            for (i, t) in items.enumerated() {
                let x = 56 + Double(i % cols) * (cw + 30), y = 150 + Double(i / cols) * rh
                els.append(k.text(String(format: "%02d", i + 1), x, y, cw, 60, max: 48, min: 28, f: "@heading", bold: true, color: "accent", role: "deco", penalty: &p))
                els.append(k.rect(x, y + 64, 40, 4, fill: "muted"))
                els.append(k.text(t, x, y + 80, cw, rh - 90, max: 22, min: 13, role: "item", penalty: &p))
            }
            return (els, "")
        },
        Model(id: "minimal", name: "Clean list", suits: [.list: 0.8, .steps: 0.6, .comparison: 0.2, .title: 0.2]) { r, k, p in
            guard !r.bullets.isEmpty || !r.subtitle.isEmpty else { return nil }
            var els = [k.text(r.title, 64, 52, W - 128, 90, max: 44, min: 22, f: "@heading", bold: true, valign: "bottom", role: "title", penalty: &p), k.rect(64, 156, 64, 5)]
            els.append(k.text(bodyText(r), 64, 186, W - 128, 300, max: 30, min: 14, bullets: !r.bullets.isEmpty, role: "body", penalty: &p))
            return (els, "")
        },
        Model(id: "stat", name: "Big number", suits: [.stat: 1]) { r, k, p in
            guard let s = r.stat else { return nil }
            var els: [PEl] = []
            if r.title != s.value && !r.title.hasPrefix(s.value) { els.append(k.text(r.title, 64, 48, W - 128, 60, max: 26, min: 16, bold: true, color: "muted", role: "title", penalty: &p)) }
            els.append(k.text(s.value, 60, 120, W - 120, 220, max: 180, min: 60, f: "@heading", bold: true, color: "accent", valign: "bottom", role: "stat", penalty: &p))
            els.append(k.rect(64, 360, 80, 6))
            if !s.label.isEmpty { els.append(k.text(s.label, 64, 384, W - 128, 110, max: 30, min: 16, role: "body", penalty: &p)) }
            return (els, "")
        },
        Model(id: "stat-split", name: "Number panel", suits: [.stat: 0.9]) { r, k, p in
            guard let s = r.stat else { return nil }
            var els = [k.rect(0, 0, W * 0.45, H)]
            els.append(k.text(s.value, 30, 120, W * 0.45 - 60, 300, max: 150, min: 50, f: "@heading", bold: true, color: "bg", align: "center", valign: "middle", role: "stat", penalty: &p))
            let head = r.title.hasPrefix(s.value) ? s.label : r.title
            els.append(k.text(head, W * 0.45 + 50, 110, W * 0.55 - 100, 160, max: 40, min: 20, f: "@heading", bold: true, valign: "bottom", role: "title", penalty: &p))
            let detail = r.title.hasPrefix(s.value) ? r.subtitle : s.label
            if !detail.isEmpty { els.append(k.text(detail, W * 0.45 + 50, 290, W * 0.55 - 100, 170, max: 24, min: 14, color: "muted", role: "body", penalty: &p)) }
            return (els, "")
        },
        Model(id: "quote", name: "Quote", suits: [.quote: 1, .statement: 0.4]) { r, k, p in
            let q = r.quote ?? (r.title, r.subtitle)
            var els = [k.text("“", 60, 10, 200, 200, max: 200, min: 120, f: "@heading", bold: true, color: "accent@60", role: "deco", penalty: &p)]
            els.append(k.text(q.text, 110, 120, W - 220, 250, max: 44, min: 20, f: "@heading", italic: true, align: "center", valign: "middle", role: "quote", penalty: &p))
            if !q.by.isEmpty { els.append(k.text("— " + q.by, 110, 396, W - 220, 50, max: 24, min: 14, color: "accent", align: "center", role: "by", penalty: &p)) }
            return (els, "")
        },
        Model(id: "timeline", name: "Timeline", suits: [.timeline: 1, .steps: 0.75]) { r, k, p in
            let items: [(String, String)] = !r.dated.isEmpty ? r.dated : r.bullets.enumerated().map { ("Step \($0.offset + 1)", $0.element) }
            guard (3...6).contains(items.count) else { return nil }
            var els = [k.text(r.title, 56, 40, W - 112, 80, max: 40, min: 22, f: "@heading", bold: true, valign: "middle", role: "title", penalty: &p), k.rect(56, 286, W - 112, 4, fill: "accent@35")]
            let step = (W - 112) / Double(items.count)
            for (i, it) in items.enumerated() {
                let cx = 56 + step * (Double(i) + 0.5)
                els.append(k.oval(cx - 11, 277, 22))
                els.append(k.text(it.0, cx - step / 2 + 8, 200, step - 16, 66, max: 30, min: 14, f: "@heading", bold: true, color: "accent", align: "center", valign: "bottom", role: "label", penalty: &p))
                els.append(k.text(it.1, cx - step / 2 + 8, 318, step - 16, 170, max: 20, min: 12, align: "center", role: "item", penalty: &p))
            }
            return (els, "")
        },
        Model(id: "comparison", name: "Side by side", suits: [.comparison: 1, .list: 0.3]) { r, k, p in
            let cols = r.columns.count == 2 ? r.columns : (r.bullets.count >= 2 ? [Array(r.bullets.prefix((r.bullets.count + 1) / 2)), Array(r.bullets.dropFirst((r.bullets.count + 1) / 2))] : [])
            guard cols.count == 2, !cols[0].isEmpty, !cols[1].isEmpty else { return nil }
            var els = [k.text(r.title, 56, 36, W - 112, 76, max: 40, min: 22, f: "@heading", bold: true, align: "center", valign: "middle", role: "title", penalty: &p)]
            let cw = (W - 112 - 40) / 2
            for (i, c) in cols.enumerated() {
                let x = 56 + Double(i) * (cw + 40), head = cols[i].count > 1 && c[0].count <= 30 ? c[0] : "", rest = head.isEmpty ? c : Array(c.dropFirst())
                els.append(k.rect(x, 130, cw, 360, fill: i == 0 ? "accent@12" : "muted@14", rad: 18))
                if !head.isEmpty { els.append(k.text(head, x + 26, 148, cw - 52, 50, max: 28, min: 16, f: "@heading", bold: true, color: i == 0 ? "accent" : "fg", role: "colhead", penalty: &p)) }
                els.append(k.text(rest.joined(separator: "\n"), x + 26, head.isEmpty ? 156 : 206, cw - 52, head.isEmpty ? 310 : 260, max: 24, min: 13, bullets: true, role: "colbody", penalty: &p))
            }
            els.append(k.oval(W / 2 - 24, 286, 48, fill: "bg")); els.append(k.text("vs", W / 2 - 24, 294, 48, 32, max: 18, min: 12, bold: true, color: "muted", align: "center", role: "deco", penalty: &p))
            return (els, "")
        },
        Model(id: "gallery", name: "Photo grid", suits: [.gallery: 1, .photo: 0.3]) { r, k, p in
            let imgs = Array(r.images.prefix(4)); guard imgs.count >= 2 else { return nil }
            var els = [k.text(r.title, 56, 30, W - 112, 70, max: 36, min: 20, f: "@heading", bold: true, valign: "middle", role: "title", penalty: &p)]
            let top = 116.0, h = H - top - 40, gap = 14.0, wAll = W - 112
            switch imgs.count {
            case 2: for i in 0..<2 { els.append(k.photo(imgs[i], 56 + Double(i) * (wAll + gap) / 2, top, (wAll - gap) / 2, h, rad: 14, penalty: &p)) }
            case 3: els.append(k.photo(imgs[0], 56, top, wAll * 0.6 - gap / 2, h, rad: 14, penalty: &p))
                for i in 0..<2 { els.append(k.photo(imgs[i + 1], 56 + wAll * 0.6 + gap / 2, top + Double(i) * (h + gap) / 2, wAll * 0.4 - gap / 2, (h - gap) / 2, rad: 14, penalty: &p)) }
            default: for i in 0..<4 { els.append(k.photo(imgs[i], 56 + Double(i % 2) * (wAll + gap) / 2, top + Double(i / 2) * (h + gap) / 2, (wAll - gap) / 2, (h - gap) / 2, rad: 14, penalty: &p)) }
            }
            return (els, "")
        },
    ]

    /// Builds every design that suits the slide, scores them and returns the best (most suitable first).
    static func ideas(for r: SlideRead, theme: SlideTheme, limit: Int = 8) -> [DesignIdea] {
        guard !r.isEmpty else { return [] }
        let intent = r.effectiveIntent
        var out: [DesignIdea] = []
        for m in all {
            let fitScore = max(m.suits[intent] ?? 0, (m.suits[r.intent] ?? 0) * 0.9)
            guard fitScore > 0 else { continue }
            var kit = DesignKit(theme: theme), penalty = 0.0
            guard let built = m.build(r, &kit, &penalty) else { continue }
            let hasImages = !r.images.isEmpty, usesImages = built.els.contains { $0.type == "image" && !$0.fit }
            let lost = hasImages && !usesImages ? 18.0 : 0                      // dropping the user's photo is a big cost
            out.append(DesignIdea(id: m.id, name: m.name, els: built.els, bg: built.bg, score: fitScore * 100 - penalty - lost))
        }
        return Array(out.sorted { $0.score > $1.score }.prefix(limit))
    }
}
