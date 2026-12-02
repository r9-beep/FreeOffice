// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import AppKit
import PDFKit

// PDF and printing with real pages: paper size, margins, headers and footers, page numbers, page breaks,
// footnotes at the end and page numbers in the table of contents.

extension WriterDoc {
    /// Margins in points: left/right follow the page margin setting; top and bottom leave room for headers and footers.
    var printMargins: (x: CGFloat, y: CGFloat) { ([24, 48, 75][min(max(margin, 0), 2)] , 54) }

    /// The text as it prints: tracked changes styled, notes added at the end.
    func printableText() -> NSMutableAttributedString {
        let out = NSMutableAttributedString(attributedString: NSAttributedString(attributedString: storage ?? NSTextStorage()))
        let full = NSRange(location: 0, length: out.length)
        out.enumerateAttributes(in: full) { at, r, _ in
            if at[.foDel] != nil { out.addAttributes([.foregroundColor: revisionRed, .strikethroughStyle: NSUnderlineStyle.single.rawValue], range: r) }
            else if let id = at[.foIns] as? Int { let c = authorColor(revInfo[id]?.author ?? me); out.addAttributes([.foregroundColor: c, .underlineStyle: NSUnderlineStyle.single.rawValue], range: r) }
        }
        let list = orderedNotes().filter { !$0.text.isEmpty }
        if !list.isEmpty {
            let fm = NSFontManager.shared
            out.append(NSAttributedString(string: "\n\nNotes\n", attributes: [.font: fm.convert(fm.convert(Self.base, toSize: 15), toHaveTrait: .boldFontMask), .foregroundColor: NSColor.black]))
            for n in list { out.append(NSAttributedString(string: "\(n.n)  \(n.text)\n", attributes: [.font: fm.convert(Self.base, toSize: 13), .foregroundColor: NSColor.black])) }
        }
        return out
    }

    private func fill(_ s: String, page: Int, pages: Int) -> String {
        s.replacingOccurrences(of: "{title}", with: title).replacingOccurrences(of: "{page}", with: "\(page)").replacingOccurrences(of: "{pages}", with: "\(pages)")
            .replacingOccurrences(of: "{date}", with: Date().formatted(date: .long, time: .omitted))
    }
    func numberText(_ n: Int, _ pages: Int) -> String { switch page.numFormat { case 1: return "Page \(n)"; case 2: return "Page \(n) of \(pages)"; default: return "\(n)" } }

    /// A laid-out copy of the document at print width, and where each page starts.
    func paginate() -> (view: NSTextView, starts: [CGFloat], pageHeight: CGFloat, headingPages: [String: Int]) {
        let size = page.size, m = printMargins
        let w = max(200, (size.width - 2 * m.x) / 0.75), ph = (size.height - 2 * m.y) / 0.75
        func build(_ text: NSAttributedString) -> NSTextView {
            let pv = NSTextView(frame: NSRect(x: 0, y: 0, width: w, height: 100))
            pv.appearance = NSAppearance(named: .aqua); pv.isVerticallyResizable = true; pv.isHorizontallyResizable = false; pv.drawsBackground = false
            pv.textContainerInset = .zero; pv.textContainer?.lineFragmentPadding = 0
            pv.textContainer?.containerSize = NSSize(width: w, height: .greatestFiniteMagnitude); pv.textContainer?.widthTracksTextView = true
            pv.textStorage?.setAttributedString(text)
            pv.layoutManager?.ensureLayout(for: pv.textContainer!); pv.sizeToFit()
            return pv
        }
        func starts(of pv: NSTextView) -> [CGFloat] {
            guard let lm = pv.layoutManager, let tc = pv.textContainer else { return [0] }
            var frags: [(y: CGFloat, h: CGFloat, forced: Bool)] = []
            let glyphs = lm.glyphRange(for: tc), ns = pv.string as NSString
            lm.enumerateLineFragments(forGlyphRange: glyphs) { rect, _, _, gr, _ in
                let cr = lm.characterRange(forGlyphRange: gr, actualGlyphRange: nil)
                frags.append((rect.minY, rect.height, cr.length > 0 && ns.substring(with: cr).contains("\u{000C}")))
            }
            var out: [CGFloat] = [0], start: CGFloat = 0, breakNext = false
            for f in frags {
                if breakNext && f.y > start { start = f.y; out.append(start) }
                breakNext = false
                if f.y + f.h - start > ph && f.y > start { start = f.y; out.append(start) }
                if f.forced { breakNext = true }
            }
            return out
        }
        let base = printableText()
        var pv = build(base), st = starts(of: pv)
        // Table of contents with page numbers: lay out once to learn where headings fall, then again with the numbers in.
        var pages: [String: Int] = [:]
        if tocRange() != nil, let lm = pv.layoutManager {
            let ns = pv.string as NSString
            for item in outline {
                let r = ns.range(of: item.title, options: .backwards)
                guard r.location != NSNotFound else { continue }
                let y = lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: r.location), effectiveRange: nil).minY
                pages[item.title] = (st.lastIndex { $0 <= y + 0.5 } ?? 0) + 1
            }
            if let tr = tocRange(), tr.length > 0 {
                let t = tocText(pages: pages)
                let tabbed = NSMutableAttributedString(attributedString: t)
                tabbed.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: tabbed.length)) { v, r, _ in
                    if let ps = (v as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle, !ps.tabStops.isEmpty { ps.tabStops = [NSTextTab(textAlignment: .right, location: w)]; tabbed.addAttribute(.paragraphStyle, value: ps, range: r) }
                }
                base.replaceCharacters(in: tr, with: tabbed)
                pv = build(base); st = starts(of: pv)
            }
        }
        return (pv, st, ph, pages)
    }

    /// The whole document as PDF data, one real page at a time.
    func pdfData() -> Data? {
        let (pv, starts, ph, _) = paginate()
        let size = page.size, m = printMargins, pages = starts.count
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data), let ctx = CGContext(consumer: consumer, mediaBox: nil, nil) else { return nil }
        let docH = pv.frame.height
        for i in 0..<pages {
            var box = CGRect(origin: .zero, size: size)
            ctx.beginPDFPage([kCGPDFContextMediaBox as String: NSData(bytes: &box, length: MemoryLayout<CGRect>.size)] as CFDictionary)
            let y0 = starts[i], y1 = i + 1 < pages ? starts[i + 1] : max(docH, y0 + 1)
            let rect = NSRect(x: 0, y: y0, width: pv.frame.width, height: min(y1 - y0, ph))
            if let pdf = CGDataProvider(data: pv.dataWithPDF(inside: rect) as CFData).flatMap({ CGPDFDocument($0) }), let pg = pdf.page(at: 1) {
                ctx.saveGState()
                ctx.clip(to: CGRect(x: m.x, y: size.height - m.y - rect.height * 0.75, width: rect.width * 0.75, height: rect.height * 0.75))
                ctx.translateBy(x: m.x, y: size.height - m.y - rect.height * 0.75); ctx.scaleBy(x: 0.75, y: 0.75)
                ctx.drawPDFPage(pg); ctx.restoreGState()
            }
            drawFurniture(ctx, size: size, margins: m, page: i + 1, pages: pages)
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return data as Data
    }
    private func drawFurniture(_ ctx: CGContext, size: CGSize, margins m: (x: CGFloat, y: CGFloat), page n: Int, pages: Int) {
        let g = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = g
        defer { NSGraphicsContext.restoreGraphicsState() }
        let f = NSFont(name: "Helvetica Neue", size: 9) ?? .systemFont(ofSize: 9)
        func text(_ s: String, align: NSTextAlignment, y: CGFloat) {
            guard !s.isEmpty else { return }
            let ps = NSMutableParagraphStyle(); ps.alignment = align
            NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: NSColor(white: 0.4, alpha: 1), .paragraphStyle: ps]).draw(in: NSRect(x: m.x, y: y, width: size.width - 2 * m.x, height: 14))
        }
        if !page.header.isEmpty && (n > 1 || page.firstPage) { text(fill(page.header, page: n, pages: pages), align: .left, y: size.height - m.y + 16) }
        text(fill(page.footer, page: n, pages: pages), align: .left, y: m.y - 30)
        if page.numbers != "none" { text(numberText(n, pages), align: page.numbers == "left" ? .left : page.numbers == "right" ? .right : .center, y: m.y - 30) }
    }

    func printDocument() {
        guard let d = pdfData(), let pdf = PDFDocument(data: d) else { return }
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.paperSize = page.size; info.orientation = page.landscape ? .landscape : .portrait
        info.leftMargin = 0; info.rightMargin = 0; info.topMargin = 0; info.bottomMargin = 0
        pdf.printOperation(for: info, scalingMode: .pageScaleNone, autoRotate: false)?.run()
    }
    func exportPDF() { if let u = savePanel(title + ".pdf") { writePDF(to: u) } }
    func writePDF(to u: URL) { if let d = pdfData() { try? d.write(to: u) } }
}
