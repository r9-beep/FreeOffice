// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import AppKit

// Writer review tools: comments, tracked changes, footnotes, a table of contents and page setup.
//
// Marks live in the text itself as custom attributes, so they move with edits. They are saved beside the text as spans
// ({l, n, k, i}), because RTF drops attributes it doesn't know. Tracked changes, comments and footnote markers are
// drawn with temporary layout attributes, so they never touch the stored formatting.

extension NSAttributedString.Key {
    static let foComment = NSAttributedString.Key("foComment")      // Int: comment id
    static let foIns = NSAttributedString.Key("foIns")              // Int: revision id (inserted text)
    static let foDel = NSAttributedString.Key("foDel")              // Int: revision id (text marked as deleted)
    static let foNote = NSAttributedString.Key("foNote")            // Int: footnote id (the marker)
    static let foTOC = NSAttributedString.Key("foTOC")              // Int: part of the table of contents
}

struct WReply: Codable, Equatable { var author: String; var date: Double; var text: String }
struct WComment: Identifiable, Codable, Equatable {
    var id: Int; var author: String; var date: Double; var text: String
    var resolved = false; var replies: [WReply] = []
}
struct WRevision: Equatable { var author: String; var date: Double }
struct WPage: Codable, Equatable {
    var paper = "letter"                    // letter | a4
    var landscape = false
    var header = "", footer = ""            // {title} {date} {page} {pages} are filled in
    var numbers = "none"                    // none | left | center | right
    var numFormat = 0                       // 0 "3" · 1 "Page 3" · 2 "Page 3 of 12"
    var firstPage = true                    // show the header on page one
    var size: CGSize { let s = paper == "a4" ? CGSize(width: 595, height: 842) : CGSize(width: 612, height: 792); return landscape ? CGSize(width: s.height, height: s.width) : s }
    /// Width of the page on screen (96 dpi).
    var screenWidth: CGFloat { size.width / 0.75 }
}

struct WChange: Identifiable {
    var id: String { "\(kind)\(range.location)" }
    var kind: String                        // "i" inserted · "d" deleted
    var range: NSRange; var text: String; var author: String; var date: Double
}

private let authorColors: [NSColor] = [NSColor(red: 0.16, green: 0.40, blue: 0.92, alpha: 1), NSColor(red: 0.55, green: 0.25, blue: 0.85, alpha: 1), NSColor(red: 0.05, green: 0.60, blue: 0.40, alpha: 1), NSColor(red: 0.85, green: 0.45, blue: 0.05, alpha: 1)]
func authorColor(_ name: String) -> NSColor { authorColors[abs(name.hashValue) % authorColors.count] }
let revisionRed = NSColor(red: 0.84, green: 0.18, blue: 0.16, alpha: 1)

extension WriterDoc {
    var me: String { let n = NSFullUserName(); return n.isEmpty ? NSUserName() : n }
    private var allMarkKeys: [(NSAttributedString.Key, String)] { [(.foComment, "c"), (.foIns, "i"), (.foDel, "d"), (.foNote, "n"), (.foTOC, "t")] }
    var dirtyFlag: Bool { false }
    var fullLen: Int { storage?.length ?? 0 }

    // MARK: saving and loading
    func reviewJSON() -> [String: Any] {
        guard let ts = storage else { return [:] }
        var spans: [[String: Any]] = [], liveRevs = Set<Int>()
        ts.enumerateAttributes(in: NSRange(location: 0, length: ts.length)) { at, r, _ in
            for (k, c) in allMarkKeys { if let v = at[k] as? Int { spans.append(["l": r.location, "n": r.length, "k": c, "i": v]); if c == "i" || c == "d" { liveRevs.insert(v) } } }
        }
        let enc = JSONEncoder()
        var o: [String: Any] = ["marks": spans, "track": track]
        if let d = try? enc.encode(comments), let j = try? JSONSerialization.jsonObject(with: d) { o["comments"] = j }
        if let d = try? enc.encode(page), let j = try? JSONSerialization.jsonObject(with: d) { o["page"] = j }
        o["notes"] = Dictionary(uniqueKeysWithValues: notes.map { (String($0.key), $0.value) })
        o["revs"] = Dictionary(uniqueKeysWithValues: revInfo.filter { liveRevs.contains($0.key) }.map { (String($0.key), ["a": $0.value.author, "d": $0.value.date] as [String: Any]) })
        return o
    }
    func loadReview(_ o: [String: Any]) {
        initialMarks = (o["marks"] as? [[String: Any]]) ?? []
        track = (o["track"] as? Bool) ?? false
        if let j = o["comments"], let d = try? JSONSerialization.data(withJSONObject: j), let c = try? JSONDecoder().decode([WComment].self, from: d) { comments = c }
        if let j = o["page"], let d = try? JSONSerialization.data(withJSONObject: j), let p = try? JSONDecoder().decode(WPage.self, from: d) { page = p }
        if let n = o["notes"] as? [String: String] { notes = Dictionary(uniqueKeysWithValues: n.compactMap { k, v in Int(k).map { ($0, v) } }) }
        if let r = o["revs"] as? [String: [String: Any]] {
            for (k, v) in r { if let id = Int(k) { revInfo[id] = WRevision(author: (v["a"] as? String) ?? "Someone", date: (v["d"] as? Double) ?? 0) } }
        }
        let ids = comments.map(\.id) + notes.keys + revInfo.keys + initialMarks.compactMap { $0["i"] as? Int }
        nextMark = (ids.max() ?? 0) + 1
    }
    /// Puts saved marks back on the text (after it has been loaded).
    func applyMarks() {
        guard let ts = storage, !initialMarks.isEmpty else { refreshMarks(); return }
        let key: [String: NSAttributedString.Key] = ["c": .foComment, "i": .foIns, "d": .foDel, "n": .foNote, "t": .foTOC]
        for m in initialMarks {
            guard let l = m["l"] as? Int, let n = m["n"] as? Int, let i = m["i"] as? Int, let k = key[(m["k"] as? String) ?? ""], l >= 0, l + n <= ts.length else { continue }
            ts.addAttribute(k, value: i, range: NSRange(location: l, length: n))
        }
        initialMarks = []; refreshMarks()
    }

    // MARK: drawing marks
    func afterEdit() {
        if let p = pendingInsert { pendingInsert = nil; styleInserted(p) }
        markWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.renumberNotes(); self?.refreshMarks() }; markWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: w)
    }
    func refreshMarks() {
        guard let ts = storage, let lm = tv?.layoutManager else { return }
        let full = NSRange(location: 0, length: ts.length)
        for k in [NSAttributedString.Key.foregroundColor, .underlineStyle, .underlineColor, .strikethroughStyle, .strikethroughColor, .backgroundColor] { lm.removeTemporaryAttribute(k, forCharacterRange: full) }
        let open = Set(comments.filter { !$0.resolved }.map(\.id))
        ts.enumerateAttributes(in: full) { at, r, _ in
            if let id = at[.foDel] as? Int {
                lm.addTemporaryAttributes([.foregroundColor: revisionRed, .strikethroughStyle: NSUnderlineStyle.single.rawValue, .strikethroughColor: revisionRed], forCharacterRange: r); _ = id
            } else if let id = at[.foIns] as? Int {
                let c = authorColor(revInfo[id]?.author ?? me)
                lm.addTemporaryAttributes([.foregroundColor: c, .underlineStyle: NSUnderlineStyle.single.rawValue, .underlineColor: c], forCharacterRange: r)
            }
            if let c = at[.foComment] as? Int, open.contains(c) { lm.addTemporaryAttributes([.backgroundColor: NSColor(red: 1, green: 0.88, blue: 0.3, alpha: 0.38)], forCharacterRange: r) }
            if at[.foNote] != nil { lm.addTemporaryAttributes([.foregroundColor: NSColor(red: 0.16, green: 0.40, blue: 0.92, alpha: 1)], forCharacterRange: r) }
        }
        marksVersion += 1
    }

    // MARK: tracked changes
    func newRevision() -> Int { let id = nextMark; nextMark += 1; revInfo[id] = WRevision(author: me, date: Date().timeIntervalSince1970); return id }
    /// Reuses the neighbouring revision when it is mine and recent, so typing or backspacing makes one change, not one per letter.
    private func reusableRevision(_ key: NSAttributedString.Key, near locs: [Int]) -> Int? {
        guard let ts = storage else { return nil }
        for l in locs where l >= 0 && l < ts.length {
            if let id = ts.attribute(key, at: l, effectiveRange: nil) as? Int, let r = revInfo[id], r.author == me, Date().timeIntervalSince1970 - r.date < 90 { return id }
        }
        return nil
    }
    /// Called before an edit. When tracking is on, deletions become marks and insertions are tagged afterwards. Returns true if the edit was handled here.
    func trackEdit(_ tv: NSTextView, _ r: NSRange, _ s: String?) -> Bool {
        guard !applyingRevision, let s = s else { return false }
        if r.length == 0 { if !s.isEmpty { pendingInsert = NSRange(location: r.location, length: (s as NSString).length) }; return false }
        guard track, let ts = tv.textStorage else { return false }
        var real: [NSRange] = [], mark: [NSRange] = []
        ts.enumerateAttributes(in: r) { at, rr, _ in
            if at[.foDel] != nil { return }
            if let i = at[.foIns] as? Int, revInfo[i]?.author == me { real.append(rr) } else { mark.append(rr) }
        }
        let id = reusableRevision(.foDel, near: [r.location - 1, NSMaxRange(r)]) ?? newRevision()
        applyingRevision = true
        if !mark.isEmpty { edit(r) { st in for m in mark { st.addAttribute(.foDel, value: id, range: m) } } }
        var removed = 0, removedBefore = 0
        for rr in real.reversed() {
            if tv.shouldChangeText(in: rr, replacementString: "") { ts.replaceCharacters(in: rr, with: ""); tv.didChangeText(); removed += rr.length; if NSMaxRange(rr) <= r.location + r.length { removedBefore += rr.length } }
        }
        applyingRevision = false
        let end = NSMaxRange(r) - removed
        if s.isEmpty {
            let forward = NSApp.currentEvent?.keyCode == 117
            tv.setSelectedRange(NSRange(location: forward ? max(0, end) : max(0, r.location), length: 0))
        } else {
            tv.setSelectedRange(NSRange(location: max(0, end), length: 0))
            tv.insertText(s, replacementRange: NSRange(location: max(0, end), length: 0))
        }
        _ = removedBefore
        return true
    }
    /// Tags freshly inserted text: a tracked insertion when tracking, and never inherits marks from its neighbours.
    func styleInserted(_ p: NSRange) {
        guard let ts = storage, p.length > 0, NSMaxRange(p) <= ts.length else { return }
        applyingRevision = true; defer { applyingRevision = false }
        ts.beginEditing()
        for k in [NSAttributedString.Key.foDel, .foNote, .foTOC] { ts.removeAttribute(k, range: p) }
        if track {
            let id = reusableRevision(.foIns, near: [p.location - 1]) ?? newRevision()
            ts.addAttribute(.foIns, value: id, range: p)
        } else { ts.removeAttribute(.foIns, range: p) }
        ts.endEditing()
    }
    /// Text typed straight after a footnote marker shouldn't turn into a tiny superscript.
    func fixTypingAfterMarker() {
        guard let tv = tv, let ts = tv.textStorage else { return }
        let r = tv.selectedRange(); guard r.length == 0, r.location > 0, r.location <= ts.length else { return }
        guard ts.attribute(.foNote, at: r.location - 1, effectiveRange: nil) != nil, r.location >= ts.length || ts.attribute(.foNote, at: r.location, effectiveRange: nil) == nil else { return }
        var ta = tv.typingAttributes; ta[.foNote] = nil; ta[.baselineOffset] = nil
        let size = (r.location < ts.length ? (ts.attribute(.font, at: r.location, effectiveRange: nil) as? NSFont)?.pointSize : nil) ?? 16
        if let f = ta[.font] as? NSFont { ta[.font] = NSFontManager.shared.convert(f, toSize: size) }
        tv.typingAttributes = ta
    }

    /// The tracked changes in the document, with neighbouring ones from the same person merged.
    func changes() -> [WChange] {
        guard let ts = storage, ts.length > 0 else { return [] }
        var out: [WChange] = []
        ts.enumerateAttributes(in: NSRange(location: 0, length: ts.length)) { at, r, _ in
            for (key, kind) in [(NSAttributedString.Key.foIns, "i"), (.foDel, "d")] {
                guard let id = at[key] as? Int else { continue }
                let info = revInfo[id] ?? WRevision(author: "Someone", date: 0)
                let text = (ts.string as NSString).substring(with: r)
                if let last = out.last, last.kind == kind, NSMaxRange(last.range) == r.location, last.author == info.author { out[out.count - 1].range.length += r.length; out[out.count - 1].text += text }
                else { out.append(WChange(kind: kind, range: r, text: text, author: info.author, date: info.date)) }
            }
        }
        return out
    }
    /// Accepts or rejects every tracked change inside `span`.
    func resolveChanges(in span: NSRange, accept: Bool) {
        guard let tv = tv, let ts = tv.textStorage, span.length > 0 else { return }
        var hit: [(NSRange, String)] = []
        ts.enumerateAttributes(in: span) { at, r, _ in
            if at[.foIns] != nil { hit.append((r, "i")) } else if at[.foDel] != nil { hit.append((r, "d")) }
        }
        guard let first = hit.first?.0, let last = hit.last?.0 else { return }
        let u = NSRange(location: first.location, length: NSMaxRange(last) - first.location)
        let sub = NSMutableAttributedString(attributedString: ts.attributedSubstring(from: u))
        for (r, kind) in hit.reversed() {
            let local = NSRange(location: r.location - u.location, length: r.length)
            let drop = (kind == "i") != accept                    // accept insertion / reject deletion keeps text; the others remove it
            if drop { sub.deleteCharacters(in: local) }
            else { sub.removeAttribute(kind == "i" ? .foIns : .foDel, range: local) }
        }
        replaceUndoable(u, with: sub)
    }
    /// Replaces a span, keeping every attribute exactly, as one undoable step (the text view's own insert would re-style it).
    func replaceUndoable(_ r: NSRange, with new: NSAttributedString) {
        guard let tv = tv, let ts = tv.textStorage, NSMaxRange(r) <= ts.length else { return }
        let old = ts.attributedSubstring(from: r)
        applyingRevision = true
        ts.replaceCharacters(in: r, with: new)
        tv.didChangeText()
        applyingRevision = false
        let nr = NSRange(location: r.location, length: new.length)
        tv.undoManager?.registerUndo(withTarget: self) { d in d.replaceUndoable(nr, with: old) }
    }
    func resolveAll(accept: Bool) { resolveChanges(in: NSRange(location: 0, length: fullLen), accept: accept) }
    func resolveSelection(accept: Bool) {
        guard let tv = tv else { return }
        var r = tv.selectedRange()
        if r.length == 0 { r = NSRange(location: max(0, r.location - 1), length: min(2, fullLen)) }        // a change next to the cursor
        resolveChanges(in: r, accept: accept)
    }
    func jumpToChange(forward: Bool) {
        guard let tv = tv else { return }
        let all = changes(); guard !all.isEmpty else { return }
        let loc = tv.selectedRange().location
        let target = forward ? (all.first { $0.range.location > loc } ?? all[0]) : (all.last { $0.range.location < loc } ?? all[all.count - 1])
        tv.setSelectedRange(target.range); tv.scrollRangeToVisible(target.range)
    }

    // MARK: comments
    func commentRange(_ id: Int) -> NSRange? {
        guard let ts = storage, ts.length > 0 else { return nil }
        var found: NSRange?
        ts.enumerateAttribute(.foComment, in: NSRange(location: 0, length: ts.length)) { v, r, _ in
            if (v as? Int) == id { found = found.map { NSUnionRange($0, r) } ?? r }
        }
        return found
    }
    func startComment() {
        guard let tv = tv, let ts = tv.textStorage else { return }
        var r = tv.selectedRange()
        if r.length == 0 && ts.length > 0 {                                  // no selection: comment on the word at the cursor
            let ns = ts.string as NSString, loc = min(r.location, ns.length - 1)
            var a = loc, b = loc
            func word(_ i: Int) -> Bool { let c = ns.character(at: i); return CharacterSet.alphanumerics.contains(UnicodeScalar(c) ?? " ") }
            while a > 0, word(a - 1) { a -= 1 }; while b < ns.length, word(b) { b += 1 }
            r = b > a ? NSRange(location: a, length: b - a) : NSRange(location: loc, length: 1)
        }
        guard r.length > 0 else { return }
        draftRange = r; panelOpen = true; panelTab = 0
    }
    func addComment(_ text: String) {
        guard let r = draftRange, let ts = storage, NSMaxRange(r) <= ts.length else { draftRange = nil; return }
        let id = nextMark; nextMark += 1
        comments.append(WComment(id: id, author: me, date: Date().timeIntervalSince1970, text: text))
        if let tv = tv, tv.shouldChangeText(in: r, replacementString: nil) { ts.addAttribute(.foComment, value: id, range: r); tv.didChangeText() }
        draftRange = nil; refreshMarks()
    }
    func deleteComment(_ id: Int) {
        if let r = commentRange(id), let tv = tv, let ts = storage, tv.shouldChangeText(in: r, replacementString: nil) { ts.removeAttribute(.foComment, range: r); tv.didChangeText() }
        comments.removeAll { $0.id == id }; refreshMarks()
    }
    func select(comment id: Int) { if let r = commentRange(id), let tv = tv { tv.setSelectedRange(r); tv.scrollRangeToVisible(r); tv.window?.makeFirstResponder(tv) } }
    func quote(of id: Int) -> String { commentRange(id).flatMap { r in (storage?.string as NSString?)?.substring(with: r) } ?? "" }

    // MARK: footnotes
    func footnoteMarkers() -> [(id: Int, range: NSRange)] {
        guard let ts = storage, ts.length > 0 else { return [] }
        var out: [(Int, NSRange)] = []
        ts.enumerateAttribute(.foNote, in: NSRange(location: 0, length: ts.length)) { v, r, _ in if let id = v as? Int { out.append((id, r)) } }
        return out
    }
    func insertFootnote() {
        guard let tv = tv, let ts = tv.textStorage else { return }
        let id = nextMark; nextMark += 1
        let count = footnoteMarkers().count + 1
        let size = ((tv.typingAttributes[.font] as? NSFont)?.pointSize ?? 16) * 0.7
        let f = NSFontManager.shared.convert((tv.typingAttributes[.font] as? NSFont) ?? Self.base, toSize: size)
        let m = NSAttributedString(string: "\(count)", attributes: [.font: f, .baselineOffset: size * 0.5, .foNote: id, .foregroundColor: NSColor.black])
        let r = NSRange(location: min(tv.selectedRange().upperBound, ts.length), length: 0)
        notes[id] = ""
        applyingRevision = true
        tv.insertText(m, replacementRange: r)
        applyingRevision = false
        if track { styleInserted(NSRange(location: r.location, length: m.length)); ts.addAttribute(.foNote, value: id, range: NSRange(location: r.location, length: m.length)) }
        panelOpen = true; panelTab = 2; renumberNotes()
    }
    /// Keeps the numbers on the markers in order.
    func renumberNotes() {
        guard let tv = tv, let ts = tv.textStorage else { return }
        let ms = footnoteMarkers(); var changed = false
        for (n, m) in ms.enumerated().reversed() where (ts.string as NSString).substring(with: m.range) != "\(n + 1)" {
            applyingRevision = true
            ts.replaceCharacters(in: m.range, with: NSAttributedString(string: "\(n + 1)", attributes: ts.attributes(at: m.range.location, effectiveRange: nil)))
            applyingRevision = false; changed = true
        }
        if changed { markWork?.cancel(); refreshMarks() }
        let live = Set(ms.map(\.id)); for k in notes.keys where !live.contains(k) { notes[k] = nil }
    }
    func jumpToNote(_ id: Int) { if let m = footnoteMarkers().first(where: { $0.id == id }), let tv = tv { tv.setSelectedRange(m.range); tv.scrollRangeToVisible(m.range); tv.window?.makeFirstResponder(tv) } }
    func deleteNote(_ id: Int) {
        guard let m = footnoteMarkers().first(where: { $0.id == id }), let tv = tv, let ts = tv.textStorage else { return }
        applyingRevision = true
        if tv.shouldChangeText(in: m.range, replacementString: "") { ts.replaceCharacters(in: m.range, with: ""); tv.didChangeText() }
        applyingRevision = false; notes[id] = nil; renumberNotes()
    }
    /// Footnote text in marker order, for exports that put notes at the end.
    func orderedNotes() -> [(n: Int, text: String)] { footnoteMarkers().enumerated().map { ($0.offset + 1, notes[$0.element.id] ?? "") } }

    // MARK: table of contents
    func tocRange() -> NSRange? {
        guard let ts = storage, ts.length > 0 else { return nil }
        var u: NSRange?
        ts.enumerateAttribute(.foTOC, in: NSRange(location: 0, length: ts.length)) { v, r, _ in if v != nil { u = u.map { NSUnionRange($0, r) } ?? r } }
        return u
    }
    func tocText(pages: [String: Int]? = nil) -> NSAttributedString {
        let out = NSMutableAttributedString(), fm = NSFontManager.shared
        let titleFont = fm.convert(fm.convert(Self.base, toSize: 18), toHaveTrait: .boldFontMask)
        out.append(NSAttributedString(string: "Contents\n", attributes: [.font: titleFont, .foregroundColor: NSColor.black, .foTOC: 1]))
        for (n, item) in outline.enumerated() {
            let ps = NSMutableParagraphStyle(); ps.firstLineHeadIndent = CGFloat(item.level - 1) * 18; ps.headIndent = ps.firstLineHeadIndent; ps.paragraphSpacing = n == outline.count - 1 ? 16 : 3
            var title = item.title
            if let p = pages?[item.title] { title += "\t\(p)"; ps.tabStops = [NSTextTab(textAlignment: .right, location: 620)] }
            var at: [NSAttributedString.Key: Any] = [.font: fm.convert(Self.base, toSize: 15), .foregroundColor: NSColor.black, .paragraphStyle: ps, .foTOC: 1]
            if let u = URL(string: "fotoc://" + (item.title.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")) { at[.link] = u }
            out.append(NSAttributedString(string: title + "\n", attributes: at))
        }
        if outline.isEmpty { out.append(NSAttributedString(string: "Add headings (Style → Heading 1–3) and they will be listed here.\n", attributes: [.font: fm.convert(fm.convert(Self.base, toSize: 14), toHaveTrait: .italicFontMask), .foregroundColor: NSColor.gray, .foTOC: 1])) }
        return out
    }
    /// Inserts a table of contents at the cursor, or refreshes the one already there.
    func insertTOC() {
        guard let tv = tv, let ts = tv.textStorage else { return }
        computeOutline()
        let text = tocText()
        applyingRevision = true; defer { applyingRevision = false }
        if let r = tocRange() { if tv.shouldChangeText(in: r, replacementString: text.string) { ts.replaceCharacters(in: r, with: text); tv.didChangeText() } }
        else {
            var loc = min(tv.selectedRange().location, ts.length); let ns = ts.string as NSString
            if loc > 0, loc <= ns.length, ns.character(at: loc - 1) != 10 { loc = ns.paragraphRange(for: NSRange(location: loc, length: 0)).location }
            if tv.shouldChangeText(in: NSRange(location: loc, length: 0), replacementString: text.string) { ts.insert(text, at: loc); tv.didChangeText() }
        }
    }
    func jumpToHeading(_ u: URL) {
        let t = (u.host ?? "").removingPercentEncoding ?? ""
        computeOutline()
        if let i = outline.first(where: { $0.title == t }) { jump(to: i.location) }
    }
    func pageChanged() { dirty = true; scheduleSave(); objectWillChange.send() }
    func insertPageBreak() {
        guard let tv = tv else { return }
        tv.insertText(NSAttributedString(string: "\u{000C}", attributes: [.font: Self.base, .foregroundColor: NSColor.black]), replacementRange: tv.selectedRange())
    }
}

// MARK: - The Review panel

struct ReviewPanel: View {
    @ObservedObject var doc: WriterDoc
    @State private var draft = ""
    @State private var reply: [Int: String] = [:]

    func when(_ t: Double) -> String { t == 0 ? "" : Date(timeIntervalSince1970: t).formatted(.dateTime.day().month().hour().minute()) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Review", systemImage: "text.bubble").font(.fo(.headline))
                Spacer()
                Button { doc.panelOpen = false } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain)
            }
            Picker("", selection: $doc.panelTab) {
                Text("Comments").tag(0); Text("Changes").tag(1); Text("Notes").tag(2)
            }.pickerStyle(.segmented).labelsHidden()
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    switch doc.panelTab { case 0: comments; case 1: changes; default: notes }
                }.padding(.bottom, 10)
            }
        }
        .id(doc.marksVersion)
        .padding(14).frame(width: 300).frame(maxHeight: .infinity, alignment: .top).glassEffect(.regular, in: .rect(cornerRadius: 20))
    }

    @ViewBuilder var comments: some View {
        if doc.draftRange != nil {
            VStack(alignment: .leading, spacing: 6) {
                Text("New comment").font(.fo(.caption).weight(.semibold)).foregroundStyle(.secondary)
                TextEditor(text: $draft).font(.fo(.callout)).frame(height: 70).scrollContentBackground(.hidden).padding(4).background(.thinMaterial, in: .rect(cornerRadius: 8))
                HStack {
                    Button("Cancel") { draft = ""; doc.draftRange = nil }.buttonStyle(.plain).foregroundStyle(.secondary)
                    Spacer()
                    Button("Comment") { doc.addComment(draft.trimmingCharacters(in: .whitespacesAndNewlines)); draft = "" }.buttonStyle(.glass).disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
                }.font(.fo(.callout))
            }.padding(10).background(Color.accentColor.opacity(0.1), in: .rect(cornerRadius: 12))
        }
        if doc.comments.isEmpty && doc.draftRange == nil {
            Text("Select some text and choose Review ▸ New comment to start a conversation about it.").font(.fo(.caption)).foregroundStyle(.secondary)
        }
        ForEach(doc.comments.sorted { (doc.commentRange($0.id)?.location ?? 0) < (doc.commentRange($1.id)?.location ?? 0) }) { c in card(c) }
    }
    func card(_ c: WComment) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            let q = doc.quote(of: c.id)
            if !q.isEmpty { Text("“\(q)”").font(.fo(.caption)).foregroundStyle(.secondary).lineLimit(2) }
            HStack(spacing: 6) {
                Circle().fill(Color(nsColor: authorColor(c.author))).frame(width: 8, height: 8)
                Text(c.author).font(.fo(.caption).weight(.semibold)); Text(when(c.date)).font(.fo(.caption)).foregroundStyle(.secondary)
                Spacer()
                Button { toggle(c.id) } label: { Image(systemName: c.resolved ? "arrow.uturn.backward.circle" : "checkmark.circle") }.help(c.resolved ? "Reopen" : "Resolve")
                Button { doc.deleteComment(c.id) } label: { Image(systemName: "trash") }.help("Delete")
            }.buttonStyle(.plain)
            Text(c.text).font(.fo(.callout)).fixedSize(horizontal: false, vertical: true).foregroundStyle(c.resolved ? .secondary : .primary)
            ForEach(Array(c.replies.enumerated()), id: \.offset) { _, r in
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(r.author) · \(when(r.date))").font(.fo(.caption2)).foregroundStyle(.secondary)
                    Text(r.text).font(.fo(.callout)).fixedSize(horizontal: false, vertical: true)
                }.padding(.leading, 12)
            }
            HStack {
                TextField("Reply…", text: Binding(get: { reply[c.id] ?? "" }, set: { reply[c.id] = $0 })).textFieldStyle(.roundedBorder).font(.fo(.caption))
                    .onSubmit { send(c.id) }
            }
        }
        .padding(10).background(.thinMaterial.opacity(c.resolved ? 0.5 : 1), in: .rect(cornerRadius: 12))
        .contentShape(.rect).onTapGesture { doc.select(comment: c.id) }
    }
    func toggle(_ id: Int) { if let i = doc.comments.firstIndex(where: { $0.id == id }) { doc.comments[i].resolved.toggle(); doc.refreshMarks() } }
    func send(_ id: Int) {
        let t = (reply[id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines); guard !t.isEmpty, let i = doc.comments.firstIndex(where: { $0.id == id }) else { return }
        doc.comments[i].replies.append(WReply(author: doc.me, date: Date().timeIntervalSince1970, text: t)); reply[id] = ""
    }

    @ViewBuilder var changes: some View {
        Toggle(isOn: $doc.track) { Label("Track changes", systemImage: "pencil.line") }.toggleStyle(.switch).font(.fo(.callout))
        let list = doc.changes()
        HStack {
            Button("Accept all") { doc.resolveAll(accept: true) }.disabled(list.isEmpty)
            Button("Reject all") { doc.resolveAll(accept: false) }.disabled(list.isEmpty)
        }.buttonStyle(.glass).font(.fo(.callout))
        if list.isEmpty { Text("No tracked changes. Turn tracking on and your edits appear here for review.").font(.fo(.caption)).foregroundStyle(.secondary) }
        ForEach(list) { c in
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Image(systemName: c.kind == "i" ? "plus.circle.fill" : "minus.circle.fill").foregroundStyle(c.kind == "i" ? Color(nsColor: authorColor(c.author)) : Color(nsColor: revisionRed))
                    Text(c.kind == "i" ? "Added" : "Deleted").font(.fo(.caption).weight(.semibold)); Text("\(c.author) · \(when(c.date))").font(.fo(.caption)).foregroundStyle(.secondary).lineLimit(1)
                }
                Text(c.text.replacingOccurrences(of: "\n", with: "↵")).font(.fo(.callout)).lineLimit(3).strikethrough(c.kind == "d")
                HStack {
                    Button("Accept") { doc.resolveChanges(in: c.range, accept: true) }
                    Button("Reject") { doc.resolveChanges(in: c.range, accept: false) }
                }.buttonStyle(.glass).font(.fo(.caption))
            }
            .padding(10).background(.thinMaterial, in: .rect(cornerRadius: 12)).contentShape(.rect)
            .onTapGesture { if let tv = doc.tv { tv.setSelectedRange(c.range); tv.scrollRangeToVisible(c.range) } }
        }
    }

    @ViewBuilder var notes: some View {
        Button { doc.insertFootnote() } label: { Label("Add footnote at cursor", systemImage: "plus.circle").frame(maxWidth: .infinity) }.buttonStyle(.glass).font(.fo(.callout))
        let ms = doc.footnoteMarkers()
        if ms.isEmpty { Text("Footnotes appear as small numbers in the text. Their notes are listed here, and printed at the end (as real footnotes in Word).").font(.fo(.caption)).foregroundStyle(.secondary) }
        ForEach(Array(ms.enumerated()), id: \.element.id) { n, m in
            HStack(alignment: .top, spacing: 8) {
                Button { doc.jumpToNote(m.id) } label: { Text("\(n + 1)").font(.fo(.caption).weight(.bold)).foregroundStyle(.white).frame(width: 20, height: 20).background(Color.accentColor, in: .circle) }.buttonStyle(.plain)
                TextField("Footnote text", text: Binding(get: { doc.notes[m.id] ?? "" }, set: { doc.notes[m.id] = $0; doc.scheduleSave() }), axis: .vertical).textFieldStyle(.roundedBorder).font(.fo(.callout))
                Button { doc.deleteNote(m.id) } label: { Image(systemName: "trash") }.buttonStyle(.plain)
            }
        }
    }
}

// MARK: - Page setup

struct PageSetupSheet: View {
    @ObservedObject var doc: WriterDoc
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Page setup").font(.fo(.title3).weight(.semibold))
            Form {
                Picker("Paper", selection: $doc.page.paper) { Text("US Letter").tag("letter"); Text("A4").tag("a4") }
                Picker("Orientation", selection: $doc.page.landscape) { Text("Portrait").tag(false); Text("Landscape").tag(true) }
                Picker("Margins", selection: Binding(get: { doc.margin }, set: { doc.setMargin($0) })) { Text("Narrow").tag(0); Text("Normal").tag(1); Text("Wide").tag(2) }
                Section("Header and footer") {
                    TextField("Header", text: $doc.page.header, prompt: Text("e.g. {title}"))
                    TextField("Footer", text: $doc.page.footer, prompt: Text("e.g. Confidential · {date}"))
                    Toggle("Show header on the first page", isOn: $doc.page.firstPage)
                    Picker("Page numbers", selection: $doc.page.numbers) { Text("None").tag("none"); Text("Left").tag("left"); Text("Centre").tag("center"); Text("Right").tag("right") }
                    Picker("Format", selection: $doc.page.numFormat) { Text("3").tag(0); Text("Page 3").tag(1); Text("Page 3 of 12").tag(2) }.disabled(doc.page.numbers == "none")
                }
            }.formStyle(.grouped).scrollDisabled(true)
            Text("Used for PDF, printing and Word export. You can use {title}, {date}, {page} and {pages}.").font(.fo(.caption)).foregroundStyle(.secondary)
            HStack { Spacer(); Button("Done") { doc.scheduleSave(); doc.pageChanged(); dismiss() }.buttonStyle(.glassProminent).keyboardShortcut(.defaultAction) }
        }.padding(20).frame(width: 440)
    }
}
