// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import AppKit

// A free-form canvas shared by Poster (one big page) and Slides (one page per slide):
// multi-select, smart guides, groups, layers, rotation, effects, a shape library and image cropping.

struct PEl: Identifiable, Equatable {
    var id: Int
    var type: String                      // text | rect | ellipse | line | image | shape
    var x: Double, y: Double, w: Double, h: Double
    var text = "", font = "Helvetica Neue", size: Double = 36, bold = false, italic = false, color = "#111111", align = "left", fill = ""
    var stroke = "", sw: Double = 0, rad: Double = 0, src = ""
    var bullets = false, valign = "top"
    var role = ""                          // set by the Designer so it can re-read a designed slide
    var fx = 0.5, fy = 0.5, fit = false     // images: focal point for cropping (0…1), or fit inside without cropping
    var iz = 1.0                           // images: extra zoom when cropping
    var kind = ""                          // shapes: triangle · star · arrow · chevron · hexagon · diamond · pentagon · callout · plus · heart
    var rot = 0.0, op = 1.0, shadow = false // rotation (degrees), opacity, drop shadow
    var fill2 = "", gang = 90.0            // gradient: second colour and angle
    var ls = 0.0, ks = 0.0                 // text: extra line spacing, letter spacing
    var hidden = false, locked = false
    var group = 0                          // elements sharing a non-zero group move and select together
    var anim = "", aord = 0, atrig = ""     // build animation: entrance effect, order, trigger ("" on click · "with" · "after" previous)
    var adur = 0.5, adel = 0.0             // build duration and extra delay (seconds)

    init(id: Int, type: String, x: Double, y: Double, w: Double, h: Double) { self.id = id; self.type = type; self.x = x; self.y = y; self.w = w; self.h = h }
    init?(_ d: [String: Any]) {
        func num(_ k: String) -> Double? { (d[k] as? NSNumber)?.doubleValue }
        func flag(_ k: String) -> Bool { (d[k] as? NSNumber)?.boolValue ?? false }
        guard let id = (d["id"] as? NSNumber)?.intValue, let t = d["type"] as? String else { return nil }
        self.init(id: id, type: t, x: num("x") ?? 0, y: num("y") ?? 0, w: num("w") ?? 100, h: num("h") ?? 100)
        text = (d["text"] as? String) ?? ""; font = (d["font"] as? String) ?? "Helvetica Neue"; size = num("size") ?? 36
        bold = flag("bold"); italic = flag("italic")
        color = (d["color"] as? String) ?? "#111111"; align = (d["align"] as? String) ?? "left"; fill = (d["fill"] as? String) ?? ""
        stroke = (d["stroke"] as? String) ?? ""; sw = num("sw") ?? 0; rad = num("rad") ?? 0; src = (d["src"] as? String) ?? ""
        bullets = flag("bullets"); valign = (d["valign"] as? String) ?? "top"
        role = (d["role"] as? String) ?? ""; fx = num("fx") ?? 0.5; fy = num("fy") ?? 0.5; fit = flag("fit"); iz = num("iz") ?? 1
        kind = (d["kind"] as? String) ?? ""; rot = num("rot") ?? 0; op = num("op") ?? 1; shadow = flag("shadow")
        fill2 = (d["fill2"] as? String) ?? ""; gang = num("gang") ?? 90; ls = num("ls") ?? 0; ks = num("ks") ?? 0
        hidden = flag("hidden"); locked = flag("locked"); group = (d["group"] as? NSNumber)?.intValue ?? 0
        anim = (d["anim"] as? String) ?? ""; aord = (d["aord"] as? NSNumber)?.intValue ?? 0; atrig = (d["atrig"] as? String) ?? ""; adur = num("adur") ?? 0.5; adel = num("adel") ?? 0
    }
    var dict: [String: Any] {
        var o: [String: Any] = ["id": id, "type": type, "x": x.rounded(), "y": y.rounded(), "w": w.rounded(), "h": h.rounded()]
        switch type {
        case "text": o.merge(["text": text, "font": font, "size": size, "bold": bold, "italic": italic, "color": color, "align": align, "fill": fill, "bullets": bullets, "valign": valign]) { $1 }; if !role.isEmpty { o["role"] = role }
            if ls != 0 { o["ls"] = ls }; if ks != 0 { o["ks"] = ks }
        case "rect", "shape": o.merge(["fill": fill, "stroke": stroke, "sw": sw, "rad": rad]) { $1 }; if type == "shape" { o["kind"] = kind }
        case "ellipse": o.merge(["fill": fill, "stroke": stroke, "sw": sw]) { $1 }
        case "line": o.merge(["stroke": stroke, "sw": sw]) { $1 }
        case "chart": o.merge(["text": text, "kind": kind, "src": src, "bullets": bullets, "bold": bold, "color": color, "size": size]) { $1 }      // data table · chart type · palette · legend · value labels
        case "table": o.merge(["text": text, "font": font, "size": size, "bold": bold, "color": color, "fill": fill, "bullets": bullets]) { $1 }       // data table · header fill · bullets = striped rows
        default: o["src"] = src; o["fx"] = fx; o["fy"] = fy; o["fit"] = fit; o["rad"] = rad; if iz != 1 { o["iz"] = iz }
        }
        if rot != 0 { o["rot"] = rot }; if op != 1 { o["op"] = op }; if shadow { o["shadow"] = true }
        if !fill2.isEmpty { o["fill2"] = fill2; o["gang"] = gang }
        if hidden { o["hidden"] = true }; if locked { o["locked"] = true }; if group != 0 { o["group"] = group }
        if !anim.isEmpty { o["anim"] = anim; o["aord"] = aord; if !atrig.isEmpty { o["atrig"] = atrig }; if adur != 0.5 { o["adur"] = adur }; if adel != 0 { o["adel"] = adel } }
        return o
    }
    var frame: CGRect { CGRect(x: x, y: y, width: w, height: type == "line" ? max(sw, 1) : h) }
    var label: String {
        switch type {
        case "text": let t = DocLinks.plain(text).components(separatedBy: "\n").first ?? ""; return t.isEmpty ? "Text" : t
        case "image": return fit ? "Icon" : "Picture"
        case "chart": return "Chart"
        case "table": return "Table"
        case "shape": return CanvasShapes.name(kind)
        case "rect": return rad > 0 ? "Rounded rectangle" : "Rectangle"
        case "ellipse": return "Ellipse"
        default: return "Line"
        }
    }
    var symbol: String { switch type { case "text": return "textformat"; case "image": return "photo"; case "chart": return "chart.bar.xaxis"; case "table": return "tablecells"; case "line": return "line.diagonal"; case "ellipse": return "circle"; default: return "square.on.circle" } }
}

// MARK: - The shape library (shared by the canvas, HTML export and PowerPoint export)

enum CanvasShapes {
    static let all: [(kind: String, name: String, prst: String)] = [("triangle", "Triangle", "triangle"), ("diamond", "Diamond", "diamond"), ("pentagon", "Pentagon", "pentagon"), ("hexagon", "Hexagon", "hexagon"),
        ("star", "Star", "star5"), ("arrow", "Arrow", "rightArrow"), ("chevron", "Chevron", "chevron"), ("plus", "Plus", "plus"), ("callout", "Speech bubble", "wedgeRectCallout"), ("heart", "Heart", "heart")]
    static func name(_ k: String) -> String { all.first { $0.kind == k }?.name ?? "Shape" }
    static func prst(_ k: String) -> String { all.first { $0.kind == k }?.prst ?? "rect" }
    /// Outline points in 0…1 (used for clip paths in HTML; the canvas uses smoother paths for heart and callout).
    static func points(_ k: String) -> [CGPoint] {
        switch k {
        case "triangle": return [CGPoint(x: 0.5, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)]
        case "diamond": return [CGPoint(x: 0.5, y: 0), CGPoint(x: 1, y: 0.5), CGPoint(x: 0.5, y: 1), CGPoint(x: 0, y: 0.5)]
        case "pentagon": return (0..<5).map { i in let a = -Double.pi / 2 + Double(i) * 2 * .pi / 5; return CGPoint(x: 0.5 + 0.5 * cos(a), y: 0.52 + 0.5 * sin(a)) }
        case "hexagon": return [CGPoint(x: 0.25, y: 0), CGPoint(x: 0.75, y: 0), CGPoint(x: 1, y: 0.5), CGPoint(x: 0.75, y: 1), CGPoint(x: 0.25, y: 1), CGPoint(x: 0, y: 0.5)]
        case "star": return (0..<10).map { i in let a = -Double.pi / 2 + Double(i) * .pi / 5, r = i % 2 == 0 ? 0.5 : 0.2; return CGPoint(x: 0.5 + r * cos(a), y: 0.53 + r * sin(a)) }
        case "arrow": return [CGPoint(x: 0, y: 0.3), CGPoint(x: 0.6, y: 0.3), CGPoint(x: 0.6, y: 0), CGPoint(x: 1, y: 0.5), CGPoint(x: 0.6, y: 1), CGPoint(x: 0.6, y: 0.7), CGPoint(x: 0, y: 0.7)]
        case "chevron": return [CGPoint(x: 0, y: 0), CGPoint(x: 0.7, y: 0), CGPoint(x: 1, y: 0.5), CGPoint(x: 0.7, y: 1), CGPoint(x: 0, y: 1), CGPoint(x: 0.3, y: 0.5)]
        case "plus": return [CGPoint(x: 0.35, y: 0), CGPoint(x: 0.65, y: 0), CGPoint(x: 0.65, y: 0.35), CGPoint(x: 1, y: 0.35), CGPoint(x: 1, y: 0.65), CGPoint(x: 0.65, y: 0.65), CGPoint(x: 0.65, y: 1), CGPoint(x: 0.35, y: 1), CGPoint(x: 0.35, y: 0.65), CGPoint(x: 0, y: 0.65), CGPoint(x: 0, y: 0.35), CGPoint(x: 0.35, y: 0.35)]
        case "callout": return [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 0.75), CGPoint(x: 0.4, y: 0.75), CGPoint(x: 0.2, y: 1), CGPoint(x: 0.25, y: 0.75), CGPoint(x: 0, y: 0.75)]
        case "heart": return [CGPoint(x: 0.5, y: 0.25), CGPoint(x: 0.75, y: 0), CGPoint(x: 1, y: 0.2), CGPoint(x: 1, y: 0.45), CGPoint(x: 0.5, y: 1), CGPoint(x: 0, y: 0.45), CGPoint(x: 0, y: 0.2), CGPoint(x: 0.25, y: 0)]
        default: return [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)]
        }
    }
}

struct KindShape: Shape {
    let kind: String
    func path(in r: CGRect) -> Path {
        var p = Path()
        func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
        switch kind {
        case "heart":
            p.move(to: pt(0.5, 1)); p.addCurve(to: pt(0, 0.3), control1: pt(0.15, 0.78), control2: pt(0, 0.55))
            p.addCurve(to: pt(0.5, 0.18), control1: pt(0, 0), control2: pt(0.4, -0.05)); p.addCurve(to: pt(1, 0.3), control1: pt(0.6, -0.05), control2: pt(1, 0))
            p.addCurve(to: pt(0.5, 1), control1: pt(1, 0.55), control2: pt(0.85, 0.78)); p.closeSubpath()
        case "callout":
            p.addRoundedRect(in: CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height * 0.75), cornerSize: CGSize(width: min(r.width, r.height) * 0.12, height: min(r.width, r.height) * 0.12))
            p.move(to: pt(0.22, 0.74)); p.addLine(to: pt(0.15, 1)); p.addLine(to: pt(0.42, 0.74)); p.closeSubpath()
        default: let ps = CanvasShapes.points(kind); p.move(to: pt(ps[0].x, ps[0].y)); for q in ps.dropFirst() { p.addLine(to: pt(q.x, q.y)) }; p.closeSubpath()
        }
        return p
    }
}

/// Decodes (and caches) the data-URL images stored in elements.
final class ImageCache {
    private var cache: [Int: (String, NSImage)] = [:]
    func image(_ e: PEl) -> NSImage? {
        if let c = cache[e.id], c.0 == e.src { return c.1 }
        guard let comma = e.src.firstIndex(of: ","), let d = Data(base64Encoded: String(e.src[e.src.index(after: comma)...])), let img = NSImage(data: d) else { return nil }
        cache[e.id] = (e.src, img); return img
    }
}

protocol CanvasHost: ObservableObject {
    var els: [PEl] { get set }
    var sel: Int? { get set }
    var multi: Set<Int> { get set }          // other selected elements (besides `sel`)
    var editing: Int? { get set }
    var bgColor: String { get }
    var page: (w: Double, h: Double) { get }
    var images: ImageCache { get }
    var defaultTextColor: String { get }
    var defaultFont: String { get }
    var defaultFill: String { get }
    var defaultStroke: String { get }
    var overlayContent: AnyView { get }
    func resolveColor(_ c: String) -> Color
    func resolveFont(_ f: String) -> String
}

extension CanvasHost {
    var defaultTextColor: String { "#111111" }
    var defaultFont: String { "Helvetica Neue" }
    var defaultFill: String { "#3b6cf6" }
    var defaultStroke: String { "#111111" }
    var overlayContent: AnyView { AnyView(EmptyView()) }
    func resolveColor(_ c: String) -> Color { c.isEmpty ? .clear : Color(hex: c) }
    func resolveFont(_ f: String) -> String { f }
    func image(_ e: PEl) -> NSImage? { images.image(e) }

    var index: Int? { els.firstIndex { $0.id == sel } }
    var selected: PEl? { index.map { els[$0] } }
    var selection: Set<Int> { var s = multi; if let i = sel { s.insert(i) }; return s }
    var selectedEls: [PEl] { let s = selection; return els.filter { s.contains($0.id) } }
    func nextId() -> Int { (els.map(\.id).max() ?? 0) + 1 }
    func add(_ e: PEl) { els.append(e); sel = e.id; multi = []; editing = nil }

    // MARK: selection
    /// Selects an element (and the rest of its group). `extend` adds or removes it from the current selection.
    func select(_ id: Int, extend: Bool = false) {
        guard let e = els.first(where: { $0.id == id }) else { return }
        let members = e.group != 0 ? Set(els.filter { $0.group == e.group }.map(\.id)) : [id]
        if extend {
            var s = selection
            if members.isSubset(of: s) { s.subtract(members) } else { s.formUnion(members) }
            sel = s.contains(id) ? id : s.first; multi = s.subtracting([sel ?? -1])
        } else { sel = id; multi = members.subtracting([id]) }
        if editing != id { editing = nil }
    }
    func selectAll() { let ids = els.filter { !$0.hidden && !$0.locked }.map(\.id); sel = ids.last; multi = Set(ids.dropLast()); editing = nil }
    func clearSelection() { sel = nil; multi = []; editing = nil }
    func select(in r: CGRect, extend: Bool) {
        let hit = Set(els.filter { !$0.hidden && !$0.locked && r.intersects($0.frame) }.map(\.id))
        let s = extend ? selection.union(hit) : hit
        sel = s.max(); multi = s.subtracting([sel ?? -1])
    }

    // MARK: adding
    func addDefault(_ type: String) {
        let o = 80 + Double(els.count % 10) * 14; var e = PEl(id: nextId(), type: type, x: o, y: o, w: 300, h: 200)
        switch type {
        case "text": e.w = 400; e.h = 80; e.text = "New text"; e.size = 36; e.color = defaultTextColor; e.font = defaultFont
        case "rect": e.fill = defaultFill
        case "ellipse": e.w = 240; e.h = 240; e.fill = defaultFill
        default: e.w = 400; e.h = 6; e.stroke = defaultStroke; e.sw = 6
        }
        add(e)
    }
    func addTable(rows: Int = 4, cols: Int = 3) {
        var e = PEl(id: nextId(), type: "table", x: 80, y: 120, w: min(page.w - 160, Double(cols) * 170 + 100), h: Double(rows) * 48)
        e.text = (0..<rows).map { r in (0..<cols).map { c in r == 0 ? (c == 0 ? "Item" : "Q\(c)") : (c == 0 ? "Row \(r)" : String((r * 37 + c * 53) % 90 + 10)) }.joined(separator: "\t") }.joined(separator: "\n")
        e.size = 18; e.font = defaultFont; e.fill = defaultFill; e.color = defaultTextColor; e.bullets = true; e.bold = true; add(e)
    }
    func addChartElement(_ type: String) {
        var e = PEl(id: nextId(), type: "chart", x: 80, y: 100, w: min(page.w - 160, 640), h: min(page.h - 160, 340))
        e.text = "Quarter\tNorth\tSouth\nQ1\t42\t31\nQ2\t55\t38\nQ3\t61\t47\nQ4\t70\t52"
        e.kind = type; e.bullets = true; e.color = defaultTextColor; e.src = "theme"; add(e)
    }
    func addShape(_ kind: String) {
        let o = 90 + Double(els.count % 10) * 14; var e = PEl(id: nextId(), type: "shape", x: o, y: o, w: kind == "arrow" || kind == "chevron" ? 280 : 220, h: kind == "arrow" || kind == "chevron" ? 140 : 220)
        e.kind = kind; e.fill = defaultFill; add(e)
    }
    func addImage() {
        let p = NSOpenPanel(); p.allowedContentTypes = [.image]
        guard p.runModal() == .OK, let u = p.url, let data = try? Data(contentsOf: u), let img = NSImage(data: data) else { return }
        let mime = u.pathExtension.lowercased() == "png" ? "image/png" : "image/jpeg"
        let k = min(1, page.w * 0.5 / max(img.size.width, 1)); var e = PEl(id: nextId(), type: "image", x: 60, y: 60, w: (img.size.width * k).rounded(), h: (img.size.height * k).rounded())
        e.src = "data:\(mime);base64," + data.base64EncodedString(); add(e)
    }
    /// Drops a photo, icon or background from the Media panel onto the page (backgrounds fill it, behind everything).
    func addMedia(_ p: MediaPick) {
        let (pw, ph) = page
        var e = PEl(id: nextId(), type: "image", x: 0, y: 0, w: pw, h: ph); e.src = p.dataURL
        if p.isBackground { els.insert(e, at: 0); sel = e.id; multi = []; editing = nil; return }
        if p.symbol != nil { e.fit = true }
        let maxW = p.symbol != nil ? pw * 0.18 : pw * 0.55, k = min(maxW / max(p.size.width, 1), ph * 0.6 / max(p.size.height, 1))
        e.w = (p.size.width * k).rounded(); e.h = (p.size.height * k).rounded(); e.x = ((pw - e.w) / 2).rounded(); e.y = ((ph - e.h) / 2).rounded()
        add(e)
        if let c = p.credit {
            var t = PEl(id: nextId(), type: "text", x: e.x, y: e.y + e.h + 6, w: max(e.w, 300), h: 40); t.text = c; t.size = 13; t.color = "muted"; t.font = defaultFont
            if t.color == "muted" && !(self is SlidesModel) { t.color = "#6e6e73" }
            add(t); sel = e.id
        }
    }

    // MARK: acting on the selection
    func duplicate() {
        let src = selectedEls; guard !src.isEmpty else { return }
        var next = nextId(), groups: [Int: Int] = [:], newIds: [Int] = []
        let base = (els.map(\.group).max() ?? 0) + 1
        for var e in src {
            e.id = next; next += 1; e.x += 20; e.y += 20
            if e.group != 0 { if groups[e.group] == nil { groups[e.group] = base + groups.count }; e.group = groups[e.group]! }
            els.append(e); newIds.append(e.id)
        }
        sel = newIds.last; multi = Set(newIds.dropLast()); editing = nil
    }
    func delete() { let s = selection; guard !s.isEmpty else { return }; els.removeAll { s.contains($0.id) }; clearSelection() }
    func front() { let s = selection; els = els.filter { !s.contains($0.id) } + els.filter { s.contains($0.id) } }
    func back() { let s = selection; els = els.filter { s.contains($0.id) } + els.filter { !s.contains($0.id) } }
    func forward() { guard let i = index, i < els.count - 1 else { return }; els.swapAt(i, i + 1) }
    func backward() { guard let i = index, i > 0 else { return }; els.swapAt(i, i - 1) }
    func nudge(_ dx: Double, _ dy: Double) { let s = selection; for i in els.indices where s.contains(els[i].id) && !els[i].locked { els[i].x += dx; els[i].y += dy } }
    func update(_ f: (inout PEl) -> Void) { let s = selection; for i in els.indices where s.contains(els[i].id) { f(&els[i]) } }
    func groupSelection() { guard selection.count > 1 else { return }; let g = (els.map(\.group).max() ?? 0) + 1; update { $0.group = g } }
    func ungroupSelection() { update { $0.group = 0 } }
    var selectionIsGroup: Bool { let g = Set(selectedEls.map(\.group)); return g.count == 1 && g.first != 0 && selection.count > 1 }
    /// One element aligns to the page; several align to each other.
    func align(_ how: String) {
        let s = selectedEls; guard !s.isEmpty else { return }
        let r: CGRect = s.count == 1 ? CGRect(x: 0, y: 0, width: page.w, height: page.h) : s.map(\.frame).reduce(s[0].frame) { $0.union($1) }
        update { e in
            switch how {
            case "left": e.x = r.minX; case "right": e.x = r.maxX - e.w; case "centre": e.x = (r.midX - e.w / 2).rounded()
            case "top": e.y = r.minY; case "bottom": e.y = r.maxY - e.h; default: e.y = (r.midY - e.h / 2).rounded()
            }
        }
    }
    func distribute(horizontal: Bool) {
        let s = selectedEls.sorted { horizontal ? $0.x < $1.x : $0.y < $1.y }; guard s.count > 2 else { return }
        let span = horizontal ? s.last!.x + s.last!.w - s[0].x : s.last!.y + s.last!.h - s[0].y
        let gap = (span - s.map { horizontal ? $0.w : $0.h }.reduce(0, +)) / Double(s.count - 1)
        var pos = horizontal ? s[0].x : s[0].y
        for e in s { if let i = els.firstIndex(where: { $0.id == e.id }) { if horizontal { els[i].x = pos.rounded() } else { els[i].y = pos.rounded() }; pos += (horizontal ? e.w : e.h) + gap } }
    }
}

// MARK: - The page (shared by the editing canvas, thumbnails, presenter and exports)

struct CanvasPage<M: CanvasHost>: View {
    @ObservedObject var m: M
    var interactive: Bool
    var zoom: Double = 1
    var build: StageBuild? = nil              // set by the presenter: which elements are still waiting to build in
    @State private var dragStart: [Int: (Double, Double)] = [:]
    @State private var sizeStart: [Int: (Double, Double)] = [:]
    @State private var guides: [(vertical: Bool, pos: Double)] = []
    @State private var marquee: CGRect?

    var body: some View {
        let (w, h) = m.page
        ZStack(alignment: .topLeading) {
            m.resolveColor(m.bgColor)
                .gesture(interactive ? DragGesture(minimumDistance: 4).onChanged { v in
                    let r = CGRect(x: min(v.startLocation.x, v.location.x), y: min(v.startLocation.y, v.location.y), width: abs(v.location.x - v.startLocation.x), height: abs(v.location.y - v.startLocation.y))
                    marquee = r; m.select(in: r, extend: NSEvent.modifierFlags.contains(.shift))
                }.onEnded { _ in marquee = nil } : nil)
            ForEach(m.els.filter { !$0.hidden }) { e in element(e) }
            m.overlayContent
            if interactive {
                ForEach(Array(guides.enumerated()), id: \.offset) { _, g in
                    Rectangle().fill(Color(red: 1, green: 0.2, blue: 0.6)).frame(width: g.vertical ? 1 / max(zoom, 0.2) : w, height: g.vertical ? h : 1 / max(zoom, 0.2))
                        .offset(x: g.vertical ? g.pos : 0, y: g.vertical ? 0 : g.pos).allowsHitTesting(false)
                }
                if let r = marquee { Rectangle().fill(Color.accentColor.opacity(0.12)).overlay(Rectangle().stroke(Color.accentColor, lineWidth: 1 / max(zoom, 0.2))).frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY).allowsHitTesting(false) }
            }
        }
        .frame(width: w, height: h, alignment: .topLeading)
        .clipped()
        .contentShape(Rectangle())
        .onTapGesture { if interactive { m.clearSelection() } }
    }

    /// Snaps a moving box to the page and to other elements; returns the adjustment and the guides to show.
    func snap(_ r: CGRect, ignoring: Set<Int>) -> (dx: Double, dy: Double, guides: [(Bool, Double)]) {
        let tol = 6 / max(zoom, 0.2), (pw, ph) = m.page
        var xs: [Double] = [0, pw / 2, pw], ys: [Double] = [0, ph / 2, ph]
        for o in m.els where !ignoring.contains(o.id) && !o.hidden { xs += [o.x, o.x + o.w / 2, o.x + o.w]; ys += [o.y, o.y + o.frame.height / 2, o.y + o.frame.height] }
        var bx: (Double, Double)?, by: (Double, Double)?
        for t in xs { for v in [r.minX, r.midX, r.maxX] { let d = t - v; if abs(d) < tol && abs(d) < abs(bx?.0 ?? .infinity) { bx = (d, t) } } }
        for t in ys { for v in [r.minY, r.midY, r.maxY] { let d = t - v; if abs(d) < tol && abs(d) < abs(by?.0 ?? .infinity) { by = (d, t) } } }
        var g: [(Bool, Double)] = []; if let b = bx { g.append((true, b.1)) }; if let b = by { g.append((false, b.1)) }
        return (bx?.0 ?? 0, by?.0 ?? 0, g)
    }
    func moved(_ dx: Double, _ dy: Double) -> CGRect? {
        let boxes = m.selectedEls.map { o -> CGRect in let s = dragStart[o.id] ?? (o.x, o.y); return CGRect(x: s.0 + dx, y: s.1 + dy, width: o.w, height: o.frame.height) }
        guard let first = boxes.first else { return nil }
        return boxes.dropFirst().reduce(first) { $0.union($1) }
    }

    @ViewBuilder func element(_ e: PEl) -> some View {
        let inSel = interactive && m.selection.contains(e.id), primary = interactive && m.sel == e.id && m.selection.count == 1, z = max(zoom, 0.3)
        content(e)
            .frame(width: e.w, height: e.type == "line" ? max(e.sw, 1) : e.h, alignment: .topLeading)
            .opacity(e.op)
            .shadow(color: e.shadow ? .black.opacity(0.35) : .clear, radius: e.shadow ? 14 : 0, y: e.shadow ? 6 : 0)
            .overlay(alignment: .bottomTrailing) {
                if primary && m.editing != e.id && !e.locked {
                    Circle().fill(Color.accentColor).overlay(Circle().stroke(.white, lineWidth: 2)).frame(width: 14 / z, height: 14 / z).offset(x: 7 / z, y: 7 / z)
                        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("canvasOuter")).onChanged { v in
                            if sizeStart[e.id] == nil { sizeStart[e.id] = (e.w, e.h) }
                            let s = sizeStart[e.id]!
                            if let i = m.els.firstIndex(where: { $0.id == e.id }) {
                                let nw = max(10, (s.0 + v.translation.width / zoom).rounded())
                                var nh = max(10, (s.1 + v.translation.height / zoom).rounded())
                                if NSEvent.modifierFlags.contains(.shift), s.0 > 0 { nh = (nw * s.1 / s.0).rounded() }        // Shift keeps proportions
                                m.els[i].w = nw; if e.type != "line" { m.els[i].h = nh }
                            }
                        }.onEnded { _ in sizeStart[e.id] = nil })
                }
            }
            .overlay { if inSel { Rectangle().stroke(e.locked ? Color.orange : Color.accentColor, style: StrokeStyle(lineWidth: (m.editing == e.id ? 1 : 2) / max(zoom, 0.2), dash: m.selection.count > 1 ? [5 / z, 3 / z] : [])).padding(-1).allowsHitTesting(false) } }
            .rotationEffect(.degrees(e.rot))
            .modifier(Entrance(e: e, effect: build == nil ? "" : e.anim, on: !(build?.hidden.contains(e.id) ?? false), page: m.page))
            .animation(entranceAnimation(e), value: build?.hidden.contains(e.id) ?? false)
            .offset(x: e.x, y: e.y)
            .onTapGesture(count: 2) { if interactive { m.select(e.id); if e.type == "text" && !e.locked { m.editing = e.id } } }
            .onTapGesture { if interactive { m.select(e.id, extend: NSEvent.modifierFlags.contains(.shift)) } }
            .gesture(interactive && m.editing != e.id && !e.locked ? DragGesture(minimumDistance: 3, coordinateSpace: .named("canvasOuter")).onChanged { v in
                if dragStart.isEmpty {
                    if !m.selection.contains(e.id) { m.select(e.id, extend: NSEvent.modifierFlags.contains(.shift)) }
                    for o in m.selectedEls where !o.locked { dragStart[o.id] = (o.x, o.y) }
                }
                var dx = (v.translation.width / zoom).rounded(), dy = (v.translation.height / zoom).rounded()
                if !NSEvent.modifierFlags.contains(.command), let r = moved(dx, dy) {                     // ⌘ while dragging turns snapping off
                    let sn = snap(r, ignoring: m.selection); dx += sn.dx; dy += sn.dy; guides = sn.guides.map { ($0.0, $0.1) }
                } else { guides = [] }
                for i in m.els.indices { if let s = dragStart[m.els[i].id] { m.els[i].x = s.0 + dx; m.els[i].y = s.1 + dy } }
            }.onEnded { _ in dragStart = [:]; guides = [] } : nil)
    }

    func entranceAnimation(_ e: PEl) -> Animation? {
        guard let b = build, !e.anim.isEmpty else { return nil }
        if b.hidden.contains(e.id) { return .easeIn(duration: 0.15) }
        let t = b.timing[e.id] ?? (0, e.adur)
        return (e.anim == "pop" ? Animation.spring(response: max(t.dur, 0.2), dampingFraction: 0.55) : .easeOut(duration: t.dur)).delay(t.delay)
    }

    func displayText(_ e: PEl) -> String {
        let text = DocLinks.plain(e.text)
        guard e.bullets else { return text }
        return text.components(separatedBy: "\n").map { $0.isEmpty ? $0 : "•  " + $0 }.joined(separator: "\n")
    }
    func alignment(_ e: PEl) -> Alignment {
        let v = e.valign == "middle" ? "" : (e.valign == "bottom" ? "bottom" : "top")
        switch (e.align, v) {
        case ("center", "top"): return .top; case ("right", "top"): return .topTrailing; case (_, "top"): return .topLeading
        case ("center", "bottom"): return .bottom; case ("right", "bottom"): return .bottomTrailing; case (_, "bottom"): return .bottomLeading
        case ("center", _): return .center; case ("right", _): return .trailing; default: return .leading
        }
    }
    func paint(_ e: PEl) -> AnyShapeStyle {
        guard !e.fill2.isEmpty else { return AnyShapeStyle(m.resolveColor(e.fill)) }
        let a = (e.gang - 90) * .pi / 180, dx = cos(a) / 2, dy = sin(a) / 2
        return AnyShapeStyle(LinearGradient(colors: [m.resolveColor(e.fill), m.resolveColor(e.fill2)], startPoint: UnitPoint(x: 0.5 - dx, y: 0.5 - dy), endPoint: UnitPoint(x: 0.5 + dx, y: 0.5 + dy)))
    }

    @ViewBuilder func content(_ e: PEl) -> some View {
        switch e.type {
        case "text":
            let font = Font.custom(m.resolveFont(e.font), size: e.size).weight(e.bold ? .bold : .regular)
            if interactive && m.editing == e.id {
                InlineEditor(text: Binding(get: { m.els.first { $0.id == e.id }?.text ?? "" }, set: { v in if let i = m.els.firstIndex(where: { $0.id == e.id }) { m.els[i].text = v } }),
                             font: font, color: m.resolveColor(e.color), align: e.align == "center" ? .center : e.align == "right" ? .trailing : .leading, onDone: { m.editing = nil })
                    .frame(width: e.w, height: e.h, alignment: alignment(e)).background(e.fill.isEmpty ? Color.clear : m.resolveColor(e.fill))
            } else {
                Text(displayText(e)).font(font).italic(e.italic).kerning(e.ks).lineSpacing(e.ls)
                    .foregroundStyle(m.resolveColor(e.color)).fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(e.align == "center" ? .center : e.align == "right" ? .trailing : .leading)
                    .frame(width: e.w, height: e.h, alignment: alignment(e))
                    .background(e.fill.isEmpty ? AnyShapeStyle(Color.clear) : paint(e)).clipped()
            }
        case "rect":
            RoundedRectangle(cornerRadius: e.rad).fill(paint(e))
                .overlay { if e.sw > 0 && !e.stroke.isEmpty { RoundedRectangle(cornerRadius: e.rad).strokeBorder(m.resolveColor(e.stroke), lineWidth: e.sw) } }
        case "ellipse":
            Ellipse().fill(paint(e))
                .overlay { if e.sw > 0 && !e.stroke.isEmpty { Ellipse().strokeBorder(m.resolveColor(e.stroke), lineWidth: e.sw) } }
        case "shape":
            KindShape(kind: e.kind).fill(paint(e))
                .overlay { if e.sw > 0 && !e.stroke.isEmpty { KindShape(kind: e.kind).stroke(m.resolveColor(e.stroke), lineWidth: e.sw) } }
        case "line":
            Rectangle().fill(m.resolveColor(e.stroke.isEmpty ? "#000000" : e.stroke))
        case "chart": SlideChart(e: e, resolve: m.resolveColor, resolveFont: m.resolveFont)
        case "table": SlideTable(e: e, resolve: m.resolveColor, resolveFont: m.resolveFont)
        default:
            if let img = m.image(e) {
                if e.fit { Image(nsImage: img).resizable().scaledToFit().frame(width: e.w, height: e.h) }
                else {
                    let iw = max(img.size.width, 1), ih = max(img.size.height, 1), k = max(e.w / iw, e.h / ih) * max(e.iz, 1), dw = iw * k, dh = ih * k
                    Image(nsImage: img).resizable().frame(width: dw, height: dh).offset(x: -(dw - e.w) * e.fx, y: -(dh - e.h) * e.fy)
                        .frame(width: e.w, height: e.h, alignment: .topLeading).clipShape(.rect(cornerRadius: e.rad))
                }
            }
            else { ZStack { Color.gray.opacity(0.25); Image(systemName: "photo").font(.system(size: 40)).foregroundStyle(.gray) } }
        }
    }
}

/// Typing directly on the canvas (double-click a text box).
struct InlineEditor: View {
    @Binding var text: String
    let font: Font, color: Color, align: TextAlignment
    var onDone: () -> Void
    @FocusState private var focus: Bool
    var body: some View {
        TextEditor(text: $text).font(font).foregroundStyle(color).multilineTextAlignment(align)
            .scrollContentBackground(.hidden).scrollDisabled(true).focused($focus)
            .padding(.horizontal, -5).padding(.vertical, -8)
            .onAppear { focus = true }
            .onKeyPress(.escape) { onDone(); return .handled }
    }
}

// MARK: - The scrollable, zoomable surface with keyboard shortcuts

struct CanvasSurface<M: CanvasHost>: View {
    @ObservedObject var m: M
    var zoom: Double = 0                  // 0 = fit to the available space
    var margin: CGFloat = 30
    @FocusState private var focus: Bool
    var body: some View {
        GeometryReader { g in
            let (w, h) = m.page
            let z = zoom > 0 ? zoom : max(0.1, min((g.size.width - margin * 2) / w, (g.size.height - margin * 2) / h))
            ScrollView([.horizontal, .vertical]) {
                CanvasPage(m: m, interactive: true, zoom: z)
                    .scaleEffect(z, anchor: .topLeading)
                    .frame(width: w * z, height: h * z, alignment: .topLeading)
                    .shadow(color: .black.opacity(0.3), radius: 20, y: 8)
                    .padding(margin)
                    .frame(minWidth: g.size.width, minHeight: g.size.height)
            }
            .coordinateSpace(name: "canvasOuter")
            .focusable().focused($focus).focusEffectDisabled()
            .onKeyPress(phases: [.down, .repeat]) { p in
                if m.editing != nil { return .ignored }
                let cmd = p.modifiers.contains(.command), shift = p.modifiers.contains(.shift)
                let s: Double = shift ? 10 : 1
                if cmd {
                    switch p.characters.lowercased() {
                    case "a": m.selectAll(); return .handled
                    case "d": m.duplicate(); return .handled
                    case "g": if shift { m.ungroupSelection() } else { m.groupSelection() }; return .handled
                    case "]", "}": if shift { m.front() } else { m.forward() }; return .handled
                    case "[", "{": if shift { m.back() } else { m.backward() }; return .handled
                    default: return .ignored
                    }
                }
                switch p.key {
                case .leftArrow: m.nudge(-s, 0); case .rightArrow: m.nudge(s, 0); case .upArrow: m.nudge(0, -s); case .downArrow: m.nudge(0, s)
                case .delete, .deleteForward: m.delete()
                case .escape: m.clearSelection()
                case .return: if m.selected?.type == "text" { m.editing = m.sel } else { return .ignored }
                default: return .ignored
                }
                return .handled
            }
            .onAppear { focus = true }
            .onChange(of: m.sel) { _, s in if s == nil { focus = true } }
        }
    }
}

// MARK: - The inspector for the selection

struct ElementInspector<M: CanvasHost, Top: View>: View {
    @ObservedObject var m: M
    var themeFonts = false                // Slides: offer "theme" fonts
    @ViewBuilder var top: () -> Top
    @FocusState private var textFocus: Bool
    @State private var layersOpen = true

    func bind<T>(_ kp: WritableKeyPath<PEl, T>, _ fallback: T) -> Binding<T> {
        Binding(get: { m.selected?[keyPath: kp] ?? fallback }, set: { v in m.update { $0[keyPath: kp] = v } })
    }
    func colorBind(_ kp: WritableKeyPath<PEl, String>) -> Binding<Color> {
        Binding(get: { m.resolveColor(m.selected?[keyPath: kp] ?? "#000000") }, set: { c in m.update { $0[keyPath: kp] = c.hexString } })
    }
    func numField(_ label: String, _ kp: WritableKeyPath<PEl, Double>, lw: CGFloat = 64) -> some View {
        HStack(spacing: 6) { Text(label).frame(width: lw, alignment: .leading); TextField("", value: bind(kp, 0), format: .number.precision(.fractionLength(0))).textFieldStyle(.roundedBorder).frame(width: 62) }
    }
    func slider(_ label: String, _ kp: WritableKeyPath<PEl, Double>, _ range: ClosedRange<Double>, _ fallback: Double, step: Double = 1, fmt: @escaping (Double) -> String = { String(Int($0)) }) -> some View {
        HStack(spacing: 6) { Text(label).frame(width: 60, alignment: .leading); Slider(value: bind(kp, fallback), in: range, step: step); Text(fmt(m.selected?[keyPath: kp] ?? fallback)).font(.fo(.caption)).monospacedDigit().frame(width: 38, alignment: .trailing) }
    }
    func group<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.fo(.caption).weight(.semibold)).foregroundStyle(.secondary)
            content()
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading).glassEffect(.regular, in: .rect(cornerRadius: 16))
    }
    func clear(_ kp: WritableKeyPath<PEl, String>) { m.update { $0[keyPath: kp] = "" } }
    var fontLabel: Binding<String> {
        Binding(get: { let f = m.selected?.font ?? ""; return f.hasPrefix("@") ? "" : f }, set: { v in m.update { $0.font = v } })
    }
    var textBinding: Binding<String> { Binding(get: { m.selected?.text ?? "" }, set: { v in if let i = m.index { m.els[i].text = v } }) }
    var alignButtons: some View {
        HStack(spacing: 4) {
            ForEach([("left", "align.horizontal.left"), ("centre", "align.horizontal.center"), ("right", "align.horizontal.right"), ("top", "align.vertical.top"), ("middle", "align.vertical.center"), ("bottom", "align.vertical.bottom")], id: \.0) { k, i in
                Button { m.align(k) } label: { Image(systemName: i) }.help(m.selection.count > 1 ? "Align to each other" : "Align to the page")
            }
        }.buttonStyle(.glass)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                top()
                if m.selection.count > 1 { multiPanel }
                else if let e = m.selected { singlePanel(e) }
                else { Text("Select an element to edit it. Double-click text to type on the canvas. Drag across empty space to select several.").foregroundStyle(.secondary).font(.fo(.callout)) }
                layers
            }
            .padding(14).frame(width: 260)
        }
        .frame(width: 260)
        .background(.ultraThinMaterial)
    }

    var multiPanel: some View {
        group("\(m.selection.count) selected") {
            alignButtons
            HStack { Button { m.distribute(horizontal: true) } label: { Label("Spread across", systemImage: "distribute.horizontal.center") }; Button { m.distribute(horizontal: false) } label: { Label("Spread down", systemImage: "distribute.vertical.center") } }
                .buttonStyle(.glass).font(.fo(.caption)).disabled(m.selection.count < 3)
            HStack {
                if m.selectionIsGroup { Button("Ungroup") { m.ungroupSelection() } } else { Button("Group") { m.groupSelection() } }
                Button("Duplicate") { m.duplicate() }; Button("Delete", role: .destructive) { m.delete() }
            }.buttonStyle(.glass)
            slider("Opacity", \.op, 0.05...1, 1, step: 0.05) { "\(Int($0 * 100))%" }
            Text("Shift-click to add or remove. ⌘G groups, ⇧⌘G ungroups.").font(.fo(.caption)).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder func singlePanel(_ e: PEl) -> some View {
        group(e.type == "shape" ? CanvasShapes.name(e.kind) : e.type == "image" && e.fit ? "Icon" : e.type.capitalized) {
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                GridRow { numField("X", \.x, lw: 16); numField("Y", \.y, lw: 16) }
                GridRow { numField("W", \.w, lw: 16); if e.type != "line" { numField("H", \.h, lw: 16) } }
            }
            alignButtons
        }
        if e.type == "text" { textPanel }
        if e.type == "chart" || e.type == "table" { dataPanel(e) }
        if ["rect", "ellipse", "shape"].contains(e.type) { stylePanel(e) }
        if e.type == "image" && !e.fit {
            group("Crop") {
                slider("Zoom", \.iz, 1...4, 1, step: 0.05) { String(format: "%.1f×", $0) }
                slider("Across", \.fx, 0...1, 0.5, step: 0.01) { "\(Int($0 * 100))%" }
                slider("Down", \.fy, 0...1, 0.5, step: 0.01) { "\(Int($0 * 100))%" }
                numField("Corners", \.rad)
                Button("Reset crop") { m.update { $0.iz = 1; $0.fx = 0.5; $0.fy = 0.5 } }.buttonStyle(.glass)
            }
        }
        if e.type == "line" { group("Style") { ColorPicker("Colour", selection: colorBind(\.stroke)); numField("Thickness", \.sw) } }
        group("Effects") {
            slider("Rotate", \.rot, -180...180, 0, step: 1) { "\(Int($0))°" }
            slider("Opacity", \.op, 0.05...1, 1, step: 0.05) { "\(Int($0 * 100))%" }
            Toggle("Drop shadow", isOn: bind(\.shadow, false))
        }
        group("Arrange") {
            HStack {
                Button { m.front() } label: { Image(systemName: "square.3.layers.3d.top.filled") }.help("Bring to front (⇧⌘])")
                Button { m.forward() } label: { Image(systemName: "square.2.layers.3d.top.filled") }.help("Bring forward (⌘])")
                Button { m.backward() } label: { Image(systemName: "square.2.layers.3d.bottom.filled") }.help("Send backward (⌘[)")
                Button { m.back() } label: { Image(systemName: "square.3.layers.3d.bottom.filled") }.help("Send to back (⇧⌘[)")
            }.buttonStyle(.glass)
            HStack { Button("Duplicate") { m.duplicate() }; Button("Delete", role: .destructive) { m.delete() } }.buttonStyle(.glass)
        }
    }

    /// Table and chart data: a small spreadsheet you can type into or paste from Sheets (tab- or comma-separated).
    func dataPanel(_ e: PEl) -> some View {
        group(e.type == "chart" ? "Chart data" : "Table data") {
            TextEditor(text: bind(\.text, "")).font(.system(size: 12, design: .monospaced)).frame(height: 120).scrollContentBackground(.hidden).padding(6).foregroundStyle(.black).background(.white.opacity(0.85), in: .rect(cornerRadius: 8))
            Text("One row per line, columns separated by tabs or commas. Paste cells straight from Sheets.").font(.fo(.caption)).foregroundStyle(.secondary)
            Button { if let s = NSPasteboard.general.string(forType: .string) { m.update { $0.text = s } } } label: { Label("Paste from clipboard", systemImage: "doc.on.clipboard").frame(maxWidth: .infinity) }.buttonStyle(.glass)
            if e.type == "chart" {
                Picker("Type", selection: bind(\.kind, "bar")) { ForEach(ChartKit.types, id: \.id) { Text($0.name).tag($0.id) } }
                Picker("Colours", selection: Binding(get: { m.selected?.src.isEmpty == false ? m.selected!.src : "theme" }, set: { v in m.update { $0.src = v } })) { Text("Theme").tag("theme"); ForEach(ChartKit.palettes, id: \.id) { Text($0.name).tag($0.id) } }
                HStack { Toggle("Legend", isOn: bind(\.bullets, true)); Toggle("Labels", isOn: bind(\.bold, false)) }.toggleStyle(.button)
                HStack { ColorPicker("Text", selection: colorBind(\.color)); if themeFonts { Button("Theme") { m.update { $0.color = "fg" } }.buttonStyle(.glass).font(.fo(.caption)) } }
            } else {
                numField("Size", \.size)
                HStack { ColorPicker("Header", selection: colorBind(\.fill)); if themeFonts { Button("Theme") { m.update { $0.fill = "accent" } }.buttonStyle(.glass).font(.fo(.caption)) } }
                HStack { ColorPicker("Text", selection: colorBind(\.color)); if themeFonts { Button("Theme") { m.update { $0.color = "fg" } }.buttonStyle(.glass).font(.fo(.caption)) } }
                HStack { Toggle("Striped", isOn: bind(\.bullets, true)); Toggle("Bold header", isOn: bind(\.bold, true)) }.toggleStyle(.button)
            }
        }
    }

    var textPanel: some View {
        group("Text") {
            TextEditor(text: textBinding).focused($textFocus).frame(height: 90).scrollContentBackground(.hidden).padding(6).foregroundStyle(.black).background(.white.opacity(0.85), in: .rect(cornerRadius: 8))
                .docMentions(textBinding)
            MentionStrip(text: m.selected?.text ?? "")
            Text("Type @ to link another document").font(.fo(.caption)).foregroundStyle(.secondary)
            HStack { Text("Font").frame(width: 40, alignment: .leading); FontPickerButton(selection: fontLabel, allowDefault: themeFonts, width: 120) }
            if themeFonts {
                HStack { Button("Theme body") { m.update { $0.font = "@body" } }; Button("Theme heading") { m.update { $0.font = "@heading" } } }.buttonStyle(.glass).font(.fo(.caption))
            }
            numField("Size", \.size)
            slider("Line gap", \.ls, 0...40, 0)
            slider("Spacing", \.ks, -2...12, 0, step: 0.5) { String(format: "%.1f", $0) }
            HStack { ColorPicker("Colour", selection: colorBind(\.color)); if themeFonts { Button("Theme") { m.update { $0.color = "fg" } }.buttonStyle(.glass).font(.fo(.caption)) } }
            HStack { ColorPicker("Fill", selection: colorBind(\.fill)); Button("None") { clear(\.fill) }.buttonStyle(.glass) }
            Picker("Align", selection: bind(\.align, "left")) { Image(systemName: "text.alignleft").tag("left"); Image(systemName: "text.aligncenter").tag("center"); Image(systemName: "text.alignright").tag("right") }.pickerStyle(.segmented)
            Picker("Vertical", selection: bind(\.valign, "top")) { Image(systemName: "align.vertical.top").tag("top"); Image(systemName: "align.vertical.center").tag("middle"); Image(systemName: "align.vertical.bottom").tag("bottom") }.pickerStyle(.segmented)
            HStack { Toggle("Bold", isOn: bind(\.bold, false)); Toggle("Italic", isOn: bind(\.italic, false)); Toggle("Bullets", isOn: bind(\.bullets, false)) }.toggleStyle(.button)
        }
    }

    func stylePanel(_ e: PEl) -> some View {
        group("Style") {
            if e.type == "shape" { Picker("Shape", selection: bind(\.kind, "triangle")) { ForEach(CanvasShapes.all, id: \.kind) { Text($0.name).tag($0.kind) } } }
            HStack { ColorPicker("Fill", selection: colorBind(\.fill)); Button("None") { clear(\.fill) }.buttonStyle(.glass) }
            Toggle("Gradient", isOn: Binding(get: { !(m.selected?.fill2.isEmpty ?? true) }, set: { on in m.update { $0.fill2 = on ? "#ffffff" : "" } }))
            if !e.fill2.isEmpty { ColorPicker("Gradient to", selection: colorBind(\.fill2)); slider("Angle", \.gang, 0...360, 90, step: 15) { "\(Int($0))°" } }
            ColorPicker("Border", selection: colorBind(\.stroke))
            numField("Border", \.sw)
            if e.type == "rect" { numField("Radius", \.rad) }
        }
    }

    var layers: some View {
        group("Layers") {
            DisclosureGroup(isExpanded: $layersOpen) {
                VStack(spacing: 2) {
                    ForEach(m.els.reversed()) { e in
                        HStack(spacing: 6) {
                            Image(systemName: e.symbol).frame(width: 16).foregroundStyle(.secondary)
                            Text(e.label).lineLimit(1).font(.fo(.callout)).foregroundStyle(e.hidden ? .secondary : .primary)
                            if e.group != 0 { Image(systemName: "link").font(.caption2).foregroundStyle(.secondary) }
                            Spacer(minLength: 4)
                            Button { if let i = m.els.firstIndex(where: { $0.id == e.id }) { m.els[i].locked.toggle() } } label: { Image(systemName: e.locked ? "lock.fill" : "lock.open").font(.caption) }.buttonStyle(.plain).foregroundStyle(e.locked ? .orange : .secondary).help(e.locked ? "Unlock" : "Lock in place")
                            Button { if let i = m.els.firstIndex(where: { $0.id == e.id }) { m.els[i].hidden.toggle() } } label: { Image(systemName: e.hidden ? "eye.slash" : "eye").font(.caption) }.buttonStyle(.plain).foregroundStyle(.secondary).help(e.hidden ? "Show" : "Hide")
                        }
                        .padding(.horizontal, 6).padding(.vertical, 4)
                        .background(m.selection.contains(e.id) ? Color.accentColor.opacity(0.2) : .clear, in: .rect(cornerRadius: 6)).contentShape(.rect)
                        .onTapGesture { m.select(e.id, extend: NSEvent.modifierFlags.contains(.shift)) }
                    }
                    if m.els.isEmpty { Text("Nothing on this page yet.").font(.fo(.caption)).foregroundStyle(.secondary) }
                }
            } label: { Text("\(m.els.count) item\(m.els.count == 1 ? "" : "s") · top first").font(.fo(.caption)).foregroundStyle(.secondary) }
        }
    }
}
