// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import AppKit

extension SlidesModel {
    func host(_ i: Int) -> StaticSlideHost { StaticSlideHost(slide: slides[i], deck: deck, number: i + 1, images: images) }
    private var fileBase: String { title.isEmpty ? "slides" : title }

    // MARK: PDF / PNG
    @MainActor func exportPDF() {
        guard let u = savePanel(fileBase + ".pdf") else { return }
        writePDF(to: u)
    }
    @MainActor func writePDF(to u: URL) {
        var box = CGRect(x: 0, y: 0, width: slideW, height: slideH)
        guard let ctx = CGContext(u as CFURL, mediaBox: &box, nil) else { return }
        for i in slides.indices {
            let r = ImageRenderer(content: CanvasPage(m: host(i), interactive: false))
            r.render { _, draw in ctx.beginPDFPage(nil); draw(ctx); ctx.endPDFPage() }
        }
        ctx.closePDF()
    }
    @MainActor func png(_ i: Int) -> Data? {
        let r = ImageRenderer(content: CanvasPage(m: host(i), interactive: false)); r.scale = 2
        guard let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }
    @MainActor func exportPNGCurrent() { if let u = savePanel(fileBase + " – slide \(cur + 1).png"), let d = png(cur) { try? d.write(to: u) } }
    @MainActor func exportPNGAll() {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true; p.prompt = "Export here"; p.message = "Choose a folder for the slide images"
        guard p.runModal() == .OK, let dir = p.url else { return }
        for i in slides.indices { if let d = png(i) { try? d.write(to: dir.appendingPathComponent(String(format: "%@ %02d.png", fileBase, i + 1))) } }
    }

    // MARK: web slideshow
    func slideshowHTML() -> String {
        func esc(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;") }
        let th = theme, keys = Morph.keys(slides, deck: deck)
        let pages = slides.enumerated().map { i, s -> String in
            let bg = s.bg.isEmpty ? "bg" : s.bg
            var chrome = ""
            if !deck.footer.isEmpty { chrome += "<div style=\"position:absolute;left:44px;bottom:14px;font:14px 'Helvetica Neue',sans-serif;color:\(th.muted)\">\(esc(deck.footer))</div>" }
            if deck.numbers { chrome += "<div style=\"position:absolute;right:44px;bottom:14px;font:14px 'Helvetica Neue',sans-serif;color:\(th.muted)\">\(i + 1)</div>" }
            let page = PosterModel.pageHTML(s.els, bg: bg, w: slideW, h: slideH, resolveColor: { slideHex($0, th) }, resolveFont: { slideFont($0, th) },
                                            attrs: { "data-e=\"\($0.id)\" data-m=\"\(keys[i][$0.id] ?? 0)\"" }, imageFor: { ElementImages.dataURL($0, theme: th) })
            let t = s.transition.isEmpty ? deck.transition : s.transition
            return "<section class=\"slide\" data-t=\"\(t)\"><div class=\"inner\">\(page)\(chrome)</div></section>"
        }.joined(separator: "\n")
        let builds = "[" + slides.map { s in
            "[" + Builds.steps(s.els).map { st in
                "{\"a\":\(st.auto),\"i\":[" + st.items.map { it in "[\(it.id),\(it.delay),\(it.dur),\"\(s.els.first { $0.id == it.id }?.anim ?? "fade")\"]" }.joined(separator: ",") + "]}"
            }.joined(separator: ",") + "]"
        }.joined(separator: ",") + "]"
        let times = "[" + slides.map { String($0.secs) }.joined(separator: ",") + "]"
        return """
        <!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>\(esc(title))</title>
        <style>html,body{margin:0;height:100%;background:#000;overflow:hidden}.slide{position:fixed;inset:0;display:flex;align-items:center;justify-content:center;visibility:hidden;pointer-events:none}.slide.on{visibility:visible;pointer-events:auto}.inner{position:relative;width:960px;height:540px;transform-origin:center center;flex:none}</style></head><body>
        \(pages)
        <script>
        const S=[...document.querySelectorAll('.slide')],B=\(builds),T=\(times),AUTO=\(deck.auto),LOOP=\(deck.loop);let i=Math.max(0,Math.min(S.length-1,(parseInt(location.hash.slice(1))||1)-1)),st=0,timer=0;
        const FX={fade:[{opacity:0},{opacity:1}],rise:[{opacity:0,translate:'0 40px'},{opacity:1,translate:'0 0'}],'fly-left':[{translate:'-1200px 0'},{translate:'0 0'}],'fly-right':[{translate:'1200px 0'},{translate:'0 0'}],'fly-bottom':[{translate:'0 700px'},{translate:'0 0'}],zoom:[{opacity:0,scale:.6},{opacity:1,scale:1}],pop:[{opacity:0,scale:.2},{opacity:1,scale:1.08,offset:.7},{opacity:1,scale:1}],wipe:[{clipPath:'inset(0 100% 0 0)'},{clipPath:'inset(0 0 0 0)'}],blur:[{opacity:0,filter:'blur(18px)'},{opacity:1,filter:'blur(0)'}]};
        const TD={none:0,fade:500,push:550,slide:550,zoom:500,wipe:600,flip:700,morph:900};
        function fit(){const k=Math.min(innerWidth/960,innerHeight/540);S.forEach(s=>s.firstChild.style.transform='scale('+k+')')}
        function q(n,id){return S[n].querySelector('[data-e="'+id+'"]')}
        function steps(n,k,anim){(B[n]||[]).forEach((s,j)=>s.i.forEach(([id,d,u,f])=>{const e=q(n,id);if(!e)return;e.getAnimations().forEach(a=>a.cancel());if(j<k){e.style.visibility='';if(anim&&j==k-1)e.animate(FX[f]||FX.fade,{duration:u*1000,delay:d*1000,easing:'cubic-bezier(.2,.7,.3,1)',fill:'backwards'})}else e.style.visibility='hidden'}))}
        function autoStart(n,d){if(B[n][0]&&B[n][0].a)setTimeout(()=>{if(i==n&&st==0){st=1;steps(n,1,true);plan()}},d+50)}
        function plan(){clearTimeout(timer);if(AUTO&&T[i]>0)timer=setTimeout(next,T[i]*1000/((B[i]||[]).length+1))}
        function morph(a,b,d){const old={};a.querySelectorAll('[data-m]').forEach(e=>old[e.dataset.m]=e);const pa=a.querySelector('.inner>div'),pb=b.querySelector('.inner>div');
          pb.animate([{background:getComputedStyle(pa).background},{background:getComputedStyle(pb).background}],{duration:d,easing:'ease-in-out'});
          b.querySelectorAll('[data-e]').forEach(e=>{if(e.style.visibility=='hidden')return;const o=old[e.dataset.m];
            if(o&&o.style.visibility!='hidden'){const x=o.style,y=e.style;o.style.visibility='hidden';e.animate([{left:x.left,top:x.top,width:x.width,height:x.height,opacity:getComputedStyle(o).opacity,transform:x.transform||'none'},{left:y.left,top:y.top,width:y.width,height:y.height,opacity:getComputedStyle(e).opacity,transform:y.transform||'none'}],{duration:d,easing:'ease-in-out'})}
            else e.animate([{opacity:0},{opacity:0,offset:.4},{opacity:1}],{duration:d})});
          a.animate([{opacity:1},{opacity:0}],{duration:d*.5,fill:'forwards'});setTimeout(()=>{a.getAnimations().forEach(x=>x.cancel());a.querySelectorAll('[data-m]').forEach(e=>e.style.visibility='')},d+20)}
        function go(n,built){if(n<0||n>=S.length||n==i)return;const fw=n>i,a=S[i],b=S[n],t=(fw?b:a).dataset.t,d=TD[t]??500,X=fw?1:-1,P='perspective(1600px) rotateY(';
          st=built?(B[n]||[]).length:0;steps(n,st,false);b.classList.add('on');S.forEach(s=>s.style.zIndex=0);a.style.zIndex=1;b.style.zIndex=2;
          if(t=='morph'&&Math.abs(n-i)==1)morph(a,b,d);else if(d){const k={push:[[{transform:`translateX(${100*X}%)`},{transform:'none'}],[{transform:'none'},{transform:`translateX(${-100*X}%)`}]],slide:[[{transform:`translateX(${100*X}%)`},{transform:'none'}]],zoom:[[{opacity:0,transform:'scale(.86)'},{opacity:1,transform:'none'}]],wipe:[[{clipPath:fw?'inset(0 100% 0 0)':'inset(0 0 0 100%)'},{clipPath:'inset(0 0 0 0)'}]],flip:[[{transform:P+90*X+'deg)',opacity:0},{transform:P+90*X+'deg)',opacity:0,offset:.5},{transform:'none',opacity:1}],[{transform:'none'},{transform:P+(-90*X)+'deg)',offset:.5},{transform:P+(-90*X)+'deg)'}]]}[t]||[[{opacity:0},{opacity:1}]];
            b.animate(k[0],{duration:d,easing:'ease-in-out'});if(k[1])a.animate(k[1],{duration:d,easing:'ease-in-out'})}
          setTimeout(()=>{if(S[i]!==a)a.classList.remove('on')},d);i=n;history.replaceState(null,'','#'+(i+1));if(!built)autoStart(n,d);plan()}
        function next(){if(st<(B[i]||[]).length){st++;steps(i,st,true);plan()}else if(i<S.length-1)go(i+1);else if(LOOP)go(0)}
        function prev(){const m=B[i][0]&&B[i][0].a?1:0;if(st>m){st--;steps(i,st,false);plan()}else go(i-1,true)}
        onkeydown=e=>{if(['ArrowRight','ArrowDown',' ','PageDown','Enter'].includes(e.key))next();else if(['ArrowLeft','ArrowUp','PageUp','Backspace'].includes(e.key))prev();else if(e.key=='Home')go(0);else if(e.key=='End')go(S.length-1,true)};
        onclick=e=>e.clientX<innerWidth*0.25?prev():next();onresize=fit;fit();S[i].classList.add('on');steps(i,0,false);autoStart(i,0);plan();
        </script></body></html>
        """
    }
    func exportHTML() { if let u = savePanel(fileBase + ".html") { try? slideshowHTML().write(to: u, atomically: true, encoding: .utf8) } }
    func exportPPTX() {
        guard let u = savePanel(fileBase + ".pptx") else { return }
        do { try PPTX.write(slides, deck: deck, to: u) } catch { NSAlert(error: error).runModal() }
    }
}

// MARK: - PowerPoint (.pptx)

enum PPTX {
    private static let emu = 12700.0                                    // 1 slide px = 1pt = 12700 EMU
    private static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
    /// The part of the picture the canvas shows (cover + focal point + zoom), as a PowerPoint source crop.
    private static func crop(_ el: PEl, _ data: Data) -> String {
        guard !el.fit, let rep = NSBitmapImageRep(data: data), rep.pixelsWide > 0, rep.pixelsHigh > 0, el.w > 0, el.h > 0 else { return "" }
        let iw = Double(rep.pixelsWide), ih = Double(rep.pixelsHigh), k = max(el.w / iw, el.h / ih) * max(el.iz, 1)
        let vw = el.w / (iw * k), vh = el.h / (ih * k)                          // visible fraction of the picture
        let l = (1 - vw) * el.fx, t = (1 - vh) * el.fy
        func p(_ v: Double) -> Int { Int((v * 100000).rounded()) }
        return "<a:srcRect l=\"\(p(l))\" t=\"\(p(t))\" r=\"\(p(1 - vw - l))\" b=\"\(p(1 - vh - t))\"/>"
    }
    private static func hex6(_ s: String) -> String { let h = s.replacingOccurrences(of: "#", with: "").uppercased(); return h.count == 6 ? h : h.count == 8 ? String(h.prefix(6)) : "000000" }
    private static func e(_ v: Double) -> Int { Int((v * emu).rounded()) }
    private static let nsA = "http://schemas.openxmlformats.org/drawingml/2006/main", nsR = "http://schemas.openxmlformats.org/officeDocument/2006/relationships", nsP = "http://schemas.openxmlformats.org/presentationml/2006/main"
    private static let head = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
    private static let grp = "<p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"0\" cy=\"0\"/><a:chOff x=\"0\" y=\"0\"/><a:chExt cx=\"0\" cy=\"0\"/></a:xfrm></p:grpSpPr>"
    private static let relPrefix = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"

    static func write(_ slides: [Slide], deck: DeckSettings, to url: URL) throws {
        let fm = FileManager.default, th = themeFor(deck.theme)
        let root = fm.temporaryDirectory.appendingPathComponent("pptx-\(UUID().uuidString)", isDirectory: true)
        for d in ["_rels", "ppt/_rels", "ppt/slides/_rels", "ppt/slideMasters/_rels", "ppt/slideLayouts/_rels", "ppt/theme", "ppt/media"] { try fm.createDirectory(at: root.appendingPathComponent(d), withIntermediateDirectories: true) }
        defer { try? fm.removeItem(at: root) }
        func put(_ path: String, _ s: String) throws { try s.write(to: root.appendingPathComponent(path), atomically: true, encoding: .utf8) }
        func rels(_ items: [(String, String, String)]) -> String {
            head + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" + items.map { "<Relationship Id=\"\($0.0)\" Type=\"\(relPrefix)/\($0.1)\" Target=\"\($0.2)\"/>" }.joined() + "</Relationships>"
        }

        var mediaExts = Set<String>()
        let keys = Morph.keys(slides, deck: deck)
        func tname(_ n: Int) -> String { n < slides.count ? (slides[n].transition.isEmpty ? deck.transition : slides[n].transition) : "" }
        for (n, s) in slides.enumerated() {
            var shapes = "", rid = 2, slideRels: [(String, String, String)] = [("rId1", "slideLayout", "../slideLayouts/slideLayout1.xml")], nid = 2
            var spids: [Int: Int] = [:], textual = Set<Int>()
            let morphing = tname(n) == "morph" || tname(n + 1) == "morph"       // Morph pairs objects by name, so carried objects share one
            func nm(_ el: PEl, _ fallback: String) -> String { morphing ? "!!fo\(keys[n][el.id] ?? el.id)" : fallback }
            for el in s.els where !el.hidden {
                let x = e(el.x), y = e(el.y), w = e(el.w), h = e(el.type == "line" ? max(el.sw, 1) : el.h)
                let xfrm = "<a:xfrm\(el.rot != 0 ? " rot=\"\(Int(el.rot * 60000))\"" : "")><a:off x=\"\(x)\" y=\"\(y)\"/><a:ext cx=\"\(w)\" cy=\"\(h)\"/></a:xfrm>"
                func clr(_ c: String) -> String {
                    let h = slideHex(c, th).replacingOccurrences(of: "#", with: "")
                    var alpha = el.op
                    if h.count == 8, let a = Int(h.suffix(2), radix: 16) { alpha *= Double(a) / 255 }
                    if alpha < 0.999 { return "<a:srgbClr val=\"\(h.prefix(6).uppercased())\"><a:alpha val=\"\(Int(alpha * 100000))\"/></a:srgbClr>" }
                    return "<a:srgbClr val=\"\(hex6(slideHex(c, th)))\"/>"
                }
                func fill(_ c: String) -> String {
                    if c.isEmpty { return "<a:noFill/>" }
                    if !el.fill2.isEmpty && c == el.fill { return "<a:gradFill rotWithShape=\"1\"><a:gsLst><a:gs pos=\"0\">\(clr(el.fill))</a:gs><a:gs pos=\"100000\">\(clr(el.fill2))</a:gs></a:gsLst><a:lin ang=\"\(Int(((el.gang - 90).truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) * 60000))\" scaled=\"0\"/></a:gradFill>" }
                    return "<a:solidFill>\(clr(c))</a:solidFill>"
                }
                let fx = el.shadow ? "<a:effectLst><a:outerShdw blurRad=\"177800\" dist=\"76200\" dir=\"5400000\" algn=\"t\" rotWithShape=\"0\"><a:srgbClr val=\"000000\"><a:alpha val=\"35000\"/></a:srgbClr></a:outerShdw></a:effectLst>" : ""
                func line(_ c: String, _ wpx: Double) -> String { c.isEmpty || wpx <= 0 ? "<a:ln><a:noFill/></a:ln>" : "<a:ln w=\"\(e(wpx))\"><a:solidFill>\(clr(c))</a:solidFill></a:ln>" }
                let id = nid; nid += 1; spids[el.id] = id
                if !["image", "line", "chart", "table"].contains(el.type) { textual.insert(el.id) }
                switch el.type {
                case "text":
                    let anchor = el.valign == "middle" ? "ctr" : el.valign == "bottom" ? "b" : "t", algn = el.align == "center" ? "ctr" : el.align == "right" ? "r" : "l"
                    let paras = el.text.components(separatedBy: "\n").map { line -> String in
                        let ppr = el.bullets ? "<a:pPr marL=\"342900\" indent=\"-342900\" algn=\"\(algn)\"><a:buFont typeface=\"Arial\"/><a:buChar char=\"•\"/></a:pPr>" : "<a:pPr algn=\"\(algn)\"><a:buNone/></a:pPr>"
                        let sz = Int(el.size * 100)
                        if line.isEmpty { return "<a:p>\(ppr)<a:endParaRPr lang=\"en-GB\" sz=\"\(sz)\"/></a:p>" }
                        return "<a:p>\(ppr)<a:r><a:rPr lang=\"en-GB\" sz=\"\(sz)\" b=\"\(el.bold ? 1 : 0)\" i=\"\(el.italic ? 1 : 0)\" dirty=\"0\">\(fill(el.color))<a:latin typeface=\"\(esc(slideFont(el.font, th)))\"/></a:rPr><a:t>\(esc(line))</a:t></a:r></a:p>"
                    }.joined()
                    shapes += "<p:sp><p:nvSpPr><p:cNvPr id=\"\(id)\" name=\"\(nm(el, "Text \(id)"))\"/><p:cNvSpPr txBox=\"1\"/><p:nvPr/></p:nvSpPr><p:spPr>\(xfrm)<a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom>\(fill(el.fill))<a:ln><a:noFill/></a:ln></p:spPr><p:txBody><a:bodyPr wrap=\"square\" lIns=\"0\" tIns=\"0\" rIns=\"0\" bIns=\"0\" anchor=\"\(anchor)\"><a:noAutofit/></a:bodyPr><a:lstStyle/>\(paras)</p:txBody></p:sp>"
                case "shape":
                    shapes += "<p:sp><p:nvSpPr><p:cNvPr id=\"\(id)\" name=\"\(nm(el, "\(CanvasShapes.name(el.kind)) \(id)"))\"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr><p:spPr>\(xfrm)<a:prstGeom prst=\"\(CanvasShapes.prst(el.kind))\"><a:avLst/></a:prstGeom>\(fill(el.fill))\(line(el.stroke, el.sw))\(fx)</p:spPr></p:sp>"
                case "rect", "ellipse":
                    let geom = el.type == "ellipse" ? "<a:prstGeom prst=\"ellipse\"><a:avLst/></a:prstGeom>" : (el.rad > 0 ? "<a:prstGeom prst=\"roundRect\"><a:avLst><a:gd name=\"adj\" fmla=\"val \(Int(min(50000, el.rad / max(1, min(el.w, el.h)) * 100000)))\"/></a:avLst></a:prstGeom>" : "<a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom>")
                    shapes += "<p:sp><p:nvSpPr><p:cNvPr id=\"\(id)\" name=\"\(nm(el, "Shape \(id)"))\"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr><p:spPr>\(xfrm)\(geom)\(fill(el.fill))\(line(el.stroke, el.sw))\(fx)</p:spPr></p:sp>"
                case "line":
                    let lineColor = el.stroke.isEmpty ? "fg" : el.stroke
                    shapes += "<p:cxnSp><p:nvCxnSpPr><p:cNvPr id=\"\(id)\" name=\"\(nm(el, "Line \(id)"))\"/><p:cNvCxnSpPr/><p:nvPr/></p:nvCxnSpPr><p:spPr><a:xfrm><a:off x=\"\(x)\" y=\"\(y)\"/><a:ext cx=\"\(w)\" cy=\"0\"/></a:xfrm><a:prstGeom prst=\"line\"><a:avLst/></a:prstGeom>\(line(lineColor, max(el.sw, 1)))</p:spPr></p:cxnSp>"
                case "table":
                    let rows = TableKit.rows(el.text); guard !rows.isEmpty else { continue }
                    let cols = rows[0].count, colW = w / max(cols, 1), rowH = h / rows.count, numeric = TableKit.numericCols(rows)
                    let head = hex6(slideHex(el.fill.isEmpty ? "accent" : el.fill, th)), body = hex6(slideHex(el.color, th)), line = hex6(slideHex("muted", th))
                    let headWhite = TableKit.luminance(Color(hex: "#" + head)) <= 0.6
                    var trs = ""
                    for (r, row) in rows.enumerated() {
                        trs += "<a:tr h=\"\(rowH)\">"
                        for (c, cell) in row.enumerated() {
                            let isHead = r == 0, color = isHead ? (headWhite ? "FFFFFF" : "000000") : body
                            let fillX = isHead ? "<a:solidFill><a:srgbClr val=\"\(head)\"/></a:solidFill>" : (el.bullets && r % 2 == 0 ? "<a:solidFill><a:srgbClr val=\"\(line)\"><a:alpha val=\"14000\"/></a:srgbClr></a:solidFill>" : "<a:noFill/>")
                            trs += "<a:tc><a:txBody><a:bodyPr/><a:lstStyle/><a:p><a:pPr algn=\"\(numeric.contains(c) ? "r" : "l")\"/>" + (cell.isEmpty ? "<a:endParaRPr lang=\"en-GB\" sz=\"\(Int(el.size * 100))\"/>" : "<a:r><a:rPr lang=\"en-GB\" sz=\"\(Int(el.size * 100))\" b=\"\(isHead && el.bold ? 1 : 0)\" dirty=\"0\"><a:solidFill><a:srgbClr val=\"\(color)\"/></a:solidFill><a:latin typeface=\"\(esc(slideFont(el.font.isEmpty ? "@body" : el.font, th)))\"/></a:rPr><a:t>\(esc(cell))</a:t></a:r>") + "</a:p></a:txBody><a:tcPr marL=\"114300\" marR=\"114300\" anchor=\"ctr\"><a:lnB w=\"6350\"><a:solidFill><a:srgbClr val=\"\(line)\"/></a:solidFill></a:lnB>\(fillX)</a:tcPr></a:tc>"
                        }
                        trs += "</a:tr>"
                    }
                    shapes += "<p:graphicFrame><p:nvGraphicFramePr><p:cNvPr id=\"\(id)\" name=\"\(nm(el, "Table \(id)"))\"/><p:cNvGraphicFramePr><a:graphicFrameLocks noGrp=\"1\"/></p:cNvGraphicFramePr><p:nvPr/></p:nvGraphicFramePr><p:xfrm><a:off x=\"\(x)\" y=\"\(y)\"/><a:ext cx=\"\(w)\" cy=\"\(h)\"/></p:xfrm><a:graphic><a:graphicData uri=\"http://schemas.openxmlformats.org/drawingml/2006/table\"><a:tbl><a:tblPr firstRow=\"1\" bandRow=\"1\"/><a:tblGrid>" + String(repeating: "<a:gridCol w=\"\(colW)\"/>", count: cols) + "</a:tblGrid>\(trs)</a:tbl></a:graphicData></a:graphic></p:graphicFrame>"
                case "chart":
                    guard let data = ElementImages.png(el, theme: th) else { continue }
                    mediaExts.insert("png")
                    let name = "chart\(n + 1)-\(id).png"; try data.write(to: root.appendingPathComponent("ppt/media/\(name)"))
                    let r = "rId\(rid)"; rid += 1; slideRels.append((r, "image", "../media/\(name)"))
                    shapes += "<p:pic><p:nvPicPr><p:cNvPr id=\"\(id)\" name=\"\(nm(el, "Chart \(id)"))\" descr=\"Chart\"/><p:cNvPicPr/><p:nvPr/></p:nvPicPr><p:blipFill><a:blip r:embed=\"\(r)\"/><a:stretch><a:fillRect/></a:stretch></p:blipFill><p:spPr>\(xfrm)<a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></p:spPr></p:pic>"
                default:
                    guard let comma = el.src.firstIndex(of: ","), let data = Data(base64Encoded: String(el.src[el.src.index(after: comma)...])) else { continue }
                    let ext = el.src.hasPrefix("data:image/png") ? "png" : "jpeg"; mediaExts.insert(ext)
                    let name = "image\(n + 1)-\(id).\(ext)"; try data.write(to: root.appendingPathComponent("ppt/media/\(name)"))
                    let r = "rId\(rid)"; rid += 1; slideRels.append((r, "image", "../media/\(name)"))
                    shapes += "<p:pic><p:nvPicPr><p:cNvPr id=\"\(id)\" name=\"\(nm(el, "Picture \(id)"))\"/><p:cNvPicPr/><p:nvPr/></p:nvPicPr><p:blipFill><a:blip r:embed=\"\(r)\"\(el.op < 0.999 ? "><a:alphaModFix amt=\"\(Int(el.op * 100000))\"/></a:blip>" : "/>")\(crop(el, data))<a:stretch><a:fillRect/></a:stretch></p:blipFill><p:spPr>\(xfrm)<a:prstGeom prst=\"\(el.rad > 0 ? "roundRect" : "rect")\"><a:avLst/></a:prstGeom>\(fx)</p:spPr></p:pic>"
                }
            }
            let bg = hex6(slideHex(s.bg.isEmpty ? "bg" : s.bg, th))
            try put("ppt/slides/slide\(n + 1).xml", head + "<p:sld xmlns:a=\"\(nsA)\" xmlns:r=\"\(nsR)\" xmlns:p=\"\(nsP)\"><p:cSld><p:bg><p:bgPr><a:solidFill><a:srgbClr val=\"\(bg)\"/></a:solidFill><a:effectLst/></p:bgPr></p:bg><p:spTree>\(grp)\(shapes)</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr>\(transitionXML(tname(n), advance: deck.auto && s.secs > 0 ? s.secs : nil))\(timingXML(s.els, spids: spids, textual: textual))</p:sld>")
            try put("ppt/slides/_rels/slide\(n + 1).xml.rels", rels(slideRels))
        }

        let sp = "<p:cSld><p:spTree>\(grp)</p:spTree></p:cSld>"
        try put("ppt/slideLayouts/slideLayout1.xml", head + "<p:sldLayout xmlns:a=\"\(nsA)\" xmlns:r=\"\(nsR)\" xmlns:p=\"\(nsP)\" type=\"blank\" preserve=\"1\">\(sp)<p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sldLayout>")
        try put("ppt/slideLayouts/_rels/slideLayout1.xml.rels", rels([("rId1", "slideMaster", "../slideMasters/slideMaster1.xml")]))
        try put("ppt/slideMasters/slideMaster1.xml", head + "<p:sldMaster xmlns:a=\"\(nsA)\" xmlns:r=\"\(nsR)\" xmlns:p=\"\(nsP)\"><p:cSld><p:bg><p:bgRef idx=\"1001\"><a:schemeClr val=\"bg1\"/></p:bgRef></p:bg><p:spTree>\(grp)</p:spTree></p:cSld><p:clrMap bg1=\"lt1\" tx1=\"dk1\" bg2=\"lt2\" tx2=\"dk2\" accent1=\"accent1\" accent2=\"accent2\" accent3=\"accent3\" accent4=\"accent4\" accent5=\"accent5\" accent6=\"accent6\" hlink=\"hlink\" folHlink=\"folHlink\"/><p:sldLayoutIdLst><p:sldLayoutId id=\"2147483649\" r:id=\"rId1\"/></p:sldLayoutIdLst></p:sldMaster>")
        try put("ppt/slideMasters/_rels/slideMaster1.xml.rels", rels([("rId1", "slideLayout", "../slideLayouts/slideLayout1.xml"), ("rId2", "theme", "../theme/theme1.xml")]))
        try put("ppt/theme/theme1.xml", head + "<a:theme xmlns:a=\"\(nsA)\" name=\"FreeOffice\"><a:themeElements><a:clrScheme name=\"FreeOffice\"><a:dk1><a:srgbClr val=\"000000\"/></a:dk1><a:lt1><a:srgbClr val=\"FFFFFF\"/></a:lt1><a:dk2><a:srgbClr val=\"1F2937\"/></a:dk2><a:lt2><a:srgbClr val=\"F3F4F6\"/></a:lt2><a:accent1><a:srgbClr val=\"\(hex6(th.accent))\"/></a:accent1><a:accent2><a:srgbClr val=\"F6A33B\"/></a:accent2><a:accent3><a:srgbClr val=\"12B76A\"/></a:accent3><a:accent4><a:srgbClr val=\"D92D20\"/></a:accent4><a:accent5><a:srgbClr val=\"7A3FF2\"/></a:accent5><a:accent6><a:srgbClr val=\"0BA5EC\"/></a:accent6><a:hlink><a:srgbClr val=\"2E6DF6\"/></a:hlink><a:folHlink><a:srgbClr val=\"7A3FF2\"/></a:folHlink></a:clrScheme><a:fontScheme name=\"FreeOffice\"><a:majorFont><a:latin typeface=\"\(esc(th.heading))\"/><a:ea typeface=\"\"/><a:cs typeface=\"\"/></a:majorFont><a:minorFont><a:latin typeface=\"\(esc(th.body))\"/><a:ea typeface=\"\"/><a:cs typeface=\"\"/></a:minorFont></a:fontScheme><a:fmtScheme name=\"FreeOffice\"><a:fillStyleLst><a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill><a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill><a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill></a:fillStyleLst><a:lnStyleLst><a:ln w=\"6350\"><a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill></a:ln><a:ln w=\"12700\"><a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill></a:ln><a:ln w=\"19050\"><a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill></a:ln></a:lnStyleLst><a:effectStyleLst><a:effectStyle><a:effectLst/></a:effectStyle><a:effectStyle><a:effectLst/></a:effectStyle><a:effectStyle><a:effectLst/></a:effectStyle></a:effectStyleLst><a:bgFillStyleLst><a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill><a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill><a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill></a:bgFillStyleLst></a:fmtScheme></a:themeElements></a:theme>")
        try put("ppt/presentation.xml", head + "<p:presentation xmlns:a=\"\(nsA)\" xmlns:r=\"\(nsR)\" xmlns:p=\"\(nsP)\"><p:sldMasterIdLst><p:sldMasterId id=\"2147483648\" r:id=\"rId1\"/></p:sldMasterIdLst><p:sldIdLst>"
            + slides.indices.map { "<p:sldId id=\"\(256 + $0)\" r:id=\"rId\($0 + 2)\"/>" }.joined() + "</p:sldIdLst><p:sldSz cx=\"12192000\" cy=\"6858000\"/><p:notesSz cx=\"6858000\" cy=\"9144000\"/></p:presentation>")
        try put("ppt/_rels/presentation.xml.rels", rels([("rId1", "slideMaster", "slideMasters/slideMaster1.xml")] + slides.indices.map { ("rId\($0 + 2)", "slide", "slides/slide\($0 + 1).xml") } + [("rId\(slides.count + 2)", "theme", "theme/theme1.xml")]))
        try put("_rels/.rels", rels([("rId1", "officeDocument", "ppt/presentation.xml")]))
        let types = head + "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/>"
            + mediaExts.sorted().map { "<Default Extension=\"\($0)\" ContentType=\"image/\($0)\"/>" }.joined()
            + "<Override PartName=\"/ppt/presentation.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml\"/><Override PartName=\"/ppt/slideMasters/slideMaster1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slideMaster+xml\"/><Override PartName=\"/ppt/slideLayouts/slideLayout1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slideLayout+xml\"/><Override PartName=\"/ppt/theme/theme1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.theme+xml\"/>"
            + slides.indices.map { "<Override PartName=\"/ppt/slides/slide\($0 + 1).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slide+xml\"/>" }.joined() + "</Types>"
        try put("[Content_Types].xml", types)

        try? fm.removeItem(at: url)
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/zip"); p.arguments = ["-q", "-X", "-r", url.path, "[Content_Types].xml", "_rels", "ppt"]; p.currentDirectoryURL = root
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try p.run(); p.waitUntilExit()
        if p.terminationStatus != 0 { throw XLSXError("Couldn't create the .pptx file.") }
    }

    // MARK: motion
    static func transitionXML(_ t: String, advance: Double?) -> String {
        let adv = advance.map { " advTm=\"\(Int($0 * 1000))\"" } ?? ""
        func plain(_ inner: String, _ spd: String = "med") -> String { "<p:transition spd=\"\(spd)\"\(adv)>\(inner)</p:transition>" }
        func alt(_ ns: String, _ uri: String, _ inner: String) -> String {
            "<mc:AlternateContent xmlns:mc=\"http://schemas.openxmlformats.org/markup-compatibility/2006\"><mc:Choice xmlns:\(ns)=\"\(uri)\" Requires=\"\(ns)\">\(plain(inner, "slow"))</mc:Choice><mc:Fallback>\(plain("<p:fade/>", "slow"))</mc:Fallback></mc:AlternateContent>"
        }
        switch t {
        case "none": return advance == nil ? "" : "<p:transition\(adv)/>"
        case "push": return plain("<p:push/>")
        case "slide": return plain("<p:cover/>")
        case "zoom": return plain("<p:zoom/>")
        case "wipe": return plain("<p:wipe/>")
        case "flip": return alt("p14", "http://schemas.microsoft.com/office/powerpoint/2010/main", "<p14:flip dir=\"l\"/>")
        case "morph": return alt("p159", "http://schemas.microsoft.com/office/powerpoint/2015/09/main", "<p159:morph option=\"byObject\"/>")
        default: return plain("<p:fade/>")
        }
    }
    /// Builds as a PowerPoint animation timeline (entrance effects, in click order).
    static func timingXML(_ els: [PEl], spids: [Int: Int], textual: Set<Int>) -> String {
        let steps = Builds.steps(els); guard !steps.isEmpty else { return "" }
        var cid = 2
        func next() -> Int { cid += 1; return cid }
        var clicks = "", built: [Int] = []
        for st in steps {
            var items = ""
            for (k, it) in st.items.enumerated() {
                guard let sp = spids[it.id], let e = els.first(where: { $0.id == it.id }) else { continue }
                built.append(sp)
                let tgt = "<p:tgtEl><p:spTgt spid=\"\(sp)\"/></p:tgtEl>", d = Int(it.dur * 1000)
                func fade() -> String { "<p:animEffect transition=\"in\" filter=\"fade\"><p:cBhvr><p:cTn id=\"\(next())\" dur=\"\(d)\"/>\(tgt)</p:cBhvr></p:animEffect>" }
                func move(_ attr: String, _ from: String, _ to: String) -> String {
                    "<p:anim calcmode=\"lin\" valueType=\"num\"><p:cBhvr additive=\"base\"><p:cTn id=\"\(next())\" dur=\"\(d)\" fill=\"hold\"/>\(tgt)<p:attrNameLst><p:attrName>\(attr)</p:attrName></p:attrNameLst></p:cBhvr><p:tavLst><p:tav tm=\"0\"><p:val><p:strVal val=\"\(from)\"/></p:val></p:tav><p:tav tm=\"100000\"><p:val><p:strVal val=\"\(to)\"/></p:val></p:tav></p:tavLst></p:anim>"
                }
                let preset: (Int, Int, String)
                switch e.anim {
                case "rise": preset = (42, 0, fade() + move("ppt_y", "#ppt_y+.1", "#ppt_y"))
                case "fly-left": preset = (2, 8, move("ppt_x", "0-#ppt_w/2", "#ppt_x") + move("ppt_y", "#ppt_y", "#ppt_y"))
                case "fly-right": preset = (2, 2, move("ppt_x", "1+#ppt_w/2", "#ppt_x") + move("ppt_y", "#ppt_y", "#ppt_y"))
                case "fly-bottom": preset = (2, 4, move("ppt_x", "#ppt_x", "#ppt_x") + move("ppt_y", "1+#ppt_h/2", "#ppt_y"))
                case "zoom", "pop": preset = (53, 16, move("ppt_w", "0", "#ppt_w") + move("ppt_h", "0", "#ppt_h") + fade())
                case "wipe": preset = (22, 8, "<p:animEffect transition=\"in\" filter=\"wipe(left)\"><p:cBhvr><p:cTn id=\"\(next())\" dur=\"\(d)\"/>\(tgt)</p:cBhvr></p:animEffect>")
                default: preset = (10, 0, fade())
                }
                let node = k == 0 ? (st.auto ? (e.atrig == "with" ? "withEffect" : "afterEffect") : "clickEffect") : (e.atrig == "after" ? "afterEffect" : "withEffect")
                let set = "<p:set><p:cBhvr><p:cTn id=\"\(next())\" dur=\"1\" fill=\"hold\"><p:stCondLst><p:cond delay=\"0\"/></p:stCondLst></p:cTn>\(tgt)<p:attrNameLst><p:attrName>style.visibility</p:attrName></p:attrNameLst></p:cBhvr><p:to><p:strVal val=\"visible\"/></p:to></p:set>"
                let grp = textual.contains(it.id) ? " grpId=\"0\"" : ""
                items += "<p:par><p:cTn id=\"\(next())\" presetID=\"\(preset.0)\" presetClass=\"entr\" presetSubtype=\"\(preset.1)\" fill=\"hold\"\(grp) nodeType=\"\(node)\"><p:stCondLst><p:cond delay=\"\(Int(it.delay * 1000))\"/></p:stCondLst><p:childTnLst>\(set)\(preset.2)</p:childTnLst></p:cTn></p:par>"
            }
            let start = st.auto ? "<p:cond delay=\"indefinite\"/><p:cond evt=\"onBegin\" delay=\"0\"><p:tn val=\"2\"/></p:cond>" : "<p:cond delay=\"indefinite\"/>"
            clicks += "<p:par><p:cTn id=\"\(next())\" fill=\"hold\"><p:stCondLst>\(start)</p:stCondLst><p:childTnLst><p:par><p:cTn id=\"\(next())\" fill=\"hold\"><p:stCondLst><p:cond delay=\"0\"/></p:stCondLst><p:childTnLst>\(items)</p:childTnLst></p:cTn></p:par></p:childTnLst></p:cTn></p:par>"
        }
        let bld = els.filter { textual.contains($0.id) && !$0.anim.isEmpty }.compactMap { spids[$0.id] }.map { "<p:bldP spid=\"\($0)\" grpId=\"0\" animBg=\"1\"/>" }.joined()
        return "<p:timing><p:tnLst><p:par><p:cTn id=\"1\" dur=\"indefinite\" restart=\"never\" nodeType=\"tmRoot\"><p:childTnLst><p:seq concurrent=\"1\" nextAc=\"seek\"><p:cTn id=\"2\" dur=\"indefinite\" nodeType=\"mainSeq\"><p:childTnLst>\(clicks)</p:childTnLst></p:cTn><p:prevCondLst><p:cond evt=\"onPrev\" delay=\"0\"><p:tgtEl><p:sldTgt/></p:tgtEl></p:cond></p:prevCondLst><p:nextCondLst><p:cond evt=\"onNext\" delay=\"0\"><p:tgtEl><p:sldTgt/></p:tgtEl></p:cond></p:nextCondLst></p:seq></p:childTnLst></p:cTn></p:par></p:tnLst>\(bld.isEmpty ? "" : "<p:bldLst>\(bld)</p:bldLst>")</p:timing>"
    }
}
