// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import AppKit

// Data forms (a tidy way to add records, also exportable as a web page) and reports (grouped, totalled, printable).

struct FormSpec: Codable, Equatable {
    var title = "", intro = "", submit = "Submit", thanks = "Thanks — your response was recorded."
    var hidden: [Int] = []                 // fields left off the form
    var required: [Int] = []
    var labels: [String: String] = [:]     // field id → question wording
}
struct ReportSpec: Codable, Equatable {
    var title = ""
    var group: Int?                        // field to group by
    var columns: [Int] = []                // empty = every visible field
    var sums: [String: String] = [:]       // field id → sum · avg · min · max · count
    var sortField: Int?
    var asc = true
    var detail = true                      // show the rows, not just group totals
    var landscape = false
}

extension DataDocModel {
    var form: FormSpec { table.form ?? FormSpec() }
    func setForm(_ f: (inout FormSpec) -> Void) { var v = form; f(&v); doc.tables[ti].form = v }
    var report: ReportSpec { table.report ?? ReportSpec() }
    func setReport(_ f: (inout ReportSpec) -> Void) { var v = report; f(&v); doc.tables[ti].report = v }
}

// MARK: - Forms

enum FormKit {
    /// The fields a form asks for, in table order.
    static func fields(_ t: Table, _ spec: FormSpec) -> [Field] { t.fields.filter { $0.type != "formula" && !spec.hidden.contains($0.id) } }
    static func label(_ f: Field, _ spec: FormSpec) -> String { let l = spec.labels[String(f.id)] ?? ""; return l.isEmpty ? f.name : l }
    static func isEmpty(_ v: Val?) -> Bool { guard let v = v else { return true }; if case .s(let s) = v { return s.trimmingCharacters(in: .whitespaces).isEmpty }; return v.isNull }
    /// Required questions that have no answer yet (a ticked checkbox counts as an answer; an unticked one doesn't).
    static func missing(_ t: Table, _ spec: FormSpec, _ draft: [Int: Val]) -> Set<Int> {
        Set(fields(t, spec).filter { spec.required.contains($0.id) && ($0.type == "checkbox" ? !(draft[$0.id]?.truthy ?? false) : isEmpty(draft[$0.id])) }.map(\.id))
    }
    /// What gets stored: each answer converted to its field's type; blanks left out.
    static func values(_ t: Table, _ spec: FormSpec, _ draft: [Int: Val]) -> [Int: Val] {
        var out: [Int: Val] = [:]
        for f in fields(t, spec) { if let v = draft[f.id], !isEmpty(v) { let c = coerce(v, to: f); if !c.isNull { out[f.id] = c } } }
        return out
    }

    /// A single self-contained web page. People fill it in; their answers stay in their browser until they download them as CSV.
    static func html(_ t: Table, _ spec: FormSpec, tables: [Table]) -> String {
        func esc(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;") }
        var body = ""
        for f in fields(t, spec) {
            let req = spec.required.contains(f.id), id = "f\(f.id)", name = esc(label(f, spec)) + (req ? " <span class=\"req\">*</span>" : "")
            var input: String
            switch f.type {
            case "longtext": input = "<textarea id=\"\(id)\" rows=\"4\"\(req ? " required" : "")></textarea>"
            case "number", "currency", "percent": input = "<input id=\"\(id)\" type=\"number\" step=\"any\"\(req ? " required" : "")>"
            case "date": input = "<input id=\"\(id)\" type=\"date\"\(req ? " required" : "")>"
            case "email": input = "<input id=\"\(id)\" type=\"email\"\(req ? " required" : "")>"
            case "url": input = "<input id=\"\(id)\" type=\"url\"\(req ? " required" : "")>"
            case "checkbox": input = "<label class=\"check\"><input id=\"\(id)\" type=\"checkbox\"> Yes</label>"
            case "select": input = "<select id=\"\(id)\"\(req ? " required" : "")><option value=\"\">Choose…</option>" + (f.options ?? []).map { "<option>\(esc($0.name))</option>" }.joined() + "</select>"
            case "rating": input = "<select id=\"\(id)\"\(req ? " required" : "")><option value=\"\">Choose…</option>" + (1...5).map { "<option value=\"\($0)\">\(String(repeating: "★", count: $0))</option>" }.joined() + "</select>"
            case "link":
                let target = tables.first { $0.id == f.target }, p = target?.fields.first { $0.type != "formula" }
                input = "<select id=\"\(id)\"\(req ? " required" : "")><option value=\"\">Choose…</option>" + (target?.rows ?? []).map { r in "<option value=\"\(r.id)\">\(esc(p.flatMap { r.v[String($0.id)]?.text } ?? "Row \(r.id)"))</option>" }.joined() + "</select>"
            default: input = "<input id=\"\(id)\" type=\"text\"\(req ? " required" : "")>"
            }
            body += "<div class=\"q\"><label for=\"\(id)\">\(name)</label>\(input)</div>\n"
        }
        let cols = fields(t, spec).map { ["id": "f\($0.id)", "name": $0.name, "type": $0.type] }
        let json = (try? String(data: JSONSerialization.data(withJSONObject: cols), encoding: .utf8)) ?? "[]"
        return """
        <!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>\(esc(spec.title.isEmpty ? t.name : spec.title))</title>
        <style>body{font:16px/1.4 'Helvetica Neue',Helvetica,Arial,sans-serif;background:#f2f2f7;margin:0;padding:24px;color:#1d1d1f}main{max-width:560px;margin:0 auto;background:#fff;border-radius:18px;padding:28px 28px 22px;box-shadow:0 8px 30px rgba(0,0,0,.08)}h1{margin:0 0 6px;font-size:26px}p.intro{color:#555;margin:0 0 20px}.q{margin:0 0 16px}.q>label{display:block;font-weight:600;margin-bottom:6px;font-size:14px}.req{color:#d92d20}input[type=text],input[type=number],input[type=date],input[type=email],input[type=url],select,textarea{width:100%;box-sizing:border-box;padding:10px 12px;border:1px solid #d0d5dd;border-radius:10px;font:inherit;background:#fff}.check{font-weight:400!important}button{font:inherit;font-weight:600;border:0;border-radius:12px;padding:12px 22px;background:#2e6df6;color:#fff;cursor:pointer}button.alt{background:#eef2ff;color:#2e6df6;margin-left:8px}#thanks{display:none;margin-top:16px;padding:12px 14px;background:#e7f7ee;color:#0b6b34;border-radius:10px}small{display:block;color:#888;margin-top:14px}</style></head>
        <body><main><h1>\(esc(spec.title.isEmpty ? t.name : spec.title))</h1>\(spec.intro.isEmpty ? "" : "<p class=\"intro\">\(esc(spec.intro))</p>")
        <form id="f">\n\(body)<button type="submit">\(esc(spec.submit.isEmpty ? "Submit" : spec.submit))</button><button type="button" class="alt" id="dl">Download responses (CSV)</button></form>
        <div id="thanks">\(esc(spec.thanks))</div><small id="count"></small></main>
        <script>
        const COLS=\(json),KEY='fo-form-\(t.id)-\(abs(t.name.hashValue % 100000))';let R=[];try{R=JSON.parse(localStorage.getItem(KEY)||'[]')}catch(e){}
        const $=id=>document.getElementById(id);function upd(){$('count').textContent=R.length?R.length+' response'+(R.length==1?'':'s')+' saved in this browser':''}upd();
        $('f').onsubmit=e=>{e.preventDefault();const row={};COLS.forEach(c=>{const el=$(c.id);row[c.id]=c.type=='checkbox'?el.checked:el.value});R.push(row);try{localStorage.setItem(KEY,JSON.stringify(R))}catch(e){}$('f').reset();$('thanks').style.display='block';upd();setTimeout(()=>$('thanks').style.display='none',4000)};
        $('dl').onclick=()=>{const q=v=>'"'+String(v).replace(/"/g,'""')+'"';const csv=[COLS.map(c=>q(c.name)).join(',')].concat(R.map(r=>COLS.map(c=>q(r[c.id]===undefined?'':r[c.id])).join(','))).join('\\n');const a=document.createElement('a');a.href=URL.createObjectURL(new Blob([csv],{type:'text/csv'}));a.download='responses.csv';a.click()};
        </script></body></html>
        """
    }
}

struct FormView: View {
    @ObservedObject var m: DataDocModel
    @State private var draft: [Int: Val] = [:]
    @State private var text: [Int: String] = [:]
    @State private var missing = Set<Int>()
    @State private var customize = false
    @State private var sentAt: Date?
    @State private var sent = 0

    var spec: FormSpec { m.form }
    var fields: [Field] { FormKit.fields(m.table, spec) }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                HStack {
                    Spacer()
                    Button { customize.toggle() } label: { Label(customize ? "Done" : "Customise", systemImage: customize ? "checkmark" : "slider.horizontal.3") }.buttonStyle(.glass)
                    Button { exportHTML() } label: { Label("Web page…", systemImage: "square.and.arrow.up") }.buttonStyle(.glass).help("Save the form as a web page anyone can fill in")
                }.frame(maxWidth: 560)
                VStack(alignment: .leading, spacing: 16) {
                    if customize {
                        TextField("Form title", text: Binding(get: { spec.title }, set: { v in m.setForm { $0.title = v } }), prompt: Text(m.table.name)).textFieldStyle(.roundedBorder).font(.fo(.title3))
                        TextField("A line of introduction", text: Binding(get: { spec.intro }, set: { v in m.setForm { $0.intro = v } })).textFieldStyle(.roundedBorder)
                    } else {
                        Text(spec.title.isEmpty ? m.table.name : spec.title).font(.fo(size: 26, weight: .bold))
                        if !spec.intro.isEmpty { Text(spec.intro).foregroundStyle(.secondary) }
                    }
                    ForEach(customize ? m.table.fields.filter { $0.type != "formula" } : fields) { f in question(f) }
                    if customize {
                        TextField("Button label", text: Binding(get: { spec.submit }, set: { v in m.setForm { $0.submit = v } })).textFieldStyle(.roundedBorder)
                        TextField("Thank-you message", text: Binding(get: { spec.thanks }, set: { v in m.setForm { $0.thanks = v } })).textFieldStyle(.roundedBorder)
                    } else {
                        HStack {
                            Button { submit() } label: { Text(spec.submit.isEmpty ? "Submit" : spec.submit).frame(minWidth: 120) }.buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
                            if sentAt != nil { Label(spec.thanks, systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.fo(.callout)) }
                            Spacer()
                            Text("\(m.table.rows.count) record\(m.table.rows.count == 1 ? "" : "s") in \(m.table.name)").font(.fo(.caption)).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(26).frame(maxWidth: 560).glassEffect(.regular, in: .rect(cornerRadius: 24))
            }.padding(20).frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder func question(_ f: Field) -> some View {
        let req = spec.required.contains(f.id), shown = !spec.hidden.contains(f.id)
        VStack(alignment: .leading, spacing: 6) {
            if customize {
                HStack(spacing: 8) {
                    Toggle("", isOn: Binding(get: { shown }, set: { on in m.setForm { if on { $0.hidden.removeAll { $0 == f.id } } else { $0.hidden.append(f.id) } } })).labelsHidden().toggleStyle(.switch).controlSize(.small)
                    TextField(f.name, text: Binding(get: { spec.labels[String(f.id)] ?? "" }, set: { v in m.setForm { $0.labels[String(f.id)] = v.isEmpty ? nil : v } })).textFieldStyle(.roundedBorder)
                    Toggle("Required", isOn: Binding(get: { req }, set: { on in m.setForm { if on { $0.required.append(f.id) } else { $0.required.removeAll { $0 == f.id } } } })).toggleStyle(.button).controlSize(.small).disabled(!shown)
                }.opacity(shown ? 1 : 0.45)
            } else {
                HStack(spacing: 3) {
                    Text(FormKit.label(f, spec)).font(.fo(.callout).weight(.semibold))
                    if req { Text("*").foregroundStyle(.red) }
                }
                input(f)
                if missing.contains(f.id) { Text("This one is needed.").font(.fo(.caption)).foregroundStyle(.red) }
            }
        }
    }

    @ViewBuilder func input(_ f: Field) -> some View {
        let box = { (v: AnyView) in v.padding(.horizontal, 10).padding(.vertical, 8).background(.thinMaterial, in: .rect(cornerRadius: 10)) }
        switch f.type {
        case "longtext":
            TextEditor(text: str(f)).scrollContentBackground(.hidden).frame(height: 90).padding(6).background(.thinMaterial, in: .rect(cornerRadius: 10))
        case "checkbox":
            Toggle("Yes", isOn: Binding(get: { draft[f.id]?.truthy ?? false }, set: { draft[f.id] = .b($0) }))
        case "select":
            Picker("", selection: Binding(get: { draft[f.id]?.text ?? "" }, set: { draft[f.id] = $0.isEmpty ? nil : .s($0) })) {
                Text("Choose…").tag(""); ForEach(f.options ?? [], id: \.name) { Text($0.name).tag($0.name) }
            }.labelsHidden()
        case "rating":
            HStack(spacing: 4) { ForEach(1...5, id: \.self) { n in Button { draft[f.id] = (draft[f.id]?.num == Double(n)) ? nil : .n(Double(n)) } label: { Image(systemName: (draft[f.id]?.num ?? 0) >= Double(n) ? "star.fill" : "star").foregroundStyle(.orange).font(.system(size: 20)) }.buttonStyle(.plain) } }
        case "date":
            HStack {
                Toggle("", isOn: Binding(get: { draft[f.id] != nil }, set: { on in draft[f.id] = on ? .s(Self.iso(Date())) : nil })).labelsHidden().toggleStyle(.switch).controlSize(.small)
                DatePicker("", selection: Binding(get: { draft[f.id].flatMap { Self.parse($0.text) } ?? Date() }, set: { draft[f.id] = .s(Self.iso($0)) }), displayedComponents: .date).labelsHidden().disabled(draft[f.id] == nil)
            }
        case "link":
            let t = m.doc.tables.first { $0.id == f.target }, p = t?.fields.first { $0.type != "formula" }
            Picker("", selection: Binding(get: { draft[f.id]?.num.map { Int($0) } ?? 0 }, set: { draft[f.id] = $0 == 0 ? nil : .n(Double($0)) })) {
                Text("Choose…").tag(0); ForEach(t?.rows ?? []) { r in Text(p.map { m.display(r, $0, in: t) } ?? "Row \(r.id)").tag(r.id) }
            }.labelsHidden()
        default:
            TextField(f.type == "email" ? "name@example.com" : f.type == "url" ? "https://" : "", text: str(f)).textFieldStyle(.roundedBorder)
        }
    }
    func str(_ f: Field) -> Binding<String> { Binding(get: { text[f.id] ?? draft[f.id]?.text ?? "" }, set: { text[f.id] = $0; draft[f.id] = $0.isEmpty ? nil : .s($0) }) }
    static func iso(_ d: Date) -> String { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.timeZone = TimeZone(identifier: "UTC"); return f.string(from: d) }
    static func parse(_ s: String) -> Date? { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.timeZone = TimeZone(identifier: "UTC"); return f.date(from: s) }

    func submit() {
        missing = FormKit.missing(m.table, spec, draft)
        guard missing.isEmpty else { return }
        m.addRow(FormKit.values(m.table, spec, draft))
        draft = [:]; text = [:]; sent += 1; sentAt = Date()
        let n = sent; DispatchQueue.main.asyncAfter(deadline: .now() + 4) { if sent == n { sentAt = nil } }
    }
    func exportHTML() {
        guard let u = savePanel((spec.title.isEmpty ? m.table.name : spec.title) + " form.html") else { return }
        try? FormKit.html(m.table, spec, tables: m.doc.tables).write(to: u, atomically: true, encoding: .utf8)
        m.status = "Saved \(u.lastPathComponent)"
    }
}

// MARK: - Reports

struct ReportData {
    struct Group { var key: String; var rows: [[String]]; var subtotals: [String]; var count: Int }
    var title: String
    var fields: [Field]
    var groups: [Group]
    var totals: [String]
    var grouped: Bool
    var detail: Bool
    var count: Int
    var numeric: [Bool] { fields.map { ["number", "currency", "percent", "rating"].contains($0.type) } }
}
enum ReportLine { case group(String, Int), row([String]), subtotal(String, [String]), total([String]) }

enum ReportKit {
    static func build(_ m: DataDocModel, _ spec: ReportSpec) -> ReportData {
        let all = m.table.fields.filter { !($0.hidden ?? false) }
        let cols = spec.columns.isEmpty ? all : spec.columns.compactMap { id in m.table.fields.first { $0.id == id } }
        var rows = m.visibleRows()
        if let sf = m.field(spec.sortField) { rows.sort { let c = compareVals(m.cellValue($0, sf), m.cellValue($1, sf)); return spec.asc ? c < 0 : c > 0 } }
        func sums(_ rs: [Row]) -> [String] { cols.map { f in
            guard let a = spec.sums[String(f.id)], !a.isEmpty else { return "" }
            var g = f; g.agg = a; return m.aggregate(g, rs)
        } }
        var groups: [ReportData.Group] = []
        if let g = m.field(spec.group) {
            var order: [String] = [], map: [String: [Row]] = [:]
            for r in rows { let k = m.display(r, g).isEmpty ? "(none)" : m.display(r, g); if map[k] == nil { order.append(k) }; map[k, default: []].append(r) }
            if spec.sortField == nil { order.sort { $0.localizedStandardCompare($1) == .orderedAscending } }
            groups = order.map { k in ReportData.Group(key: k, rows: map[k]!.map { r in cols.map { m.display(r, $0) } }, subtotals: sums(map[k]!), count: map[k]!.count) }
        } else {
            groups = [ReportData.Group(key: "", rows: rows.map { r in cols.map { m.display(r, $0) } }, subtotals: [], count: rows.count)]
        }
        return ReportData(title: spec.title.isEmpty ? m.table.name : spec.title, fields: cols, groups: groups, totals: sums(rows), grouped: m.field(spec.group) != nil, detail: spec.detail, count: rows.count)
    }
    static func lines(_ d: ReportData) -> [ReportLine] {
        var out: [ReportLine] = []
        for g in d.groups {
            if d.grouped { out.append(.group(g.key, g.count)) }
            if d.detail { for r in g.rows { out.append(.row(r)) } }
            if d.grouped && g.subtotals.contains(where: { !$0.isEmpty }) { out.append(.subtotal(g.key, g.subtotals)) }
        }
        if d.totals.contains(where: { !$0.isEmpty }) { out.append(.total(d.totals)) }
        return out
    }
    /// Lines per page, with the first page holding the title.
    static func pages(_ d: ReportData, landscape: Bool) -> [[ReportLine]] {
        let per = landscape ? 24 : 38, ls = lines(d)
        guard !ls.isEmpty else { return [[]] }
        var pages: [[ReportLine]] = [], cur: [ReportLine] = [], cap = per - 3
        for l in ls {
            if cur.count >= cap { pages.append(cur); cur = []; cap = per }
            // never leave a group heading as the last line on a page
            if case .group = l, cur.count >= cap - 1 { pages.append(cur); cur = []; cap = per }
            cur.append(l)
        }
        pages.append(cur); return pages
    }
    static func csv(_ d: ReportData) -> String {
        var rows: [[String]] = [d.fields.map(\.name)]
        for l in lines(d) {
            switch l {
            case .group(let k, let n): rows.append([k + " (\(n))"] + Array(repeating: "", count: max(d.fields.count - 1, 0)))
            case .row(let r): rows.append(r)
            case .subtotal(let k, let s): rows.append(["Total: " + k] + s.dropFirst())
            case .total(let t): rows.append(["Total"] + t.dropFirst())
            }
        }
        return toCSV(rows)
    }
}

struct ReportPage: View {
    let data: ReportData, lines: [ReportLine], page: Int, pages: Int, landscape: Bool
    var size: CGSize { landscape ? CGSize(width: 792, height: 612) : CGSize(width: 612, height: 792) }
    var body: some View {
        let w = size.width - 72, n = max(data.fields.count, 1)
        let weights = data.fields.map { f -> Double in ["longtext"].contains(f.type) ? 2.2 : ["text", "url", "email", "link"].contains(f.type) ? 1.5 : 1 }
        let tw = weights.reduce(0, +)
        let width: (Int) -> CGFloat = { i in CGFloat(weights.indices.contains(i) ? weights[i] / tw : 1 / Double(n)) * w }
        let num = data.numeric
        VStack(alignment: .leading, spacing: 0) {
            if page == 1 {
                Text(data.title).font(.custom("Helvetica Neue", size: 22).weight(.bold)).padding(.bottom, 2)
                Text("\(data.count) record\(data.count == 1 ? "" : "s") · " + Date().formatted(date: .long, time: .omitted)).font(.custom("Helvetica Neue", size: 9.5)).foregroundStyle(.gray).padding(.bottom, 12)
            }
            HStack(spacing: 0) {
                ForEach(Array(data.fields.enumerated()), id: \.offset) { i, f in Text(f.name).font(.custom("Helvetica Neue", size: 9).weight(.bold)).foregroundStyle(.gray).textCase(.uppercase).padding(.horizontal, 3).frame(width: width(i), alignment: num[i] ? .trailing : .leading) }
            }.padding(.vertical, 5).overlay(alignment: .bottom) { Rectangle().fill(Color.black).frame(height: 1) }
            ForEach(Array(lines.enumerated()), id: \.offset) { k, l in
                switch l {
                case .group(let key, let c):
                    HStack { Text(key).font(.custom("Helvetica Neue", size: 11).weight(.bold)); Text("\(c)").font(.custom("Helvetica Neue", size: 9)).foregroundStyle(.gray); Spacer() }.padding(.top, 10).padding(.bottom, 3).padding(.horizontal, 3)
                case .row(let cells): cellsRow(cells, width, num).background(k % 2 == 0 ? Color.black.opacity(0.035) : .clear)
                case .subtotal(let key, let cells): cellsRow(cells, width, num, bold: true, first: "Total: " + key).overlay(alignment: .top) { Rectangle().fill(Color.gray.opacity(0.5)).frame(height: 0.5) }
                case .total(let cells): cellsRow(cells, width, num, bold: true, first: "Total").padding(.top, 6).overlay(alignment: .top) { Rectangle().fill(Color.black).frame(height: 1) }
                }
            }
            Spacer(minLength: 0)
            HStack { Text(data.title); Spacer(); Text("Page \(page) of \(pages)") }.font(.custom("Helvetica Neue", size: 8.5)).foregroundStyle(.gray)
        }
        .padding(36).frame(width: size.width, height: size.height, alignment: .topLeading).background(.white).environment(\.colorScheme, .light)
    }
    func cellsRow(_ cells: [String], _ width: @escaping (Int) -> CGFloat, _ num: [Bool], bold: Bool = false, first: String? = nil) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(cells.enumerated()), id: \.offset) { i, c in
                Text(i == 0 && first != nil ? first! : c).font(.custom("Helvetica Neue", size: 10).weight(bold ? .bold : .regular)).lineLimit(2).padding(.horizontal, 3).frame(width: width(i), alignment: num.indices.contains(i) && num[i] ? .trailing : .leading)
            }
        }.padding(.vertical, 3.5)
    }
}

struct ReportView: View {
    @ObservedObject var m: DataDocModel
    var spec: ReportSpec { m.report }
    var data: ReportData { ReportKit.build(m, spec) }

    var body: some View {
        let d = data, pages = ReportKit.pages(d, landscape: spec.landscape)
        HStack(alignment: .top, spacing: 14) {
            config.frame(width: 270)
            ScrollView {
                VStack(spacing: 18) {
                    ForEach(Array(pages.enumerated()), id: \.offset) { i, ls in
                        ReportPage(data: d, lines: ls, page: i + 1, pages: pages.count, landscape: spec.landscape).clipShape(.rect(cornerRadius: 4)).shadow(color: .black.opacity(0.25), radius: 10, y: 4)
                    }
                }.padding(20).frame(maxWidth: .infinity)
            }
        }.padding(.horizontal, 14).padding(.bottom, 10)
    }

    var config: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                section("REPORT") {
                    TextField("Title", text: Binding(get: { spec.title }, set: { v in m.setReport { $0.title = v } }), prompt: Text(m.table.name)).textFieldStyle(.roundedBorder)
                    Picker("Group by", selection: Binding(get: { spec.group ?? 0 }, set: { v in m.setReport { $0.group = v == 0 ? nil : v } })) {
                        Text("Nothing").tag(0); ForEach(m.table.fields.filter { $0.type != "longtext" }) { Text($0.name).tag($0.id) }
                    }
                    Picker("Sort by", selection: Binding(get: { spec.sortField ?? 0 }, set: { v in m.setReport { $0.sortField = v == 0 ? nil : v } })) {
                        Text("Table order").tag(0); ForEach(m.table.fields) { Text($0.name).tag($0.id) }
                    }
                    HStack { Toggle("Show rows", isOn: Binding(get: { spec.detail }, set: { v in m.setReport { $0.detail = v } })); Toggle("Landscape", isOn: Binding(get: { spec.landscape }, set: { v in m.setReport { $0.landscape = v } })) }.toggleStyle(.button).font(.fo(.callout))
                    Toggle("Largest first", isOn: Binding(get: { !spec.asc }, set: { v in m.setReport { $0.asc = !v } })).font(.fo(.callout))
                }
                section("COLUMNS AND TOTALS") {
                    ForEach(m.table.fields.filter { !($0.hidden ?? false) }) { f in
                        let on = spec.columns.isEmpty || spec.columns.contains(f.id), numeric = ["number", "currency", "percent", "rating", "formula"].contains(f.type)
                        HStack(spacing: 6) {
                            Toggle("", isOn: Binding(get: { on }, set: { v in m.setReport { s in
                                var cols = s.columns.isEmpty ? m.table.fields.filter { !($0.hidden ?? false) }.map(\.id) : s.columns
                                if v { if !cols.contains(f.id) { cols.append(f.id) } } else { cols.removeAll { $0 == f.id } }
                                s.columns = cols.sorted { a, b in (m.table.fields.firstIndex { $0.id == a } ?? 0) < (m.table.fields.firstIndex { $0.id == b } ?? 0) }
                            } })).labelsHidden().toggleStyle(.checkbox)
                            Text(f.name).font(.fo(.callout)).lineLimit(1)
                            Spacer(minLength: 2)
                            Picker("", selection: Binding(get: { spec.sums[String(f.id)] ?? "" }, set: { v in m.setReport { $0.sums[String(f.id)] = v.isEmpty ? nil : v } })) {
                                Text("—").tag(""); Text("Count").tag("count"); if numeric { Text("Sum").tag("sum"); Text("Average").tag("avg"); Text("Min").tag("min"); Text("Max").tag("max") }
                            }.labelsHidden().frame(width: 84).disabled(!on)
                        }
                    }
                    Text("Uses the filters and search from the Grid.").font(.fo(.caption)).foregroundStyle(.secondary)
                }
                section("SAVE") {
                    Button { exportPDF() } label: { Label("PDF…", systemImage: "doc.richtext").frame(maxWidth: .infinity) }.buttonStyle(.glass)
                    Button { exportCSV() } label: { Label("CSV…", systemImage: "tablecells").frame(maxWidth: .infinity) }.buttonStyle(.glass)
                }
            }.padding(.bottom, 12)
        }
    }
    func section<C: View>(_ t: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) { Text(t).font(.fo(.caption2).weight(.semibold)).foregroundStyle(.secondary); c() }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading).glassEffect(.regular, in: .rect(cornerRadius: 16))
    }

    @MainActor func exportPDF() {
        guard let u = savePanel((spec.title.isEmpty ? m.table.name : spec.title) + " report.pdf") else { return }
        let d = data, pages = ReportKit.pages(d, landscape: spec.landscape), size = spec.landscape ? CGSize(width: 792, height: 612) : CGSize(width: 612, height: 792)
        var box = CGRect(origin: .zero, size: size)
        guard let ctx = CGContext(u as CFURL, mediaBox: &box, nil) else { return }
        for (i, ls) in pages.enumerated() {
            let r = ImageRenderer(content: ReportPage(data: d, lines: ls, page: i + 1, pages: pages.count, landscape: spec.landscape))
            r.render { _, draw in ctx.beginPDFPage(nil); draw(ctx); ctx.endPDFPage() }
        }
        ctx.closePDF(); m.status = "Saved \(u.lastPathComponent)"
    }
    func exportCSV() {
        guard let u = savePanel((spec.title.isEmpty ? m.table.name : spec.title) + " report.csv") else { return }
        try? ReportKit.csv(data).write(to: u, atomically: true, encoding: .utf8); m.status = "Saved \(u.lastPathComponent)"
    }
}
