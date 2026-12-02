// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import AppKit

// Word (.docx) export that keeps what Apple's exporter drops: comments (with replies and resolved state), tracked changes,
// real footnotes, a table of contents field, headers, footers, page numbers, page size, tables, lists, images and links.

enum WDocx {
    private static let head = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
    private static let nsW = "xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" xmlns:wp=\"http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:pic=\"http://schemas.openxmlformats.org/drawingml/2006/picture\" xmlns:w14=\"http://schemas.microsoft.com/office/word/2010/wordml\" xmlns:w15=\"http://schemas.microsoft.com/office/word/2012/wordml\" xmlns:mc=\"http://schemas.openxmlformats.org/markup-compatibility/2006\" mc:Ignorable=\"w14 w15\""
    static func esc(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;") }
    static func iso(_ t: Double) -> String { ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: t == 0 ? Date().timeIntervalSince1970 : t)) }
    static func hex(_ c: NSColor) -> String {
        let r = c.usingColorSpace(.sRGB) ?? c
        return String(format: "%02X%02X%02X", Int((r.redComponent * 255).rounded()), Int((r.greenComponent * 255).rounded()), Int((r.blueComponent * 255).rounded()))
    }
    static func halfPoints(_ px: CGFloat) -> Int { max(2, Int((px * 0.75 * 2).rounded())) }       // the editor is 96 dpi; Word counts points

    // MARK: writing
    static func write(_ doc: WriterDoc, to url: URL) throws {
        guard let ts = doc.storage else { throw XLSXError("There is nothing to export.") }
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("docx-\(UUID().uuidString)", isDirectory: true)
        for d in ["_rels", "word/_rels", "word/media", "docProps"] { try fm.createDirectory(at: root.appendingPathComponent(d), withIntermediateDirectories: true) }
        defer { try? fm.removeItem(at: root) }
        func put(_ path: String, _ s: String) throws { try s.write(to: root.appendingPathComponent(path), atomically: true, encoding: .utf8) }

        var rels: [(String, String, String, Bool)] = []                 // id, type, target, external
        var rid = 10, media = 0, mediaExts = Set<String>()
        func addRel(_ type: String, _ target: String, external: Bool = false) -> String { rid += 1; let id = "rId\(rid)"; rels.append((id, type, target, external)); return id }
        let rt = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"

        // ---- body
        let ns = ts.string as NSString
        var body = "", docPrId = 1
        var numBlocks: [Int] = [], nextNum = 3                          // numbered lists each restart: one w:num per list
        var lastWasNumber = false, curNum = 2
        var commentIdMap: [Int: Int] = [:]                              // our comment id → Word comment id (0…)
        for (n, c) in doc.comments.enumerated() { commentIdMap[c.id] = n }
        let noteOrder = doc.footnoteMarkers().enumerated().reduce(into: [Int: Int]()) { $0[$1.element.id] = $1.offset + 1 }
        var revId = 100
        var tocOpen = false, tocStarted = false
        var openComments: [Int] = []

        struct Para { var sub: NSRange; var enc: NSRange }
        var paras: [Para] = []
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: .byParagraphs) { _, sub, enc, _ in paras.append(Para(sub: sub, enc: enc)) }
        if paras.isEmpty { paras = [Para(sub: NSRange(location: 0, length: 0), enc: NSRange(location: 0, length: 0))] }

        func textBlock(_ p: Para) -> NSTextTableBlock? {
            guard p.enc.length > 0, let ps = ts.attribute(.paragraphStyle, at: p.enc.location, effectiveRange: nil) as? NSParagraphStyle else { return nil }
            return ps.textBlocks.first as? NSTextTableBlock
        }

        func runs(_ range: NSRange) -> String {
            var out = ""
            guard range.length > 0 else { return out }
            ts.enumerateAttributes(in: range) { at, r, _ in
                var text = ns.substring(with: r)
                let comment = at[.foComment] as? Int, ins = at[.foIns] as? Int, del = at[.foDel] as? Int
                // comment ranges
                if let c = comment, let wid = commentIdMap[c], !openComments.contains(wid) { out += "<w:commentRangeStart w:id=\"\(wid)\"/>"; openComments.append(wid) }
                for wid in openComments where comment == nil || commentIdMap[comment!] != wid { out += "<w:commentRangeEnd w:id=\"\(wid)\"/><w:r><w:rPr><w:rStyle w:val=\"CommentReference\"/></w:rPr><w:commentReference w:id=\"\(wid)\"/></w:r>"; openComments.removeAll { $0 == wid } }
                var inner = ""
                if let nid = at[.foNote] as? Int, let order = noteOrder[nid] {
                    inner = "<w:r><w:rPr><w:rStyle w:val=\"FootnoteReference\"/></w:rPr><w:footnoteReference w:id=\"\(order)\"/></w:r>"
                } else if let att = at[.attachment] as? NSTextAttachment, text.contains("\u{FFFC}") {
                    inner = image(att)
                } else {
                    text = text.replacingOccurrences(of: "\u{FFFC}", with: "")
                    var rpr = ""
                    if let f = at[.font] as? NSFont {
                        let t = NSFontManager.shared.traits(of: f)
                        rpr += "<w:rFonts w:ascii=\"\(esc(f.familyName ?? "Helvetica Neue"))\" w:hAnsi=\"\(esc(f.familyName ?? "Helvetica Neue"))\" w:cs=\"\(esc(f.familyName ?? "Helvetica Neue"))\"/>"
                        if t.contains(.boldFontMask) { rpr += "<w:b/>" }; if t.contains(.italicFontMask) { rpr += "<w:i/>" }
                    }
                    if at[.strikethroughStyle] != nil && del == nil { rpr += "<w:strike/>" }
                    if let c = at[.foregroundColor] as? NSColor, hex(c) != "000000" { rpr += "<w:color w:val=\"\(hex(c))\"/>" }
                    if let f = at[.font] as? NSFont { rpr += "<w:sz w:val=\"\(halfPoints(f.pointSize))\"/><w:szCs w:val=\"\(halfPoints(f.pointSize))\"/>" }
                    if let b = at[.backgroundColor] as? NSColor, b.alphaComponent > 0.1 { rpr += "<w:shd w:val=\"clear\" w:color=\"auto\" w:fill=\"\(hex(b))\"/>" }
                    if at[.underlineStyle] != nil { rpr += "<w:u w:val=\"single\"/>" }
                    if let o = at[.baselineOffset] as? CGFloat, o != 0 { rpr += "<w:vertAlign w:val=\"\(o > 0 ? "superscript" : "subscript")\"/>" }
                    var link: String?
                    if let l = at[.link] { let s = (l as? URL)?.absoluteString ?? "\(l)"; if !s.hasPrefix("freeoffice:") && !s.hasPrefix("fotoc:") { link = s } }
                    if link != nil { rpr += "<w:rStyle w:val=\"Hyperlink\"/>" }
                    let tag = del != nil ? "w:delText" : "w:t"
                    var pieces = ""
                    for (i, part) in text.components(separatedBy: "\u{000C}").enumerated() {
                        if i > 0 { pieces += "<w:r><w:br w:type=\"page\"/></w:r>" }
                        for (j, seg) in part.components(separatedBy: "\t").enumerated() {
                            if j > 0 { pieces += "<w:r>\(rpr.isEmpty ? "" : "<w:rPr>\(rpr)</w:rPr>")<w:tab/></w:r>" }
                            if !seg.isEmpty { pieces += "<w:r>\(rpr.isEmpty ? "" : "<w:rPr>\(rpr)</w:rPr>")<\(tag) xml:space=\"preserve\">\(esc(seg))</\(tag)></w:r>" }
                        }
                    }
                    inner = pieces
                    if let l = link { let id = addRel("\(rt)/hyperlink", l, external: true); inner = "<w:hyperlink r:id=\"\(id)\">\(inner)</w:hyperlink>" }
                }
                if let i = ins ?? del, !inner.isEmpty {
                    let info = doc.revInfo[i] ?? WRevision(author: "Someone", date: 0); revId += 1
                    inner = "<w:\(ins != nil ? "ins" : "del") w:id=\"\(revId)\" w:author=\"\(esc(info.author))\" w:date=\"\(iso(info.date))\">\(inner)</w:\(ins != nil ? "ins" : "del")>"
                }
                out += inner
            }
            return out
        }
        func closeComments() -> String {
            var out = ""
            for wid in openComments { out += "<w:commentRangeEnd w:id=\"\(wid)\"/><w:r><w:rPr><w:rStyle w:val=\"CommentReference\"/></w:rPr><w:commentReference w:id=\"\(wid)\"/></w:r>" }
            openComments = []; return out
        }
        func image(_ att: NSTextAttachment) -> String {
            var data: Data?
            var ext = "png"
            if let fw = att.fileWrapper?.regularFileContents { data = fw; if fw.starts(with: [0xFF, 0xD8]) { ext = "jpeg" } }
            else if let img = att.image, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) { data = rep.representation(using: .png, properties: [:]) }
            guard let d = data, let img = NSImage(data: d) else { return "" }
            media += 1; mediaExts.insert(ext)
            let name = "image\(media).\(ext)"
            try? d.write(to: root.appendingPathComponent("word/media/\(name)"))
            let id = addRel("\(rt)/image", "media/\(name)")
            var w = att.bounds.width > 0 ? att.bounds.width : img.size.width, h = att.bounds.height > 0 ? att.bounds.height : img.size.height
            if w <= 0 || h <= 0 { w = 200; h = 150 }
            let cx = Int(w * 0.75 * 12700), cy = Int(h * 0.75 * 12700)
            docPrId += 1
            return "<w:r><w:drawing><wp:inline distT=\"0\" distB=\"0\" distL=\"0\" distR=\"0\"><wp:extent cx=\"\(cx)\" cy=\"\(cy)\"/><wp:docPr id=\"\(docPrId)\" name=\"Picture \(docPrId)\"/><a:graphic><a:graphicData uri=\"http://schemas.openxmlformats.org/drawingml/2006/picture\"><pic:pic><pic:nvPicPr><pic:cNvPr id=\"\(docPrId)\" name=\"\(name)\"/><pic:cNvPicPr/></pic:nvPicPr><pic:blipFill><a:blip r:embed=\"\(id)\"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill><pic:spPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"\(cx)\" cy=\"\(cy)\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></pic:spPr></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r>"
        }

        func paragraph(_ p: Para, inCell: Bool = false) -> String {
            let text = ns.substring(with: p.sub)
            var ppr = "", bodyRange = p.sub
            let info = doc.listInfo(text)
            let ps = p.enc.length > 0 ? ts.attribute(.paragraphStyle, at: p.enc.location, effectiveRange: nil) as? NSParagraphStyle : nil
            let font = p.sub.length > 0 ? ts.attribute(.font, at: p.sub.location, effectiveRange: nil) as? NSFont : nil
            let isTOC = p.sub.length > 0 && ts.attribute(.foTOC, at: p.sub.location, effectiveRange: nil) != nil
            if info.kind != .none { bodyRange = NSRange(location: p.sub.location + info.markerLen, length: max(0, p.sub.length - info.markerLen)) }
            var style = ""
            if isTOC {
                let lvl = Int(((ps?.firstLineHeadIndent ?? 0) / 18).rounded()) + 1
                style = font.map { $0.pointSize > 16 } == true ? "TOCHeading" : "TOC\(min(max(lvl, 1), 3))"
            } else if info.kind == .none, let f = font, NSFontManager.shared.traits(of: f).contains(.boldFontMask), f.pointSize >= 19, text.count <= 200 {
                style = f.pointSize >= 26 ? "Heading1" : f.pointSize >= 21 ? "Heading2" : "Heading3"
            }
            if !style.isEmpty { ppr += "<w:pStyle w:val=\"\(style)\"/>" }
            if info.kind != .none {
                let lvl = doc.level(of: ps)
                if info.kind == .number { if !lastWasNumber { curNum = nextNum; numBlocks.append(curNum); nextNum += 1 }; lastWasNumber = true }
                else { lastWasNumber = false }
                ppr += "<w:numPr><w:ilvl w:val=\"\(min(lvl, 8))\"/><w:numId w:val=\"\(info.kind == .number ? curNum : 1)\"/></w:numPr>"
            } else if !text.isEmpty { lastWasNumber = false }
            if let ps = ps, !isTOC {
                if style.isEmpty || style == "Heading1" || style == "Heading2" || style == "Heading3" {
                    let before = Int(ps.paragraphSpacingBefore * 0.75 * 20), after = Int(ps.paragraphSpacing * 0.75 * 20)
                    if before > 0 || after > 0 || ps.lineHeightMultiple > 1 { ppr += "<w:spacing w:before=\"\(before)\" w:after=\"\(after)\"\(ps.lineHeightMultiple > 1 ? " w:line=\"\(Int(ps.lineHeightMultiple * 240))\" w:lineRule=\"auto\"" : "")/>" }
                }
                if info.kind == .none && ps.firstLineHeadIndent > 0 && style.isEmpty { ppr += "<w:ind w:left=\"\(Int(ps.headIndent * 0.75 * 20))\" w:firstLine=\"\(Int((ps.firstLineHeadIndent - ps.headIndent) * 0.75 * 20))\"/>" }
                switch ps.alignment { case .center: ppr += "<w:jc w:val=\"center\"/>"; case .right: ppr += "<w:jc w:val=\"right\"/>"; case .justified: ppr += "<w:jc w:val=\"both\"/>"; default: break }
            }
            var inner = runs(bodyRange) + closeComments()
            if isTOC && style != "TOCHeading" {
                var fld = ""
                if !tocStarted { tocStarted = true; tocOpen = true; fld = "<w:r><w:fldChar w:fldCharType=\"begin\"/></w:r><w:r><w:instrText xml:space=\"preserve\"> TOC \\o \"1-3\" \\h \\z \\u </w:instrText></w:r><w:r><w:fldChar w:fldCharType=\"separate\"/></w:r>" }
                inner = fld + inner
            }
            return "<w:p>\(ppr.isEmpty ? "" : "<w:pPr>\(ppr)</w:pPr>")\(inner)</w:p>"
        }

        let textWidthTw = Int((doc.page.size.width - 2 * doc.printMargins.x) * 20)
        var i = 0
        while i < paras.count {
            let p = paras[i]
            if let b = textBlock(p) {
                let table = b.table
                var group: [(Para, NSTextTableBlock)] = []
                while i < paras.count, let bb = textBlock(paras[i]), bb.table === table { group.append((paras[i], bb)); i += 1 }
                let isRule = table.numberOfColumns == 1 && group.allSatisfy { ns.substring(with: $0.0.sub).trimmingCharacters(in: .whitespaces).isEmpty }
                if isRule { body += "<w:p><w:pPr><w:pBdr><w:bottom w:val=\"single\" w:sz=\"8\" w:space=\"1\" w:color=\"888888\"/></w:pBdr></w:pPr></w:p>"; continue }
                let cols = max(1, table.numberOfColumns), colW = textWidthTw / cols
                var rows: [Int: [Int: [(Para, NSTextTableBlock)]]] = [:]
                for g in group { rows[g.1.startingRow, default: [:]][g.1.startingColumn, default: []].append(g) }
                body += "<w:tbl><w:tblPr><w:tblW w:w=\"\(textWidthTw)\" w:type=\"dxa\"/><w:tblBorders>" + ["top", "left", "bottom", "right", "insideH", "insideV"].map { "<w:\($0) w:val=\"single\" w:sz=\"4\" w:space=\"0\" w:color=\"B3B3B3\"/>" }.joined() + "</w:tblBorders><w:tblCellMar><w:top w:w=\"60\" w:type=\"dxa\"/><w:left w:w=\"100\" w:type=\"dxa\"/><w:bottom w:w=\"60\" w:type=\"dxa\"/><w:right w:w=\"100\" w:type=\"dxa\"/></w:tblCellMar></w:tblPr><w:tblGrid>" + String(repeating: "<w:gridCol w:w=\"\(colW)\"/>", count: cols) + "</w:tblGrid>"
                for r in rows.keys.sorted() {
                    body += "<w:tr>"
                    for c in 0..<cols {
                        let cell = rows[r]?[c] ?? []
                        let shade = cell.first?.1.backgroundColor.map { "<w:shd w:val=\"clear\" w:color=\"auto\" w:fill=\"\(hex($0))\"/>" } ?? ""
                        body += "<w:tc><w:tcPr><w:tcW w:w=\"\(colW)\" w:type=\"dxa\"/>\(shade)</w:tcPr>"
                        body += cell.isEmpty ? "<w:p/>" : cell.map { paragraph($0.0, inCell: true) }.joined()
                        body += "</w:tc>"
                    }
                    body += "</w:tr>"
                }
                body += "</w:tbl><w:p/>"
                continue
            }
            // the final empty paragraph after a trailing newline isn't a real paragraph
            if i == paras.count - 1, p.sub.length == 0, paras.count > 1, p.enc.length == 0 { i += 1; continue }
            body += paragraph(p)
            if tocOpen, i + 1 >= paras.count || ts.attribute(.foTOC, at: min(paras[i + 1].sub.location, max(ts.length - 1, 0)), effectiveRange: nil) == nil || paras[i + 1].sub.length == 0 {
                // close the TOC field in a trailing run
                body = String(body.dropLast("</w:p>".count)) + "<w:r><w:fldChar w:fldCharType=\"end\"/></w:r></w:p>"; tocOpen = false
            }
            i += 1
        }

        // ---- section: page size, margins, header and footer
        let pg = doc.page, m = doc.printMargins
        var sect = "<w:sectPr>"
        let hasHeader = !pg.header.isEmpty, hasFooter = !pg.footer.isEmpty || pg.numbers != "none"
        if hasHeader { sect += "<w:headerReference w:type=\"default\" r:id=\"rId3\"/>" }
        if hasFooter { sect += "<w:footerReference w:type=\"default\" r:id=\"rId4\"/>" }
        sect += "<w:pgSz w:w=\"\(Int(pg.size.width * 20))\" w:h=\"\(Int(pg.size.height * 20))\"\(pg.landscape ? " w:orient=\"landscape\"" : "")/>"
        sect += "<w:pgMar w:top=\"\(Int(m.y * 20))\" w:right=\"\(Int(m.x * 20))\" w:bottom=\"\(Int(m.y * 20))\" w:left=\"\(Int(m.x * 20))\" w:header=\"\(Int(m.y * 10))\" w:footer=\"\(Int(m.y * 10))\" w:gutter=\"0\"/>"
        if hasHeader && !pg.firstPage { sect += "<w:titlePg/>" }
        sect += "</w:sectPr>"
        try put("word/document.xml", head + "<w:document \(nsW)><w:body>\(body)\(sect)</w:body></w:document>")

        func fields(_ s: String, rpr: String) -> String {                                   // text with {page}/{pages}/{title}/{date}
            var out = ""
            let tokens = s.replacingOccurrences(of: "{title}", with: esc(doc.title)).replacingOccurrences(of: "{date}", with: Date().formatted(date: .long, time: .omitted))
            var rest = Substring(tokens)
            func fld(_ name: String) -> String { "<w:r>\(rpr)<w:fldChar w:fldCharType=\"begin\"/></w:r><w:r>\(rpr)<w:instrText xml:space=\"preserve\"> \(name) </w:instrText></w:r><w:r>\(rpr)<w:fldChar w:fldCharType=\"separate\"/></w:r><w:r>\(rpr)<w:t>1</w:t></w:r><w:r>\(rpr)<w:fldChar w:fldCharType=\"end\"/></w:r>" }
            while let r = rest.range(of: "{page}") ?? rest.range(of: "{pages}") {
                let before = rest[..<r.lowerBound]
                if !before.isEmpty { out += "<w:r>\(rpr)<w:t xml:space=\"preserve\">\(before)</w:t></w:r>" }
                out += fld(rest[r] == "{page}" ? "PAGE" : "NUMPAGES"); rest = rest[r.upperBound...]
            }
            if !rest.isEmpty { out += "<w:r>\(rpr)<w:t xml:space=\"preserve\">\(rest)</w:t></w:r>" }
            return out
        }
        let grey = "<w:rPr><w:color w:val=\"666666\"/><w:sz w:val=\"18\"/></w:rPr>"
        if hasHeader { try put("word/header1.xml", head + "<w:hdr \(nsW)><w:p><w:pPr><w:pStyle w:val=\"Header\"/></w:pPr>\(fields(pg.header, rpr: grey))</w:p></w:hdr>") }
        if hasFooter {
            var ps = ""
            if !pg.footer.isEmpty { ps += "<w:p><w:pPr><w:pStyle w:val=\"Footer\"/></w:pPr>\(fields(pg.footer, rpr: grey))</w:p>" }
            if pg.numbers != "none" {
                let fmt = [("{page}"), "Page {page}", "Page {page} of {pages}"][min(max(pg.numFormat, 0), 2)]
                ps += "<w:p><w:pPr><w:pStyle w:val=\"Footer\"/><w:jc w:val=\"\(pg.numbers == "center" ? "center" : pg.numbers)\"/></w:pPr>\(fields(fmt, rpr: grey))</w:p>"
            }
            try put("word/footer1.xml", head + "<w:ftr \(nsW)>\(ps)</w:ftr>")
        }

        // ---- comments
        var cx = "", ex = ""
        for (n, c) in doc.comments.enumerated() {
            let paraId = String(format: "%08X", 0x10000000 + n)
            var lines = ["<w:r><w:rPr><w:rStyle w:val=\"CommentReference\"/></w:rPr><w:annotationRef/></w:r><w:r><w:t xml:space=\"preserve\">\(esc(c.text))</w:t></w:r>"]
            for r in c.replies { lines.append("<w:r><w:t xml:space=\"preserve\">↳ \(esc(r.author)): \(esc(r.text))</w:t></w:r>") }
            let ps = lines.enumerated().map { "<w:p\($0.offset == lines.count - 1 ? " w14:paraId=\"\(paraId)\"" : "")>\($0.element)</w:p>" }.joined()
            cx += "<w:comment w:id=\"\(n)\" w:author=\"\(esc(c.author))\" w:date=\"\(iso(c.date))\" w:initials=\"\(esc(String(c.author.prefix(1))))\">\(ps)</w:comment>"
            ex += "<w15:commentEx w15:paraId=\"\(paraId)\" w15:done=\"\(c.resolved ? 1 : 0)\"/>"
        }
        let hasComments = !doc.comments.isEmpty
        if hasComments {
            try put("word/comments.xml", head + "<w:comments \(nsW)>\(cx)</w:comments>")
            try put("word/commentsExtended.xml", head + "<w15:commentsEx \(nsW)>\(ex)</w15:commentsEx>")
        }
        // ---- footnotes
        let notes = doc.orderedNotes()
        if !notes.isEmpty {
            var fx = "<w:footnote w:type=\"separator\" w:id=\"-1\"><w:p><w:r><w:separator/></w:r></w:p></w:footnote><w:footnote w:type=\"continuationSeparator\" w:id=\"0\"><w:p><w:r><w:continuationSeparator/></w:r></w:p></w:footnote>"
            for n in notes { fx += "<w:footnote w:id=\"\(n.n)\"><w:p><w:pPr><w:pStyle w:val=\"FootnoteText\"/></w:pPr><w:r><w:rPr><w:rStyle w:val=\"FootnoteReference\"/></w:rPr><w:footnoteRef/></w:r><w:r><w:t xml:space=\"preserve\"> \(esc(n.text))</w:t></w:r></w:p></w:footnote>" }
            try put("word/footnotes.xml", head + "<w:footnotes \(nsW)>\(fx)</w:footnotes>")
        }
        // ---- settings, styles, numbering
        try put("word/settings.xml", head + "<w:settings \(nsW)>\(doc.track ? "<w:trackRevisions/>" : "")<w:defaultTabStop w:val=\"720\"/>\(notes.isEmpty ? "" : "<w:footnotePr><w:footnote w:id=\"-1\"/><w:footnote w:id=\"0\"/></w:footnotePr>")<w:compat><w:compatSetting w:name=\"compatibilityMode\" w:uri=\"http://schemas.microsoft.com/office/word\" w:val=\"15\"/></w:compat></w:settings>")
        try put("word/styles.xml", head + stylesXML())
        var numXML = "<w:abstractNum w:abstractNumId=\"0\"><w:multiLevelType w:val=\"hybridMultilevel\"/>"
        for l in 0..<9 { numXML += "<w:lvl w:ilvl=\"\(l)\"><w:start w:val=\"1\"/><w:numFmt w:val=\"bullet\"/><w:lvlText w:val=\"\(["•", "◦", "▪"][l % 3])\"/><w:lvlJc w:val=\"left\"/><w:pPr><w:ind w:left=\"\(720 + l * 420)\" w:hanging=\"360\"/></w:pPr><w:rPr><w:rFonts w:ascii=\"Arial\" w:hAnsi=\"Arial\" w:hint=\"default\"/></w:rPr></w:lvl>" }
        numXML += "</w:abstractNum><w:abstractNum w:abstractNumId=\"1\"><w:multiLevelType w:val=\"hybridMultilevel\"/>"
        for l in 0..<9 { numXML += "<w:lvl w:ilvl=\"\(l)\"><w:start w:val=\"1\"/><w:numFmt w:val=\"\(["decimal", "lowerLetter", "lowerRoman"][l % 3])\"/><w:lvlText w:val=\"%\(l + 1).\"/><w:lvlJc w:val=\"left\"/><w:pPr><w:ind w:left=\"\(720 + l * 420)\" w:hanging=\"360\"/></w:pPr></w:lvl>" }
        numXML += "</w:abstractNum><w:num w:numId=\"1\"><w:abstractNumId w:val=\"0\"/></w:num><w:num w:numId=\"2\"><w:abstractNumId w:val=\"1\"/></w:num>"
        for n in numBlocks { numXML += "<w:num w:numId=\"\(n)\"><w:abstractNumId w:val=\"1\"/><w:lvlOverride w:ilvl=\"0\"><w:startOverride w:val=\"1\"/></w:lvlOverride></w:num>" }
        try put("word/numbering.xml", head + "<w:numbering \(nsW)>\(numXML)</w:numbering>")

        // ---- package parts
        var docRels: [(String, String, String, Bool)] = [("rId1", "\(rt)/styles", "styles.xml", false), ("rId2", "\(rt)/numbering", "numbering.xml", false), ("rId5", "\(rt)/settings", "settings.xml", false)]
        if hasHeader { docRels.append(("rId3", "\(rt)/header", "header1.xml", false)) }
        if hasFooter { docRels.append(("rId4", "\(rt)/footer", "footer1.xml", false)) }
        if hasComments { docRels.append(("rId6", "\(rt)/comments", "comments.xml", false)); docRels.append(("rId7", "http://schemas.microsoft.com/office/2011/relationships/commentsExtended", "commentsExtended.xml", false)) }
        if !notes.isEmpty { docRels.append(("rId8", "\(rt)/footnotes", "footnotes.xml", false)) }
        docRels += rels
        try put("word/_rels/document.xml.rels", head + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" + docRels.map { "<Relationship Id=\"\($0.0)\" Type=\"\($0.1)\" Target=\"\(esc($0.2))\"\($0.3 ? " TargetMode=\"External\"" : "")/>" }.joined() + "</Relationships>")
        try put("_rels/.rels", head + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"\(rt)/officeDocument\" Target=\"word/document.xml\"/><Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties\" Target=\"docProps/core.xml\"/></Relationships>")
        try put("docProps/core.xml", head + "<cp:coreProperties xmlns:cp=\"http://schemas.openxmlformats.org/package/2006/metadata/core-properties\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\" xmlns:dcterms=\"http://purl.org/dc/terms/\" xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\"><dc:title>\(esc(doc.title))</dc:title><dc:creator>\(esc(doc.me))</dc:creator><dcterms:created xsi:type=\"dcterms:W3CDTF\">\(iso(0))</dcterms:created></cp:coreProperties>")
        let ct = "application/vnd.openxmlformats-officedocument.wordprocessingml"
        var types = head + "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/>"
        types += mediaExts.sorted().map { "<Default Extension=\"\($0)\" ContentType=\"image/\($0)\"/>" }.joined()
        types += "<Override PartName=\"/word/document.xml\" ContentType=\"\(ct).document.main+xml\"/><Override PartName=\"/word/styles.xml\" ContentType=\"\(ct).styles+xml\"/><Override PartName=\"/word/numbering.xml\" ContentType=\"\(ct).numbering+xml\"/><Override PartName=\"/word/settings.xml\" ContentType=\"\(ct).settings+xml\"/><Override PartName=\"/docProps/core.xml\" ContentType=\"application/vnd.openxmlformats-package.core-properties+xml\"/>"
        if hasHeader { types += "<Override PartName=\"/word/header1.xml\" ContentType=\"\(ct).header+xml\"/>" }
        if hasFooter { types += "<Override PartName=\"/word/footer1.xml\" ContentType=\"\(ct).footer+xml\"/>" }
        if hasComments { types += "<Override PartName=\"/word/comments.xml\" ContentType=\"\(ct).comments+xml\"/><Override PartName=\"/word/commentsExtended.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.commentsExtended+xml\"/>" }
        if !notes.isEmpty { types += "<Override PartName=\"/word/footnotes.xml\" ContentType=\"\(ct).footnotes+xml\"/>" }
        types += "</Types>"
        try put("[Content_Types].xml", types)

        try? fm.removeItem(at: url)
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/zip"); p.arguments = ["-q", "-X", "-r", url.path, "[Content_Types].xml", "_rels", "docProps", "word"]; p.currentDirectoryURL = root
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try p.run(); p.waitUntilExit()
        if p.terminationStatus != 0 { throw XLSXError("Couldn't create the .docx file.") }
    }

    static func stylesXML() -> String {
        func h(_ n: Int, _ sz: Int) -> String { "<w:style w:type=\"paragraph\" w:styleId=\"Heading\(n)\"><w:name w:val=\"heading \(n)\"/><w:basedOn w:val=\"Normal\"/><w:next w:val=\"Normal\"/><w:qFormat/><w:pPr><w:keepNext/><w:spacing w:before=\"\(n == 1 ? 280 : 200)\" w:after=\"100\"/><w:outlineLvl w:val=\"\(n - 1)\"/></w:pPr><w:rPr><w:b/><w:sz w:val=\"\(sz)\"/><w:szCs w:val=\"\(sz)\"/></w:rPr></w:style>" }
        func toc(_ n: Int) -> String { "<w:style w:type=\"paragraph\" w:styleId=\"TOC\(n)\"><w:name w:val=\"toc \(n)\"/><w:basedOn w:val=\"Normal\"/><w:next w:val=\"Normal\"/><w:uiPriority w:val=\"39\"/><w:pPr><w:tabs><w:tab w:val=\"right\" w:leader=\"dot\" w:pos=\"9350\"/></w:tabs><w:spacing w:after=\"60\"/><w:ind w:left=\"\((n - 1) * 240)\"/></w:pPr></w:style>" }
        return "<w:styles xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii=\"Helvetica Neue\" w:hAnsi=\"Helvetica Neue\" w:cs=\"Helvetica Neue\" w:eastAsia=\"Helvetica Neue\"/><w:sz w:val=\"24\"/><w:szCs w:val=\"24\"/><w:lang w:val=\"en-GB\"/></w:rPr></w:rPrDefault><w:pPrDefault><w:pPr><w:spacing w:after=\"120\" w:line=\"259\" w:lineRule=\"auto\"/></w:pPr></w:pPrDefault></w:docDefaults>"
            + "<w:style w:type=\"paragraph\" w:default=\"1\" w:styleId=\"Normal\"><w:name w:val=\"Normal\"/><w:qFormat/></w:style>"
            + h(1, 40) + h(2, 32) + h(3, 26)
            + "<w:style w:type=\"paragraph\" w:styleId=\"TOCHeading\"><w:name w:val=\"TOC Heading\"/><w:basedOn w:val=\"Normal\"/><w:next w:val=\"Normal\"/><w:pPr><w:spacing w:before=\"240\" w:after=\"120\"/></w:pPr><w:rPr><w:b/><w:sz w:val=\"28\"/></w:rPr></w:style>"
            + toc(1) + toc(2) + toc(3)
            + "<w:style w:type=\"paragraph\" w:styleId=\"Header\"><w:name w:val=\"header\"/><w:basedOn w:val=\"Normal\"/><w:pPr><w:spacing w:after=\"0\"/></w:pPr></w:style>"
            + "<w:style w:type=\"paragraph\" w:styleId=\"Footer\"><w:name w:val=\"footer\"/><w:basedOn w:val=\"Normal\"/><w:pPr><w:spacing w:after=\"0\"/></w:pPr></w:style>"
            + "<w:style w:type=\"paragraph\" w:styleId=\"FootnoteText\"><w:name w:val=\"footnote text\"/><w:basedOn w:val=\"Normal\"/><w:pPr><w:spacing w:after=\"0\" w:line=\"240\" w:lineRule=\"auto\"/></w:pPr><w:rPr><w:sz w:val=\"20\"/><w:szCs w:val=\"20\"/></w:rPr></w:style>"
            + "<w:style w:type=\"character\" w:styleId=\"FootnoteReference\"><w:name w:val=\"footnote reference\"/><w:rPr><w:vertAlign w:val=\"superscript\"/></w:rPr></w:style>"
            + "<w:style w:type=\"character\" w:styleId=\"CommentReference\"><w:name w:val=\"annotation reference\"/><w:rPr><w:sz w:val=\"16\"/><w:szCs w:val=\"16\"/></w:rPr></w:style>"
            + "<w:style w:type=\"character\" w:styleId=\"Hyperlink\"><w:name w:val=\"Hyperlink\"/><w:rPr><w:color w:val=\"2E6DF6\"/><w:u w:val=\"single\"/></w:rPr></w:style></w:styles>"
    }
}
