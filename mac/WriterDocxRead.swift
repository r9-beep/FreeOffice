// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import AppKit

// Word (.docx) import that keeps comments (with replies and resolved state), tracked changes, footnotes, tables, lists,
// images, links, a table of contents, page size, headers, footers and page numbers.

struct WDocxResult {
    var text = NSMutableAttributedString()
    var comments: [WComment] = []
    var revs: [Int: WRevision] = [:]
    var notes: [Int: String] = [:]
    var page = WPage()
    var margin = 1
    var track = false
    var hasTOC = false
}

final class WDocxReader {
    struct Props {
        var bold: Bool?, italic: Bool?, underline: Bool?, strike: Bool?, color: String?, size: Int?, font: String?, vert: String?, fill: String?, highlight: String?
        mutating func merge(_ e: XMLElement?) {
            guard let e = e else { return }
            func on(_ n: String) -> Bool? { guard let x = e.elements(forName: n).first else { return nil }; let v = x.attribute(forName: "w:val")?.stringValue; return !(v == "0" || v == "false" || v == "off") }
            if let v = on("w:b") { bold = v }; if let v = on("w:i") { italic = v }; if let v = on("w:strike") { strike = v }
            if let u = e.elements(forName: "w:u").first { underline = (u.attribute(forName: "w:val")?.stringValue ?? "single") != "none" }
            if let c = e.elements(forName: "w:color").first?.attribute(forName: "w:val")?.stringValue, c != "auto" { color = c }
            if let s = e.elements(forName: "w:sz").first?.attribute(forName: "w:val")?.stringValue, let v = Int(s) { size = v }
            if let f = e.elements(forName: "w:rFonts").first { font = f.attribute(forName: "w:ascii")?.stringValue ?? f.attribute(forName: "w:hAnsi")?.stringValue ?? font }
            if let v = e.elements(forName: "w:vertAlign").first?.attribute(forName: "w:val")?.stringValue { vert = v }
            if let s = e.elements(forName: "w:shd").first?.attribute(forName: "w:fill")?.stringValue, s != "auto" { fill = s }
            if let h = e.elements(forName: "w:highlight").first?.attribute(forName: "w:val")?.stringValue, h != "none" { highlight = h }
        }
    }
    struct Style { var name: String; var basedOn: String?; var rpr: XMLElement?; var ppr: XMLElement? }

    let dir: URL
    var styles: [String: Style] = [:]
    var defaultRPr: XMLElement?
    var numFmts: [Int: [Int: String]] = [:]             // numId → ilvl → numFmt
    var rels: [String: (type: String, target: String)] = [:]
    var out = WDocxResult()
    var commentIds: [Int: Int] = [:]                    // Word comment id → ours
    var openComments: [Int] = []
    var revMap: [String: Int] = [:]
    var footnoteText: [Int: String] = [:]
    var counters: [Int: [Int: Int]] = [:]
    var nextId = 1
    var defaultPt: Double = 11
    var fieldStack: [(kind: String, url: String?, inResult: Bool)] = []
    var tocSkipping = false
    let fm = NSFontManager.shared

    init(dir: URL) { self.dir = dir }

    static func read(_ url: URL) throws -> WDocxResult {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("docxin-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto"); p.arguments = ["-x", "-k", url.path, tmp.path]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try p.run(); p.waitUntilExit()
        guard p.terminationStatus == 0, FileManager.default.fileExists(atPath: tmp.appendingPathComponent("word/document.xml").path) else { throw XLSXError("That doesn't look like a Word document.") }
        let r = WDocxReader(dir: tmp); return try r.run()
    }

    func xml(_ path: String) -> XMLDocument? { (try? Data(contentsOf: dir.appendingPathComponent(path))).flatMap { try? XMLDocument(data: $0, options: [.nodeLoadExternalEntitiesNever]) } }

    func run() throws -> WDocxResult {
        guard let doc = xml("word/document.xml"), let body = doc.rootElement()?.elements(forName: "w:body").first else { throw XLSXError("That Word document couldn't be read.") }
        loadRels(); loadStyles(); loadNumbering(); loadComments(); loadFootnotes()
        if let s = xml("word/settings.xml") { out.track = s.rootElement()?.elements(forName: "w:trackRevisions").first != nil }
        walk(body)
        if out.text.length > 0, out.text.string.hasSuffix("\n") { out.text.deleteCharacters(in: NSRange(location: out.text.length - 1, length: 1)) }
        // comments that never found their place still come through
        for (_, ours) in commentIds where !out.comments.contains(where: { $0.id == ours }) { _ = ours }
        sectionSettings(body)
        return out
    }

    // MARK: package parts
    func loadRels() {
        guard let r = xml("word/_rels/document.xml.rels")?.rootElement() else { return }
        for e in r.elements(forName: "Relationship") { if let id = e.attribute(forName: "Id")?.stringValue, let t = e.attribute(forName: "Type")?.stringValue, let g = e.attribute(forName: "Target")?.stringValue { rels[id] = (t, g) } }
    }
    func loadStyles() {
        guard let r = xml("word/styles.xml")?.rootElement() else { return }
        defaultRPr = r.elements(forName: "w:docDefaults").first?.elements(forName: "w:rPrDefault").first?.elements(forName: "w:rPr").first
        if let s = defaultRPr?.elements(forName: "w:sz").first?.attribute(forName: "w:val")?.stringValue, let v = Double(s) { defaultPt = v / 2 }
        for s in r.elements(forName: "w:style") {
            guard let id = s.attribute(forName: "w:styleId")?.stringValue else { continue }
            styles[id] = Style(name: (s.elements(forName: "w:name").first?.attribute(forName: "w:val")?.stringValue ?? id).lowercased(), basedOn: s.elements(forName: "w:basedOn").first?.attribute(forName: "w:val")?.stringValue, rpr: s.elements(forName: "w:rPr").first, ppr: s.elements(forName: "w:pPr").first)
        }
    }
    func loadNumbering() {
        guard let r = xml("word/numbering.xml")?.rootElement() else { return }
        var abstracts: [Int: [Int: String]] = [:]
        for a in r.elements(forName: "w:abstractNum") {
            guard let id = Int(a.attribute(forName: "w:abstractNumId")?.stringValue ?? "") else { continue }
            for l in a.elements(forName: "w:lvl") { if let il = Int(l.attribute(forName: "w:ilvl")?.stringValue ?? ""), let f = l.elements(forName: "w:numFmt").first?.attribute(forName: "w:val")?.stringValue { abstracts[id, default: [:]][il] = f } }
        }
        for n in r.elements(forName: "w:num") {
            if let id = Int(n.attribute(forName: "w:numId")?.stringValue ?? ""), let a = Int(n.elements(forName: "w:abstractNumId").first?.attribute(forName: "w:val")?.stringValue ?? "") { numFmts[id] = abstracts[a] ?? [:] }
        }
    }
    func plainText(_ e: XMLElement) -> String { e.elements(forName: "w:p").map { p in p.xpathText() }.joined(separator: "\n") }
    func loadComments() {
        guard let r = xml("word/comments.xml")?.rootElement() else { return }
        var done: [String: Bool] = [:]
        if let ex = xml("word/commentsExtended.xml")?.rootElement() { for c in ex.children ?? [] { if let e = c as? XMLElement, let id = e.attribute(forName: "w15:paraId")?.stringValue { done[id] = e.attribute(forName: "w15:done")?.stringValue == "1" } } }
        for c in r.elements(forName: "w:comment") {
            guard let wid = Int(c.attribute(forName: "w:id")?.stringValue ?? "") else { continue }
            let paras = c.elements(forName: "w:p")
            var main = "", replies: [WReply] = []
            for (i, p) in paras.enumerated() {
                let t = p.xpathText().trimmingCharacters(in: .whitespaces)
                if i > 0, t.hasPrefix("↳ ") { let body = String(t.dropFirst(2)); let parts = body.split(separator: ":", maxSplits: 1).map(String.init); replies.append(WReply(author: parts.count > 1 ? parts[0] : "Someone", date: 0, text: (parts.count > 1 ? parts[1] : body).trimmingCharacters(in: .whitespaces))) }
                else { main += (main.isEmpty ? "" : "\n") + t }
            }
            let id = nextId; nextId += 1
            let lastPara = paras.last?.attribute(forName: "w14:paraId")?.stringValue ?? ""
            out.comments.append(WComment(id: id, author: c.attribute(forName: "w:author")?.stringValue ?? "Someone", date: parseDate(c.attribute(forName: "w:date")?.stringValue), text: main, resolved: done[lastPara] ?? false, replies: replies))
            commentIds[wid] = id
        }
    }
    func loadFootnotes() {
        guard let r = xml("word/footnotes.xml")?.rootElement() else { return }
        for f in r.elements(forName: "w:footnote") {
            guard let id = Int(f.attribute(forName: "w:id")?.stringValue ?? ""), id > 0, f.attribute(forName: "w:type") == nil else { continue }
            footnoteText[id] = f.elements(forName: "w:p").map { $0.xpathText() }.joined(separator: " ").trimmingCharacters(in: .whitespaces)
        }
    }
    func parseDate(_ s: String?) -> Double { s.flatMap { ISO8601DateFormatter().date(from: $0) }?.timeIntervalSince1970 ?? 0 }

    // MARK: properties
    func chain(_ id: String?) -> [Style] {
        var out: [Style] = [], cur = id, guardN = 0
        while let c = cur, let s = styles[c], guardN < 12 { out.insert(s, at: 0); cur = s.basedOn; guardN += 1 }
        return out
    }
    func props(style: String?, charStyle: String?, direct: XMLElement?) -> Props {
        var p = Props(); p.merge(defaultRPr)
        for s in chain(style) { p.merge(s.rpr) }
        for s in chain(charStyle) { p.merge(s.rpr) }
        p.merge(direct); return p
    }
    func font(_ p: Props, size override: CGFloat? = nil, bold: Bool? = nil) -> NSFont {
        let base = WriterDoc.base
        var f = base
        if let name = p.font, let g = NSFont(name: name, size: 16) ?? (NSFontManager.shared.availableFontFamilies.contains(name) ? fm.font(withFamily: name, traits: [], weight: 5, size: 16) : nil) { f = g }
        let pt = Double(p.size ?? Int(defaultPt * 2)) / 2
        f = fm.convert(f, toSize: override ?? CGFloat((pt / 0.75).rounded()))
        if (bold ?? p.bold) == true { f = fm.convert(f, toHaveTrait: .boldFontMask) } else { f = fm.convert(f, toNotHaveTrait: .boldFontMask) }
        if p.italic == true { f = fm.convert(f, toHaveTrait: .italicFontMask) } else { f = fm.convert(f, toNotHaveTrait: .italicFontMask) }
        return f
    }
    func color(_ hex: String?) -> NSColor? {
        guard let h = hex, h.count == 6, let v = UInt32(h, radix: 16) else { return nil }
        return NSColor(red: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }
    func highlightColor(_ n: String) -> NSColor? {
        switch n { case "yellow": return NSColor(red: 1, green: 0.95, blue: 0.5, alpha: 1); case "green", "brightGreen": return NSColor(red: 0.78, green: 0.94, blue: 0.83, alpha: 1)
        case "cyan", "blue": return NSColor(red: 0.81, green: 0.88, blue: 1, alpha: 1); case "magenta", "red": return NSColor(red: 1, green: 0.82, blue: 0.9, alpha: 1); default: return NSColor(white: 0.85, alpha: 1) }
    }

    // MARK: walking the body
    func walk(_ parent: XMLElement) {
        for case let e as XMLElement in parent.children ?? [] {
            switch e.name {
            case "w:p": paragraph(e)
            case "w:tbl": table(e)
            case "w:sdt":
                let docPart = e.xpathText("w:sdtPr/w:docPartObj/w:docPartGallery/@w:val")
                if docPart.lowercased().contains("table of contents") { out.hasTOC = true; placeTOC() }
                else if let c = e.elements(forName: "w:sdtContent").first { walk(c) }
            default: break
            }
        }
    }
    func placeTOC() { out.text.append(NSAttributedString(string: "\u{FFFD}TOC\n", attributes: [.font: WriterDoc.base])) }

    func paragraph(_ p: XMLElement) {
        let ppr = p.elements(forName: "w:pPr").first
        let styleId = ppr?.elements(forName: "w:pStyle").first?.attribute(forName: "w:val")?.stringValue
        let sname = (styleId.flatMap { styles[$0]?.name } ?? styleId ?? "").lowercased()
        // A paragraph that begins a TOC field (or sits inside one): the TOC is rebuilt from the headings instead.
        if p.xpathText(".//w:instrText").contains("TOC ") && !out.hasTOC { out.hasTOC = true; placeTOC(); tocSkipping = true }
        if tocSkipping {
            if p.elements(forName: "w:r").contains(where: { $0.elements(forName: "w:fldChar").first?.attribute(forName: "w:fldCharType")?.stringValue == "end" }) { tocSkipping = false }
            return
        }
        if sname.hasPrefix("toc ") || sname == "toc heading" { return }
        var heading = 0
        if sname.hasPrefix("heading ") { heading = min(Int(sname.dropFirst(8)) ?? 3, 3) } else if sname == "title" { heading = 0 }
        let isTitle = sname == "title", isSub = sname == "subtitle"

        // lists
        var marker = "", level = 0, listed = false
        if let np = ppr?.elements(forName: "w:numPr").first, let nid = Int(np.elements(forName: "w:numId").first?.attribute(forName: "w:val")?.stringValue ?? ""), nid != 0 {
            level = Int(np.elements(forName: "w:ilvl").first?.attribute(forName: "w:val")?.stringValue ?? "0") ?? 0
            let fmt = numFmts[nid]?[level] ?? "bullet"; listed = true
            if fmt == "bullet" { marker = String(bulletChars[level % 3]) + "\t" }
            else { var c = counters[nid] ?? [:]; c[level, default: 0] += 1; for k in c.keys where k > level { c[k] = nil }; counters[nid] = c; marker = "\(c[level] ?? 1).\t" }
        }
        let attrs = NSMutableAttributedString()
        let pprops = props(style: styleId, charStyle: nil, direct: nil)
        var base = font(pprops)
        var textColor = color(pprops.color) ?? .black
        if heading > 0 || isTitle { base = fm.convert(fm.convert(base, toSize: heading == 1 ? 30 : heading == 2 ? 23 : heading == 3 ? 19 : 38), toHaveTrait: .boldFontMask); textColor = .black }
        else if isSub { base = fm.convert(fm.convert(base, toSize: 20), toNotHaveTrait: .boldFontMask); textColor = NSColor(white: 0.4, alpha: 1) }
        if !marker.isEmpty { attrs.append(NSAttributedString(string: marker, attributes: [.font: base, .foregroundColor: NSColor.black])) }
        inlines(p, into: attrs, style: styleId, base: base, color: textColor, heading: heading > 0 || isTitle || isSub)
        // paragraph style
        let ps = NSMutableParagraphStyle()
        var spBefore: CGFloat = 0, spAfter: CGFloat = 6
        if heading == 1 { spBefore = 14; spAfter = 6 } else if heading == 2 { spBefore = 10; spAfter = 4 } else if heading == 3 { spBefore = 8; spAfter = 3 } else if isTitle { spAfter = 8 } else if isSub { spAfter = 14 }
        for s in chain(styleId) + [Style(name: "", basedOn: nil, rpr: nil, ppr: ppr)] {
            guard let pp = s.ppr else { continue }
            if let sp = pp.elements(forName: "w:spacing").first, heading == 0, !isTitle, !isSub {
                if let b = Double(sp.attribute(forName: "w:before")?.stringValue ?? "") { spBefore = CGFloat(b / 20 / 0.75) }
                if let a = Double(sp.attribute(forName: "w:after")?.stringValue ?? "") { spAfter = CGFloat(a / 20 / 0.75) }
                if let l = Double(sp.attribute(forName: "w:line")?.stringValue ?? ""), sp.attribute(forName: "w:lineRule")?.stringValue != "exact", l > 240 { ps.lineHeightMultiple = CGFloat(l / 240) }
            }
            if let jc = pp.elements(forName: "w:jc").first?.attribute(forName: "w:val")?.stringValue { ps.alignment = jc == "center" ? .center : jc == "right" ? .right : jc == "both" ? .justified : .left }
        }
        ps.paragraphSpacingBefore = spBefore; ps.paragraphSpacing = spAfter
        if listed {
            ps.firstLineHeadIndent = 28 * CGFloat(level); ps.headIndent = 28 * CGFloat(level) + 24
            ps.tabStops = [NSTextTab(textAlignment: .left, location: ps.headIndent)]; ps.defaultTabInterval = 24
        } else if let ind = ppr?.elements(forName: "w:ind").first, let l = Double(ind.attribute(forName: "w:left")?.stringValue ?? ""), l > 0, heading == 0 {
            ps.firstLineHeadIndent = CGFloat(l / 20 / 0.75); ps.headIndent = ps.firstLineHeadIndent
        }
        attrs.append(NSAttributedString(string: "\n", attributes: [.font: base, .foregroundColor: textColor]))
        attrs.addAttribute(.paragraphStyle, value: ps, range: NSRange(location: 0, length: attrs.length))
        out.text.append(attrs)
    }

    func inlines(_ parent: XMLElement, into a: NSMutableAttributedString, style: String?, base: NSFont, color: NSColor, heading: Bool, rev: (kind: String, id: Int)? = nil, link: URL? = nil) {
        for case let e as XMLElement in parent.children ?? [] {
            switch e.name {
            case "w:r": runElement(e, into: a, style: style, base: base, color: color, heading: heading, rev: rev, link: link)
            case "w:hyperlink":
                var u = link
                if let rid = e.attribute(forName: "r:id")?.stringValue, let t = rels[rid]?.target { u = URL(string: t) }
                inlines(e, into: a, style: style, base: base, color: color, heading: heading, rev: rev, link: u)
            case "w:ins", "w:del":
                let kind = e.name == "w:ins" ? "i" : "d"
                let key = "\(kind)|\(e.attribute(forName: "w:author")?.stringValue ?? "")|\(e.attribute(forName: "w:date")?.stringValue ?? "")"
                var id = revMap[key]
                if id == nil { id = nextId; nextId += 1; revMap[key] = id; out.revs[id!] = WRevision(author: e.attribute(forName: "w:author")?.stringValue ?? "Someone", date: parseDate(e.attribute(forName: "w:date")?.stringValue)) }
                inlines(e, into: a, style: style, base: base, color: color, heading: heading, rev: (kind, id!), link: link)
            case "w:commentRangeStart": if let w = Int(e.attribute(forName: "w:id")?.stringValue ?? ""), let c = commentIds[w] { openComments.append(c) }
            case "w:commentRangeEnd": if let w = Int(e.attribute(forName: "w:id")?.stringValue ?? ""), let c = commentIds[w] { openComments.removeAll { $0 == c } }
            case "w:fldSimple", "w:smartTag", "w:sdt", "w:sdtContent":
                let instr = e.attribute(forName: "w:instr")?.stringValue ?? ""
                if instr.contains("PAGE") || instr.contains("TOC") { continue }
                inlines(e, into: a, style: style, base: base, color: color, heading: heading, rev: rev, link: link)
            default: break
            }
        }
    }

    func runElement(_ r: XMLElement, into a: NSMutableAttributedString, style: String?, base: NSFont, color baseColor: NSColor, heading: Bool, rev: (kind: String, id: Int)?, link: URL?) {
        let rpr = r.elements(forName: "w:rPr").first
        let charStyle = rpr?.elements(forName: "w:rStyle").first?.attribute(forName: "w:val")?.stringValue
        var p = props(style: style, charStyle: charStyle, direct: rpr)
        if heading { p.size = nil }
        var f = heading ? fm.convert(base, toSize: base.pointSize) : font(p)
        if heading { if p.italic == true { f = fm.convert(f, toHaveTrait: .italicFontMask) } }
        var at: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: heading ? baseColor : (color(p.color) ?? baseColor)]
        if p.underline == true && link == nil && charStyle != "Hyperlink" { at[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if p.strike == true { at[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if let h = p.highlight, let c = highlightColor(h) { at[.backgroundColor] = c } else if let fill = p.fill, let c = color(fill) { at[.backgroundColor] = c }
        if p.vert == "superscript" { at[.baselineOffset] = f.pointSize * 0.35; at[.font] = fm.convert(f, toSize: f.pointSize * 0.7) }
        if p.vert == "subscript" { at[.baselineOffset] = -f.pointSize * 0.2; at[.font] = fm.convert(f, toSize: f.pointSize * 0.7) }
        if let l = link { at[.link] = l; at[.foregroundColor] = NSColor(red: 0.18, green: 0.43, blue: 0.96, alpha: 1); at[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if let c = openComments.last { at[.foComment] = c }
        if let rv = rev { at[rv.kind == "i" ? .foIns : .foDel] = rv.id }

        func add(_ s: String, _ extra: [NSAttributedString.Key: Any] = [:]) {
            guard !s.isEmpty, !tocSkipping, fieldStack.allSatisfy({ $0.kind != "TOC" }) else { return }
            a.append(NSAttributedString(string: s, attributes: at.merging(extra) { $1 }))
        }
        for case let c as XMLElement in r.children ?? [] {
            switch c.name {
            case "w:fldChar":
                switch c.attribute(forName: "w:fldCharType")?.stringValue { case "begin": fieldStack.append(("", nil, false)); case "separate": if !fieldStack.isEmpty { fieldStack[fieldStack.count - 1].inResult = true }; case "end": _ = fieldStack.popLast(); default: break }
            case "w:instrText":
                let t = c.stringValue ?? ""
                if !fieldStack.isEmpty {
                    if t.contains("TOC") { fieldStack[fieldStack.count - 1].kind = "TOC"; if !out.hasTOC { out.hasTOC = true; placeTOC() } }
                    else if t.contains("PAGE") { fieldStack[fieldStack.count - 1].kind = "PAGE" }
                    else if t.contains("HYPERLINK"), let q = t.firstIndex(of: "\""), let q2 = t[t.index(after: q)...].firstIndex(of: "\"") { fieldStack[fieldStack.count - 1].kind = "LINK"; fieldStack[fieldStack.count - 1].url = String(t[t.index(after: q)..<q2]) }
                }
            case "w:t", "w:delText":
                if fieldStack.contains(where: { $0.kind == "PAGE" }) { continue }
                var extra: [NSAttributedString.Key: Any] = [:]
                if let u = fieldStack.last(where: { $0.kind == "LINK" && $0.inResult })?.url.flatMap({ URL(string: $0) }) { extra = [.link: u, .foregroundColor: NSColor(red: 0.18, green: 0.43, blue: 0.96, alpha: 1), .underlineStyle: NSUnderlineStyle.single.rawValue] }
                add(c.stringValue ?? "", extra)
            case "w:tab": add("\t")
            case "w:br": add(c.attribute(forName: "w:type")?.stringValue == "page" ? "\u{000C}" : "\u{2028}")
            case "w:cr": add("\u{2028}")
            case "w:noBreakHyphen": add("-")
            case "w:footnoteReference":
                if let wid = Int(c.attribute(forName: "w:id")?.stringValue ?? "") {
                    let id = nextId; nextId += 1; out.notes[id] = footnoteText[wid] ?? ""
                    var m = at; m[.foNote] = id; m[.font] = fm.convert(f, toSize: f.pointSize * 0.7); m[.baselineOffset] = f.pointSize * 0.35; m[.foregroundColor] = NSColor.black; m[.foComment] = nil
                    a.append(NSAttributedString(string: "\(out.notes.count)", attributes: m))
                }
            case "w:drawing": if let img = drawing(c) { a.append(img) }
            default: break
            }
        }
    }

    func drawing(_ d: XMLElement) -> NSAttributedString? {
        guard let blip = (try? d.nodes(forXPath: ".//*[local-name()='blip']"))?.first as? XMLElement, let rid = blip.attribute(forName: "r:embed")?.stringValue, let rel = rels[rid] else { return nil }
        let path = rel.target.hasPrefix("/") ? String(rel.target.dropFirst()) : "word/" + rel.target
        guard let data = try? Data(contentsOf: dir.appendingPathComponent(path)), let img = NSImage(data: data) else { return nil }
        var w = img.size.width, h = img.size.height
        if let ext = (try? d.nodes(forXPath: ".//*[local-name()='extent']"))?.first as? XMLElement, let cx = Double(ext.attribute(forName: "cx")?.stringValue ?? ""), let cy = Double(ext.attribute(forName: "cy")?.stringValue ?? "") { w = CGFloat(cx / 12700 / 0.75); h = CGFloat(cy / 12700 / 0.75) }
        let k = min(1, 640 / max(w, 1))
        let att = NSTextAttachment(); att.image = img; att.bounds = CGRect(x: 0, y: 0, width: (w * k).rounded(), height: (h * k).rounded())
        return NSAttributedString(attachment: att)
    }

    // MARK: tables
    func table(_ t: XMLElement) {
        let rows = t.elements(forName: "w:tr")
        let cols = max(1, rows.map { $0.elements(forName: "w:tc").reduce(0) { $0 + (Int($1.xpathText("w:tcPr/w:gridSpan/@w:val")) ?? 1) } }.max() ?? 1)
        let table = NSTextTable(); table.numberOfColumns = cols; table.setContentWidth(100, type: .percentageValueType)
        for (r, row) in rows.enumerated() {
            var c = 0
            for cell in row.elements(forName: "w:tc") {
                let span = max(1, Int(cell.xpathText("w:tcPr/w:gridSpan/@w:val")) ?? 1)
                let block = NSTextTableBlock(table: table, startingRow: r, rowSpan: 1, startingColumn: min(c, cols - 1), columnSpan: min(span, cols - c))
                block.setBorderColor(NSColor(white: 0.7, alpha: 1)); block.setWidth(0.75, type: .absoluteValueType, for: .border); block.setWidth(6, type: .absoluteValueType, for: .padding)
                if let fill = color(cell.xpathText("w:tcPr/w:shd/@w:fill")) { block.backgroundColor = fill }
                let start = out.text.length
                let paras = cell.elements(forName: "w:p")
                if paras.isEmpty { out.text.append(NSAttributedString(string: "\n", attributes: [.font: WriterDoc.base])) }
                for p in paras { paragraph(p) }
                let range = NSRange(location: start, length: out.text.length - start)
                out.text.enumerateAttribute(.paragraphStyle, in: range) { v, rr, _ in
                    let ps = (v as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
                    ps.textBlocks = [block]; out.text.addAttribute(.paragraphStyle, value: ps, range: rr)
                }
                c += span
            }
        }
        out.text.append(NSAttributedString(string: "\n", attributes: [.font: WriterDoc.base, .foregroundColor: NSColor.black]))
    }

    // MARK: page setup, header, footer
    func sectionSettings(_ body: XMLElement) {
        guard let s = body.elements(forName: "w:sectPr").first else { return }
        if let sz = s.elements(forName: "w:pgSz").first, let w = Double(sz.attribute(forName: "w:w")?.stringValue ?? ""), let h = Double(sz.attribute(forName: "w:h")?.stringValue ?? "") {
            out.page.landscape = sz.attribute(forName: "w:orient")?.stringValue == "landscape" || w > h
            out.page.paper = abs(min(w, h) / 20 - 595) < 12 ? "a4" : "letter"
        }
        if let m = s.elements(forName: "w:pgMar").first, let l = Double(m.attribute(forName: "w:left")?.stringValue ?? "") { let pt = l / 20; out.margin = pt < 36 ? 0 : pt > 62 ? 2 : 1 }
        out.page.firstPage = s.elements(forName: "w:titlePg").isEmpty
        func part(_ tag: String) -> XMLElement? {
            guard let rid = s.elements(forName: tag).first(where: { ($0.attribute(forName: "w:type")?.stringValue ?? "default") == "default" })?.attribute(forName: "r:id")?.stringValue, let t = rels[rid]?.target else { return nil }
            return xml("word/" + t)?.rootElement()
        }
        func texts(_ root: XMLElement) -> (lines: [String], pageNo: (align: String, fmt: Int)?) {
            var lines: [String] = [], pageNo: (String, Int)?
            for p in root.elements(forName: "w:p") {
                let instr = p.xpathText(".//w:instrText") + p.elements(forName: "w:fldSimple").compactMap { $0.attribute(forName: "w:instr")?.stringValue }.joined()
                if instr.contains("PAGE") {
                    let txt = p.xpathText(".//w:t")
                    let jc = p.xpathText("w:pPr/w:jc/@w:val")
                    pageNo = (jc == "center" ? "center" : jc == "right" ? "right" : "left", instr.contains("NUMPAGES") ? 2 : txt.lowercased().contains("page") ? 1 : 0)
                } else { let t = p.xpathText(".//w:t").trimmingCharacters(in: .whitespaces); if !t.isEmpty { lines.append(t) } }
            }
            return (lines, pageNo)
        }
        if let h = part("w:headerReference") { out.page.header = texts(h).lines.first ?? "" }
        if let f = part("w:footerReference") { let r = texts(f); out.page.footer = r.lines.first ?? ""; if let n = r.pageNo { out.page.numbers = n.align; out.page.numFormat = n.fmt } }
    }
}

extension XMLNode {
    /// All text inside this node (w:t and w:delText), or the result of a small xpath.
    func xpathText(_ path: String? = nil) -> String {
        if let p = path { return ((try? nodes(forXPath: p)) ?? []).compactMap { $0.stringValue }.joined() }
        return ((try? nodes(forXPath: ".//w:t | .//w:delText")) ?? []).compactMap { $0.stringValue }.joined()
    }
}

extension WriterDoc {
    /// Opens a .docx into this document, with its comments, tracked changes, footnotes and page setup.
    func importDocx(_ u: URL) throws {
        let r = try WDocxReader.read(u)
        replaceAll(with: r.text)
        comments = r.comments; notes = r.notes; track = r.track
        revInfo = r.revs
        page = r.page; setMargin(r.margin)
        nextMark = (comments.map(\.id) + notes.keys + revInfo.keys).max().map { $0 + 1 } ?? 1
        let full = (storage?.string as NSString?) ?? ""
        let hit = full.range(of: "\u{FFFD}TOC")
        if hit.location != NSNotFound, let tv = tv, let ts = storage {
            applyingRevision = true
            ts.replaceCharacters(in: NSRange(location: hit.location, length: hit.length + 1), with: "")
            applyingRevision = false
            computeOutline(); tv.setSelectedRange(NSRange(location: hit.location, length: 0)); insertTOC()
        }
        renumberNotes(); refreshMarks(); pageChanged()
        if title == "Untitled" || title.isEmpty { title = u.deletingPathExtension().lastPathComponent }
        tv?.setSelectedRange(NSRange(location: 0, length: 0))
    }
}
