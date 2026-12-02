// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import AppKit
import Charts

// Sheets power tools: conditional formatting, pivot tables and a chart renderer shared with Slides.

// MARK: - Conditional formatting

struct CFRule: Equatable, Identifiable {
    var id: Int
    var range: String
    var kind: String
    var v1 = "", v2 = ""
    var fill = "", color = "", bold = false
    var c1 = "#f8696b", c2 = "#ffeb84", c3 = "#63be7b"          // colour scales (low · middle · high); data bars use c3
    init(id: Int, range: String, kind: String) { self.id = id; self.range = range; self.kind = kind }
    init?(json d: [String: Any]) {
        guard let id = (d["id"] as? NSNumber)?.intValue, let r = d["range"] as? String, let k = d["kind"] as? String else { return nil }
        self.init(id: id, range: r, kind: k)
        v1 = (d["v1"] as? String) ?? ""; v2 = (d["v2"] as? String) ?? ""; fill = (d["fill"] as? String) ?? ""; color = (d["color"] as? String) ?? ""; bold = (d["bold"] as? Bool) ?? false
        c1 = (d["c1"] as? String) ?? c1; c2 = (d["c2"] as? String) ?? c2; c3 = (d["c3"] as? String) ?? c3
    }
    var json: [String: Any] { ["id": id, "range": range, "kind": kind, "v1": v1, "v2": v2, "fill": fill, "color": color, "bold": bold, "c1": c1, "c2": c2, "c3": c3] }
}
struct CFResult: Equatable { var fill = "", color = "", bold = false, bar: Double?, barColor = "" }

enum CF {
    /// Rule types: id, name, how many values it takes (0, 1 or 2), and what kind of format it paints.
    static let kinds: [(id: String, name: String, values: Int, paint: String)] = [
        ("gt", "Greater than", 1, "format"), ("ge", "Greater than or equal to", 1, "format"), ("lt", "Less than", 1, "format"), ("le", "Less than or equal to", 1, "format"),
        ("eq", "Equal to", 1, "format"), ("ne", "Not equal to", 1, "format"), ("between", "Between", 2, "format"),
        ("text", "Text contains", 1, "format"), ("blank", "Is blank", 0, "format"), ("nonblank", "Is not blank", 0, "format"),
        ("dup", "Duplicate values", 0, "format"), ("unique", "Unique values", 0, "format"),
        ("top", "Top N", 1, "format"), ("bottom", "Bottom N", 1, "format"), ("above", "Above average", 0, "format"), ("below", "Below average", 0, "format"),
        ("scale2", "Two-colour scale", 0, "scale"), ("scale3", "Three-colour scale", 0, "scale"), ("bar", "Data bars", 0, "bar"),
    ]
    static func info(_ k: String) -> (id: String, name: String, values: Int, paint: String) { kinds.first { $0.id == k } ?? kinds[0] }

    static func rect(_ range: String) -> SelRect? {
        let p = range.uppercased().split(separator: ":").map(String.init)
        guard let a = parseAddress(p[0]), let b = parseAddress(p.last ?? p[0]) else { return nil }
        return SelRect(c0: min(a.c, b.c), r0: min(a.r, b.r), c1: max(a.c, b.c), r1: max(a.r, b.r))
    }
    private static func rgb(_ h: String) -> (Double, Double, Double) {
        let s = h.replacingOccurrences(of: "#", with: ""); let v = UInt32(s.prefix(6), radix: 16) ?? 0
        return (Double((v >> 16) & 255), Double((v >> 8) & 255), Double(v & 255))
    }
    static func mix(_ a: String, _ b: String, _ t: Double) -> String {
        let x = rgb(a), y = rgb(b), k = min(max(t, 0), 1)
        return String(format: "#%02x%02x%02x", Int((x.0 + (y.0 - x.0) * k).rounded()), Int((x.1 + (y.1 - x.1) * k).rounded()), Int((x.2 + (y.2 - x.2) * k).rounded()))
    }

    /// The format every cell gets from the rules (earlier rules win where two disagree).
    static func evaluate(_ rules: [CFRule], _ values: [String: CV]) -> [String: CFResult] {
        var out: [String: CFResult] = [:]
        for rule in rules {
            guard let r = rect(rule.range) else { continue }
            var cells: [(a: String, v: CV)] = []
            for row in r.r0...r.r1 { for c in r.c0...r.c1 { let a = cellAddress(c, row); cells.append((a, values[a] ?? .empty)) } }
            func num(_ v: CV) -> Double? { if case .num(let d) = v { return d }; if case .bool = v { return nil }; return nil }
            let nums = cells.compactMap { c in num(c.v).map { (c.a, $0) } }
            func paint(_ a: String) {
                var x = out[a] ?? CFResult()
                if x.fill.isEmpty { x.fill = rule.fill }; if x.color.isEmpty { x.color = rule.color }; if rule.bold { x.bold = true }
                out[a] = x
            }
            let v1 = Double(rule.v1.trimmingCharacters(in: .whitespaces)), v2 = Double(rule.v2.trimmingCharacters(in: .whitespaces))
            switch rule.kind {
            case "gt", "ge", "lt", "le":
                guard let t = v1 else { continue }
                for (a, d) in nums { if (rule.kind == "gt" && d > t) || (rule.kind == "ge" && d >= t) || (rule.kind == "lt" && d < t) || (rule.kind == "le" && d <= t) { paint(a) } }
            case "eq", "ne":
                for c in cells where c.v != .empty || rule.kind == "ne" {
                    let same: Bool
                    if let t = v1, let d = num(c.v) { same = d == t } else { same = c.v.text.compare(rule.v1, options: .caseInsensitive) == .orderedSame }
                    if same == (rule.kind == "eq") && !(c.v == .empty) { paint(c.a) }
                }
            case "between":
                guard let lo = v1, let hi = v2 else { continue }
                for (a, d) in nums where d >= min(lo, hi) && d <= max(lo, hi) { paint(a) }
            case "text":
                guard !rule.v1.isEmpty else { continue }
                for c in cells where c.v.text.range(of: rule.v1, options: .caseInsensitive) != nil { paint(c.a) }
            case "blank": for c in cells where c.v == .empty || c.v.text.trimmingCharacters(in: .whitespaces).isEmpty { paint(c.a) }
            case "nonblank": for c in cells where !(c.v == .empty) && !c.v.text.trimmingCharacters(in: .whitespaces).isEmpty { paint(c.a) }
            case "dup", "unique":
                var count: [String: Int] = [:]; for c in cells where !(c.v == .empty) { count[c.v.text.lowercased(), default: 0] += 1 }
                for c in cells where !(c.v == .empty) { let n = count[c.v.text.lowercased()] ?? 0; if (rule.kind == "dup" && n > 1) || (rule.kind == "unique" && n == 1) { paint(c.a) } }
            case "top", "bottom":
                let n = max(1, Int(v1 ?? 10)); let sorted = nums.map(\.1).sorted(by: rule.kind == "top" ? (>) : (<))
                guard !sorted.isEmpty else { continue }
                let cut = sorted[min(n, sorted.count) - 1]
                for (a, d) in nums where rule.kind == "top" ? d >= cut : d <= cut { paint(a) }
            case "above", "below":
                guard !nums.isEmpty else { continue }
                let avg = nums.map(\.1).reduce(0, +) / Double(nums.count)
                for (a, d) in nums where rule.kind == "above" ? d > avg : d < avg { paint(a) }
            case "scale2", "scale3":
                guard let lo = nums.map(\.1).min(), let hi = nums.map(\.1).max() else { continue }
                for (a, d) in nums {
                    let t = hi == lo ? 0.5 : (d - lo) / (hi - lo)
                    var x = out[a] ?? CFResult()
                    if x.fill.isEmpty { x.fill = rule.kind == "scale2" ? mix(rule.c1, rule.c3, t) : (t < 0.5 ? mix(rule.c1, rule.c2, t * 2) : mix(rule.c2, rule.c3, (t - 0.5) * 2)) }
                    out[a] = x
                }
            case "bar":
                guard let hi = nums.map(\.1).max() else { continue }
                let lo = min(0, nums.map(\.1).min() ?? 0)
                for (a, d) in nums { var x = out[a] ?? CFResult(); x.bar = hi == lo ? 1 : (d - lo) / (hi - lo); x.barColor = rule.c3; out[a] = x }
            default: break
            }
        }
        return out
    }

    // Excel export: <conditionalFormatting> blocks and the dxf (differential format) records they point at.
    static func xlsx(_ rules: [CFRule], dxfs: inout [String]) -> String {
        func argb(_ h: String) -> String { "FF" + h.replacingOccurrences(of: "#", with: "").uppercased() }
        func esc(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;") }
        func dxf(_ r: CFRule) -> Int {
            var x = "<dxf>"
            if r.bold || !r.color.isEmpty { x += "<font>\(r.bold ? "<b/>" : "")\(r.color.isEmpty ? "" : "<color rgb=\"\(argb(r.color))\"/>")</font>" }
            if !r.fill.isEmpty { x += "<fill><patternFill><bgColor rgb=\"\(argb(r.fill))\"/></patternFill></fill>" }
            x += "</dxf>"
            if let i = dxfs.firstIndex(of: x) { return i }; dxfs.append(x); return dxfs.count - 1
        }
        var out = "", pri = 1
        for r in rules {
            guard let sq = rect(r.range) else { continue }
            let first = cellAddress(sq.c0, sq.r0)
            var rule = ""
            func fmt(_ attrs: String, _ inner: String = "") -> String { "<cfRule \(attrs) priority=\"\(pri)\" dxfId=\"\(dxf(r))\">\(inner)</cfRule>" }
            switch r.kind {
            case "gt", "ge", "lt", "le", "eq", "ne":
                let op = ["gt": "greaterThan", "ge": "greaterThanOrEqual", "lt": "lessThan", "le": "lessThanOrEqual", "eq": "equal", "ne": "notEqual"][r.kind]!
                rule = fmt("type=\"cellIs\" operator=\"\(op)\"", "<formula>\(Double(r.v1) != nil ? r.v1 : "\"\(esc(r.v1))\"")</formula>")
            case "between": rule = fmt("type=\"cellIs\" operator=\"between\"", "<formula>\(r.v1)</formula><formula>\(r.v2)</formula>")
            case "text": rule = fmt("type=\"containsText\" operator=\"containsText\" text=\"\(esc(r.v1))\"", "<formula>NOT(ISERROR(SEARCH(\"\(esc(r.v1))\",\(first))))</formula>")
            case "blank": rule = fmt("type=\"containsBlanks\"", "<formula>LEN(TRIM(\(first)))=0</formula>")
            case "nonblank": rule = fmt("type=\"notContainsBlanks\"", "<formula>LEN(TRIM(\(first)))&gt;0</formula>")
            case "dup": rule = fmt("type=\"duplicateValues\"")
            case "unique": rule = fmt("type=\"uniqueValues\"")
            case "top", "bottom": rule = fmt("type=\"top10\" rank=\"\(max(1, Int(r.v1) ?? 10))\"\(r.kind == "bottom" ? " bottom=\"1\"" : "")")
            case "above", "below": rule = fmt("type=\"aboveAverage\"\(r.kind == "below" ? " aboveAverage=\"0\"" : "")")
            case "scale2": rule = "<cfRule type=\"colorScale\" priority=\"\(pri)\"><colorScale><cfvo type=\"min\"/><cfvo type=\"max\"/><color rgb=\"\(argb(r.c1))\"/><color rgb=\"\(argb(r.c3))\"/></colorScale></cfRule>"
            case "scale3": rule = "<cfRule type=\"colorScale\" priority=\"\(pri)\"><colorScale><cfvo type=\"min\"/><cfvo type=\"percentile\" val=\"50\"/><cfvo type=\"max\"/><color rgb=\"\(argb(r.c1))\"/><color rgb=\"\(argb(r.c2))\"/><color rgb=\"\(argb(r.c3))\"/></colorScale></cfRule>"
            case "bar": rule = "<cfRule type=\"dataBar\" priority=\"\(pri)\"><dataBar><cfvo type=\"min\"/><cfvo type=\"max\"/><color rgb=\"\(argb(r.c3))\"/></dataBar></cfRule>"
            default: continue
            }
            out += "<conditionalFormatting sqref=\"\(r.range.uppercased())\">\(rule)</conditionalFormatting>"; pri += 1
        }
        return out
    }
}

// MARK: - Pivot tables

struct PivotSpec: Equatable {
    var sourceSheet = "", source = "A1:A2"
    var rowField = 0, colField = -1, valueField = 0          // column offsets inside the source; colField -1 = none
    var agg = "sum"                                           // sum · count · avg · min · max
    var totals = true
    init() {}
    init(json d: [String: Any]) {
        sourceSheet = (d["sheet"] as? String) ?? ""; source = (d["source"] as? String) ?? "A1:A2"
        rowField = (d["rows"] as? NSNumber)?.intValue ?? 0; colField = (d["cols"] as? NSNumber)?.intValue ?? -1; valueField = (d["values"] as? NSNumber)?.intValue ?? 0
        agg = (d["agg"] as? String) ?? "sum"; totals = (d["totals"] as? Bool) ?? true
    }
    var json: [String: Any] { ["sheet": sourceSheet, "source": source, "rows": rowField, "cols": colField, "values": valueField, "agg": agg, "totals": totals] }
    static let aggs: [(id: String, name: String)] = [("sum", "Sum"), ("count", "Count"), ("avg", "Average"), ("min", "Minimum"), ("max", "Maximum")]
}

enum Pivot {
    /// The header names (first row of the source).
    static func headers(_ source: String, values: [String: CV]) -> [String] {
        guard let r = CF.rect(source) else { return [] }
        return (r.c0...r.c1).map { c in let t = (values[cellAddress(c, r.r0)] ?? .empty).text; return t.isEmpty ? colName(c) : t }
    }
    private static func ordered(_ keys: Set<String>) -> [String] {
        keys.sorted { a, b in if let x = Double(a), let y = Double(b) { return x < y }; return a.localizedStandardCompare(b) == .orderedAscending }
    }
    private static func reduce(_ items: [Double], _ agg: String) -> Double? {
        switch agg {
        case "count": return Double(items.count)
        case "avg": return items.isEmpty ? nil : items.reduce(0, +) / Double(items.count)
        case "min": return items.min()
        case "max": return items.max()
        default: return items.isEmpty ? nil : items.reduce(0, +)
        }
    }
    /// The finished table as cells (row 0 is the header), plus which rows and columns are totals.
    static func build(_ spec: PivotSpec, values: [String: CV]) -> (cells: [String: String], boldRows: Set<Int>, boldCols: Set<Int>, rows: Int, cols: Int) {
        guard let r = CF.rect(spec.source), r.r1 > r.r0 else { return ([:], [], [], 0, 0) }
        let heads = headers(spec.source, values: values)
        func txt(_ c: Int, _ row: Int) -> String { (values[cellAddress(c, row)] ?? .empty).text }
        let rc = r.c0 + min(max(spec.rowField, 0), r.cols - 1), vc = r.c0 + min(max(spec.valueField, 0), r.cols - 1)
        let cc: Int? = spec.colField >= 0 && spec.colField < r.cols ? r.c0 + spec.colField : nil
        var rowKeys = Set<String>(), colKeys = Set<String>()
        var bucket: [String: [Double]] = [:], rowTotals: [String: [Double]] = [:], colTotals: [String: [Double]] = [:], all: [Double] = []
        for row in (r.r0 + 1)...r.r1 {
            let rk = txt(rc, row), ck = cc.map { txt($0, row) } ?? ""
            if rk.isEmpty && (cc == nil || ck.isEmpty) && txt(vc, row).isEmpty { continue }
            rowKeys.insert(rk); if cc != nil { colKeys.insert(ck) }
            var x: Double?
            if case .num(let d) = values[cellAddress(vc, row)] ?? .empty { x = d }
            if spec.agg == "count" { x = x ?? 1 }                         // counting counts rows, numbers or not
            guard let d = x else { continue }
            bucket[rk + "\u{1}" + ck, default: []].append(d); rowTotals[rk, default: []].append(d); colTotals[ck, default: []].append(d); all.append(d)
        }
        let rks = ordered(rowKeys), cks = cc == nil ? [""] : ordered(colKeys)
        let aggName = PivotSpec.aggs.first { $0.id == spec.agg }?.name ?? "Sum"
        var cells: [String: String] = [:]
        let valueName = heads.indices.contains(spec.valueField) ? heads[spec.valueField] : "Value"
        let rowName = heads.indices.contains(spec.rowField) ? heads[spec.rowField] : "Rows"
        cells["A1"] = cc == nil ? rowName : "\(aggName) of \(valueName)"
        if cc == nil { cells["B1"] = "\(aggName) of \(valueName)" }
        else { for (i, k) in cks.enumerated() { cells[cellAddress(i + 1, 0)] = k.isEmpty ? "(blank)" : k }; if spec.totals { cells[cellAddress(cks.count + 1, 0)] = "Total" } }
        var boldCols = Set<Int>(), boldRows: Set<Int> = [0]
        for (ri, rk) in rks.enumerated() {
            let row = ri + 1
            cells[cellAddress(0, row)] = rk.isEmpty ? "(blank)" : rk
            if cc == nil { if let v = reduce(rowTotals[rk] ?? [], spec.agg) { cells[cellAddress(1, row)] = formatNumber(v) } }
            else {
                for (ci, ck) in cks.enumerated() { if let v = reduce(bucket[rk + "\u{1}" + ck] ?? [], spec.agg) { cells[cellAddress(ci + 1, row)] = formatNumber(v) } }
                if spec.totals, let v = reduce(rowTotals[rk] ?? [], spec.agg) { cells[cellAddress(cks.count + 1, row)] = formatNumber(v) }
            }
        }
        if spec.totals && !rks.isEmpty {
            let tr = rks.count + 1; boldRows.insert(tr)
            cells[cellAddress(0, tr)] = "Total"
            if cc == nil { if let v = reduce(all, spec.agg) { cells[cellAddress(1, tr)] = formatNumber(v) } }
            else {
                for (ci, ck) in cks.enumerated() { if let v = reduce(colTotals[ck] ?? [], spec.agg) { cells[cellAddress(ci + 1, tr)] = formatNumber(v) } }
                if let v = reduce(all, spec.agg) { cells[cellAddress(cks.count + 1, tr)] = formatNumber(v) }
                boldCols.insert(cks.count + 1)
            }
        }
        boldCols.insert(0)
        return (cells, boldRows, boldCols, rks.count + 1 + (spec.totals ? 1 : 0), (cc == nil ? 2 : cks.count + 1 + (spec.totals ? 1 : 0)))
    }
}

extension SheetModel {
    func sourceValues(_ spec: PivotSpec) -> [String: CV] {
        let name = spec.sourceSheet.isEmpty ? sheet.name : spec.sourceSheet
        if name == sheet.name { return values }
        return SheetEngine(sheets: Dictionary(sheets.map { ($0.name, $0.cells) }, uniquingKeysWith: { a, _ in a }), current: name).all()
    }
    /// Creates a pivot table on a new sheet.
    func createPivot(_ spec: PivotSpec) {
        commitEdit()
        var s = spec; if s.sourceSheet.isEmpty { s.sourceSheet = sheet.name }
        var d = SheetData(name: uniqueName("Pivot \(sheets.filter { $0.pivot != nil }.count + 1)"))
        fill(&d, with: s)
        sheets.append(d); active = sheets.count - 1; select(0, 0)
    }
    private func fill(_ d: inout SheetData, with spec: PivotSpec) {
        let r = Pivot.build(spec, values: sourceValues(spec))
        d.cells = r.cells; d.pivot = spec; d.styles = [:]
        for row in 0..<r.rows { for col in 0..<r.cols {
            var st = CellStyle(); st.b = r.boldRows.contains(row) || r.boldCols.contains(col)
            if row == 0 { st.fill = "#e8eefc" }
            if col > 0 && row > 0 { st.align = "right" }
            if row == 0 && col > 0 { st.align = "right" }
            if !st.isDefault { d.styles[cellAddress(col, row)] = st }
        } }
        d.colW[0] = 150
    }
    /// Recomputes the pivot on the active sheet from its source (only touches the sheet when something changed).
    func refreshPivot() {
        guard let spec = sheet.pivot else { return }
        var d = sheet; fill(&d, with: spec)
        if d.cells != sheet.cells || d.styles != sheet.styles { mutate { $0.cells = d.cells; $0.styles = d.styles; $0.colW = d.colW } }
    }
    func updatePivot(_ spec: PivotSpec) { mutate { $0.pivot = spec }; refreshPivot() }
    func pivotHeaders(_ spec: PivotSpec) -> [String] { Pivot.headers(spec.source, values: sourceValues(spec)) }

    // MARK: conditional formatting rules
    func addRule(kind: String) {
        let r = rect.isSingle ? (usedBounds().map { SelRect(c0: curC, r0: 0, c1: curC, r1: $0.r) } ?? rect) : rect
        var rule = CFRule(id: (sheet.rules.map(\.id).max() ?? 0) + 1, range: r.label, kind: kind)
        if CF.info(kind).paint == "format" { rule.fill = "#ffc9c4"; rule.color = "#9c0006" }
        if kind == "top" || kind == "bottom" { rule.v1 = "3" }
        mutate { $0.rules.append(rule) }
    }
    func updateRule(_ id: Int, _ f: (inout CFRule) -> Void) { mutate { s in if let i = s.rules.firstIndex(where: { $0.id == id }) { f(&s.rules[i]) } } }
    func removeRule(_ id: Int) { mutate { $0.rules.removeAll { $0.id == id } } }
}

// MARK: - Charts shared by Sheets and Slides

enum ChartKit {
    static let types: [(id: String, name: String, symbol: String)] = [
        ("bar", "Column", "chart.bar.xaxis"), ("hbar", "Bar", "chart.bar"), ("stack", "Stacked column", "chart.bar.fill"), ("line", "Line", "chart.xyaxis.line"),
        ("area", "Area", "chart.line.uptrend.xyaxis"), ("stackarea", "Stacked area", "square.stack.3d.up"), ("pie", "Pie", "chart.pie"), ("donut", "Donut", "circle.circle"), ("scatter", "Scatter", "chart.dots.scatter"),
    ]
    static let palettes: [(id: String, name: String, colors: [String])] = [
        ("default", "Default", ["#3b6cf6", "#f6a33b", "#12b76a", "#d92d20", "#7a3ff2", "#0ba5ec", "#ee46bc", "#667085"]),
        ("warm", "Warm", ["#f04438", "#f79009", "#fdb022", "#ee46bc", "#c11574", "#b54708", "#fec84b", "#912018"]),
        ("cool", "Cool", ["#2e90fa", "#0ba5ec", "#15b79e", "#7a5af8", "#3538cd", "#106b8b", "#53b1fd", "#065986"]),
        ("mono", "Mono", ["#101828", "#344054", "#667085", "#98a2b3", "#d0d5dd", "#475467", "#1d2939", "#eaecf0"]),
        ("vivid", "Vivid", ["#ff3b30", "#ff9500", "#34c759", "#007aff", "#af52de", "#ff2d55", "#5ac8fa", "#ffcc00"]),
    ]
    static func colors(_ p: String) -> [Color] { (palettes.first { $0.id == p } ?? palettes[0]).colors.map { Color(hex: $0) } }

    /// Reads a tab- or comma-separated table: the first row names the series, the first column names the categories.
    static func parse(_ text: String) -> ChartData {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        guard lines.count >= 2 else { return ChartData(cats: [], series: []) }
        let delim: Character = lines[0].contains("\t") ? "\t" : ","
        let rows = lines.map { $0.split(separator: delim, omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) } }
        let head = rows[0], body = rows.dropFirst()
        let cats = body.map { $0.first ?? "" }
        let n = (1..<max(head.count, 2)).map { $0 }
        let series = n.map { c -> (name: String, vals: [Double]) in
            (c < head.count && !head[c].isEmpty ? head[c] : "Series \(c)", body.map { r in c < r.count ? (Double(r[c].replacingOccurrences(of: ",", with: "")) ?? 0) : 0 })
        }
        return ChartData(cats: cats, series: series)
    }
}

struct ChartRender: View {
    let type: String, data: ChartData, legend: Bool, labels: Bool, palette: String
    var textColor: Color = .primary
    var override: [Color]? = nil
    var body: some View {
        let colors = override ?? ChartKit.colors(palette), names = data.series.map(\.name)
        let scale = names.isEmpty ? [] : names.indices.map { colors[$0 % colors.count] }
        Group {
            if data.series.isEmpty || data.cats.isEmpty { Text("Add some data").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity) }
            else if type == "pie" || type == "donut", let s = data.series.first {
                let cats = data.cats.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
                let shown = data.cats
                Chart {
                    ForEach(Array(zip(shown, s.vals).enumerated()), id: \.offset) { _, p in
                        SectorMark(angle: .value("Value", max(p.1, 0)), innerRadius: .ratio(type == "donut" ? 0.55 : 0), angularInset: 1).foregroundStyle(by: .value("Category", p.0)).cornerRadius(3)
                            .annotation(position: .overlay) { if labels { Text(formatNumber(p.1)).font(.caption2.weight(.semibold)).foregroundStyle(.white) } }
                    }
                }
                .chartForegroundStyleScale(domain: cats, range: cats.indices.map { colors[$0 % colors.count] })
            } else if type == "scatter" {
                Chart {
                    ForEach(data.series, id: \.name) { s in
                        ForEach(Array(zip(data.cats, s.vals).enumerated()), id: \.offset) { i, p in
                            PointMark(x: .value("X", Double(p.0) ?? Double(i + 1)), y: .value(s.name, p.1)).foregroundStyle(by: .value("Series", s.name)).symbolSize(70)
                        }
                    }
                }
                .chartForegroundStyleScale(domain: names, range: scale)
                .chartYAxis { AxisMarks(position: .leading) }
            } else {
                Chart {
                    ForEach(data.series, id: \.name) { s in
                        ForEach(Array(zip(data.cats, s.vals).enumerated()), id: \.offset) { _, p in
                            switch type {
                            case "line":
                                LineMark(x: .value("Category", p.0), y: .value(s.name, p.1)).foregroundStyle(by: .value("Series", s.name)).interpolationMethod(.catmullRom)
                                PointMark(x: .value("Category", p.0), y: .value(s.name, p.1)).foregroundStyle(by: .value("Series", s.name)).annotation(position: .top) { if labels { Text(formatNumber(p.1)).font(.caption2) } }
                            case "area": AreaMark(x: .value("Category", p.0), y: .value(s.name, p.1), stacking: .unstacked).foregroundStyle(by: .value("Series", s.name)).opacity(0.65)
                            case "stackarea": AreaMark(x: .value("Category", p.0), y: .value(s.name, p.1), stacking: .standard).foregroundStyle(by: .value("Series", s.name))
                            case "stack": BarMark(x: .value("Category", p.0), y: .value(s.name, p.1), stacking: .standard).foregroundStyle(by: .value("Series", s.name)).cornerRadius(3)
                            case "hbar": BarMark(x: .value(s.name, p.1), y: .value("Category", p.0)).foregroundStyle(by: .value("Series", s.name)).position(by: .value("Series", s.name)).cornerRadius(3)
                                .annotation(position: .trailing) { if labels { Text(formatNumber(p.1)).font(.caption2) } }
                            default: BarMark(x: .value("Category", p.0), y: .value(s.name, p.1)).foregroundStyle(by: .value("Series", s.name)).position(by: .value("Series", s.name)).cornerRadius(3)
                                .annotation(position: .top) { if labels { Text(formatNumber(p.1)).font(.caption2) } }
                            }
                        }
                    }
                }
                .chartForegroundStyleScale(domain: names, range: scale)
                .chartYAxis { AxisMarks(position: .leading) }
            }
        }
        .chartLegend(legend && !(data.series.count == 1 && type != "pie" && type != "donut") ? .visible : .hidden)
        .foregroundStyle(textColor)
    }
}
