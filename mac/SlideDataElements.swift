// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import AppKit

// Tables and charts as slide elements. Their data is a small tab- or comma-separated table kept in the element's text.

enum TableKit {
    static func rows(_ text: String) -> [[String]] {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        guard let first = lines.first else { return [] }
        let d: Character = first.contains("\t") ? "\t" : ","
        let rows = lines.map { $0.split(separator: d, omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) } }
        let w = rows.map(\.count).max() ?? 0
        return rows.map { $0 + Array(repeating: "", count: w - $0.count) }
    }
    /// Columns (after the first) whose body cells are all numbers: they line up on the right, header included.
    static func numericCols(_ rows: [[String]]) -> Set<Int> {
        guard rows.count > 1 else { return [] }
        return Set((1..<(rows[0].count)).filter { c in let b = rows.dropFirst().map { $0[c] }.filter { !$0.isEmpty }; return !b.isEmpty && b.allSatisfy(isNumber) })
    }
    static func isNumber(_ s: String) -> Bool { Double(s.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "%", with: "").replacingOccurrences(of: "$", with: "")) != nil }
    /// 0 (black) … 1 (white)
    static func luminance(_ c: Color) -> Double {
        let n = NSColor(c).usingColorSpace(.sRGB) ?? .black
        return 0.299 * Double(n.redComponent) + 0.587 * Double(n.greenComponent) + 0.114 * Double(n.blueComponent)
    }
}

struct SlideTable: View {
    let e: PEl
    let resolve: (String) -> Color
    let resolveFont: (String) -> String
    var body: some View {
        let rows = TableKit.rows(e.text), numeric = TableKit.numericCols(rows)
        let head = resolve(e.fill.isEmpty ? "accent" : e.fill), text = resolve(e.color), muted = resolve("muted")
        let headText: Color = TableKit.luminance(head) > 0.6 ? .black : .white
        if rows.isEmpty { Color.clear }
        else {
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { r, row in
                    HStack(spacing: 0) {
                        ForEach(Array(row.enumerated()), id: \.offset) { c, cell in
                            Text(cell).font(.custom(resolveFont(e.font.isEmpty ? "@body" : e.font), size: e.size).weight(r == 0 && e.bold ? .bold : .regular)).lineLimit(2).minimumScaleFactor(0.6)
                                .foregroundStyle(r == 0 ? headText : text).padding(.horizontal, 12)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: numeric.contains(c) ? .trailing : .leading)
                        }
                    }
                    .frame(height: e.h / CGFloat(rows.count))
                    .background(r == 0 ? head : (e.bullets && r % 2 == 0 ? muted.opacity(0.14) : Color.clear))
                    .overlay(alignment: .bottom) { if r > 0 && r < rows.count - 1 { Rectangle().fill(muted.opacity(0.3)).frame(height: 1) } }
                }
            }
            .frame(width: e.w, height: e.h).clipShape(.rect(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).stroke(muted.opacity(0.35), lineWidth: 1))
        }
    }
}

struct SlideChart: View {
    let e: PEl
    let resolve: (String) -> Color
    let resolveFont: (String) -> String
    var body: some View {
        let text = resolve(e.color.isEmpty ? "fg" : e.color)
        let theme: [Color] = [resolve("accent"), Color(hex: "#f6a33b"), Color(hex: "#12b76a"), Color(hex: "#d92d20"), Color(hex: "#7a3ff2"), Color(hex: "#0ba5ec"), Color(hex: "#ee46bc"), resolve("muted")]
        ChartRender(type: e.kind.isEmpty ? "bar" : e.kind, data: ChartKit.parse(e.text), legend: e.bullets, labels: e.bold, palette: e.src, textColor: text, override: e.src.isEmpty || e.src == "theme" ? theme : nil)
            .environment(\.colorScheme, TableKit.luminance(text) > 0.5 ? .dark : .light)
            .padding(6).frame(width: e.w, height: e.h)
    }
}

/// Pictures of charts for exports that can't draw them natively (PowerPoint, web pages).
enum ElementImages {
    static func png(_ e: PEl, theme: SlideTheme) -> Data? {
        MainActor.assumeIsolated {
            let view = SlideChart(e: e, resolve: { slideColor($0, theme) }, resolveFont: { slideFont($0, theme) })
            let r = ImageRenderer(content: view); r.scale = 2
            guard let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
            return rep.representation(using: .png, properties: [:])
        }
    }
    static func dataURL(_ e: PEl, theme: SlideTheme) -> String? { png(e, theme: theme).map { "data:image/png;base64," + $0.base64EncodedString() } }
}
