// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import AppKit

private let formatFills: [(String, String, String)] = [("Light red", "#ffc9c4", "#9c0006"), ("Yellow", "#fff3b0", "#7a5b00"), ("Green", "#c8f0d4", "#0b6b34"), ("Blue", "#cfe0ff", "#12358f"), ("Grey", "#e6e6e6", "#333333")]

/// The conditional formatting rules on this sheet.
struct RulesPanel: View {
    @ObservedObject var m: SheetModel
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Conditional formatting").font(.fo(.headline))
                Spacer()
                Menu {
                    ForEach(CF.kinds, id: \.id) { k in Button(k.name) { m.addRule(kind: k.id) } }
                } label: { Label("Add rule", systemImage: "plus.circle.fill") }.menuStyle(.borderlessButton).fixedSize()
            }
            if m.sheet.rules.isEmpty { Text("Select some cells and add a rule — for example, highlight anything over a number, or colour a column from low to high.").font(.fo(.caption)).foregroundStyle(.secondary).frame(width: 360, alignment: .leading) }
            ScrollView {
                VStack(spacing: 10) { ForEach(m.sheet.rules) { r in row(r) } }
            }.frame(maxHeight: 380)
        }.padding(16).frame(width: 400)
    }
    func row(_ r: CFRule) -> some View {
        let info = CF.info(r.kind)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("A1:B10", text: Binding(get: { r.range }, set: { v in m.updateRule(r.id) { $0.range = v.uppercased() } })).textFieldStyle(.roundedBorder).frame(width: 110)
                Picker("", selection: Binding(get: { r.kind }, set: { v in m.updateRule(r.id) { $0.kind = v } })) { ForEach(CF.kinds, id: \.id) { Text($0.name).tag($0.id) } }.labelsHidden()
                Button { m.removeRule(r.id) } label: { Image(systemName: "trash") }.buttonStyle(.plain)
            }
            if info.values >= 1 {
                HStack {
                    TextField(info.id == "text" ? "text" : info.id == "top" || info.id == "bottom" ? "how many" : "value", text: Binding(get: { r.v1 }, set: { v in m.updateRule(r.id) { $0.v1 = v } })).textFieldStyle(.roundedBorder)
                    if info.values == 2 { Text("and"); TextField("value", text: Binding(get: { r.v2 }, set: { v in m.updateRule(r.id) { $0.v2 = v } })).textFieldStyle(.roundedBorder) }
                }
            }
            switch info.paint {
            case "scale":
                HStack(spacing: 10) {
                    ColorPicker("Low", selection: Binding(get: { Color(hex: r.c1) }, set: { v in m.updateRule(r.id) { $0.c1 = v.hexString } }))
                    if r.kind == "scale3" { ColorPicker("Middle", selection: Binding(get: { Color(hex: r.c2) }, set: { v in m.updateRule(r.id) { $0.c2 = v.hexString } })) }
                    ColorPicker("High", selection: Binding(get: { Color(hex: r.c3) }, set: { v in m.updateRule(r.id) { $0.c3 = v.hexString } }))
                }.font(.fo(.caption))
            case "bar":
                ColorPicker("Bar colour", selection: Binding(get: { Color(hex: r.c3) }, set: { v in m.updateRule(r.id) { $0.c3 = v.hexString } })).font(.fo(.caption))
            default:
                HStack(spacing: 6) {
                    ForEach(formatFills, id: \.0) { n, f, c in
                        Button { m.updateRule(r.id) { $0.fill = f; $0.color = c } } label: { Text("Aa").font(.fo(size: 11, weight: .semibold)).foregroundStyle(Color(hex: c)).frame(width: 30, height: 22).background(Color(hex: f), in: .rect(cornerRadius: 5)).overlay(RoundedRectangle(cornerRadius: 5).stroke(r.fill == f ? Color.accentColor : .clear, lineWidth: 2)) }.buttonStyle(.plain).help(n)
                    }
                    Toggle("Bold", isOn: Binding(get: { r.bold }, set: { v in m.updateRule(r.id) { $0.bold = v } })).toggleStyle(.button).font(.fo(.caption).bold())
                }
            }
        }.padding(10).background(.thinMaterial, in: .rect(cornerRadius: 12))
    }
}

/// Create or edit a pivot table.
struct PivotPanel: View {
    @ObservedObject var m: SheetModel
    var editing: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var spec = PivotSpec()
    @State private var loaded = false

    var heads: [String] { m.pivotHeaders(spec) }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(editing ? "Edit pivot table" : "New pivot table").font(.fo(.title3).weight(.semibold))
            Form {
                TextField("Source range", text: $spec.source, prompt: Text("A1:D200")).onChange(of: spec.source) { _, v in spec.source = v.uppercased() }
                if heads.isEmpty { Text("The first row of the range should have a name for each column.").font(.fo(.caption)).foregroundStyle(.secondary) }
                else {
                    Picker("Rows", selection: $spec.rowField) { ForEach(Array(heads.enumerated()), id: \.offset) { Text($1).tag($0) } }
                    Picker("Columns", selection: $spec.colField) { Text("None").tag(-1); ForEach(Array(heads.enumerated()), id: \.offset) { Text($1).tag($0) } }
                    Picker("Values", selection: $spec.valueField) { ForEach(Array(heads.enumerated()), id: \.offset) { Text($1).tag($0) } }
                    Picker("Summarise by", selection: $spec.agg) { ForEach(PivotSpec.aggs, id: \.id) { Text($0.name).tag($0.id) } }
                    Toggle("Show totals", isOn: $spec.totals)
                }
            }.formStyle(.grouped).scrollDisabled(true)
            if editing { Text("The table is rebuilt from its source each time you open it, so don't type into it.").font(.fo(.caption)).foregroundStyle(.secondary) }
            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Button(editing ? "Update" : "Create pivot table") { if editing { m.updatePivot(spec) } else { m.createPivot(spec) }; dismiss() }.buttonStyle(.glassProminent).keyboardShortcut(.defaultAction).disabled(heads.isEmpty)
            }
        }
        .padding(20).frame(width: 420)
        .onAppear {
            guard !loaded else { return }; loaded = true
            if editing, let p = m.sheet.pivot { spec = p; return }
            let r = m.rect.isSingle ? (m.usedBounds().map { SelRect(c0: 0, r0: 0, c1: $0.c, r1: $0.r) } ?? m.rect) : m.rect
            spec.source = r.label; spec.sourceSheet = m.sheet.name
            let h = Pivot.headers(spec.source, values: m.values)
            spec.valueField = max(0, h.count - 1); spec.rowField = 0
        }
    }
}

extension SheetsEditorView {
    /// Shown above a pivot table: where it comes from, with refresh and edit.
    var pivotBar: some View {
        let p = m.sheet.pivot!
        let heads = m.pivotHeaders(p), agg = PivotSpec.aggs.first { $0.id == p.agg }?.name ?? "Sum"
        func h(_ i: Int) -> String { heads.indices.contains(i) ? heads[i] : "?" }
        return HStack(spacing: 10) {
            Image(systemName: "tablecells.badge.ellipsis").foregroundStyle(Color.accentColor)
            Text("Pivot of \(p.sourceSheet)!\(p.source) · rows: \(h(p.rowField))\(p.colField >= 0 ? " · columns: \(h(p.colField))" : "") · \(agg) of \(h(p.valueField))").font(.fo(.callout)).lineLimit(1)
            Spacer()
            Button("Refresh") { m.refreshPivot() }.buttonStyle(.glass)
            Button("Edit…") { pivotEditing = true }.buttonStyle(.glass)
        }
        .padding(.horizontal, 14).padding(.vertical, 8).glassEffect(.regular, in: .capsule)
    }
}
