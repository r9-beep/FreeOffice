// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import AppKit

// FreeOffice 3.0 everyday features: Go to Anything (⇧⌘P) with search across every document, version history,
// a now-playing mini player, and the keyboard shortcut sheet.

// MARK: - Search across documents

/// Pulls the readable text out of a document, whatever app it belongs to.
enum DocText {
    static func extract(_ data: Data) -> String {
        guard let o = try? JSONSerialization.jsonObject(with: data) else { return "" }
        var out: [String] = []
        func walk(_ v: Any, key: String = "") {
            switch v {
            case let s as String:
                if key == "html" { out.append(stripTags(s)); return }
                if s.count < 3 || s.count > 6000 || s.hasPrefix("data:") { return }
                if s.count > 120 && !s.contains(" ") { return }                       // base64 and other blobs
                if ["id", "type", "kind", "font", "color", "fill", "stroke", "fill2", "role", "theme", "bg", "src", "rtf", "rtfd", "anim", "atrig", "valign", "align"].contains(key) { return }
                out.append(s)
            case let a as [Any]: for x in a { walk(x, key: key) }
            case let d as [String: Any]: for (k, x) in d { walk(x, key: k) }
            default: break
            }
        }
        walk(o)
        return out.joined(separator: " \n")
    }
    static func stripTags(_ h: String) -> String {
        var s = h.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        for (a, b) in [("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " "), ("&quot;", "\"")] { s = s.replacingOccurrences(of: a, with: b) }
        return s.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }
    static func title(_ data: Data) -> String { ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["title"] as? String ?? "" }
    /// A short stretch of text around the first match.
    static func snippet(_ text: String, _ q: String) -> String? {
        guard let r = text.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) else { return nil }
        let a = text.index(r.lowerBound, offsetBy: -44, limitedBy: text.startIndex) ?? text.startIndex
        let b = text.index(r.upperBound, offsetBy: 70, limitedBy: text.endIndex) ?? text.endIndex
        let s = String(text[a..<b]).components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        return (a > text.startIndex ? "…" : "") + s + (b < text.endIndex ? "…" : "")
    }
}

/// A cached text index of every document, rebuilt in the background when the palette opens.
final class ContentIndex: ObservableObject {
    struct Entry { let key: String; let mod: Date; let text: String }
    @Published private(set) var ready = false
    private var cache: [String: Entry] = [:]
    private let queue = DispatchQueue(label: "freeoffice.index", qos: .userInitiated)

    func refresh(_ files: [FileEntry], storage: Storage) {
        let items = files.map { ($0.id, "office:\($0.app.key):\($0.docId)", $0.modified) }
        queue.async { [weak self] in
            guard let self = self else { return }
            var next: [String: Entry] = [:]
            for (id, key, mod) in items {
                if let c = self.cache[id], c.mod == mod { next[id] = c; continue }
                if let url = storage.fileFor(key), let d = try? Data(contentsOf: url) { next[id] = Entry(key: key, mod: mod, text: DocText.extract(d)) }
            }
            DispatchQueue.main.async { self.cache = next; self.ready = true; self.objectWillChange.send() }
        }
    }
    func search(_ q: String, limit: Int = 8) -> [(id: String, snippet: String)] {
        guard q.count >= 2 else { return [] }
        var out: [(String, String)] = []
        for (id, e) in cache { if let s = DocText.snippet(e.text, q) { out.append((id, s)) } }
        return Array(out.sorted { $0.0 < $1.0 }.prefix(limit)).map { (id: $0.0, snippet: $0.1) }
    }
}

// MARK: - Go to Anything

struct PaletteItem: Identifiable {
    let id: String
    var symbol: String
    var title: String
    var subtitle = ""
    var section: String
    var tint: Color = .accentColor
    var run: () -> Void
}

enum Palette {
    /// 0 = no match; higher is better. Every word of the query must appear.
    static func score(_ q: String, _ title: String, _ sub: String = "") -> Int {
        let words = q.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return 1 }
        let t = title.lowercased(), s = sub.lowercased()
        var total = 0
        for w in words {
            if t.hasPrefix(w) { total += 6 }
            else if t.contains(" " + w) { total += 4 }
            else if t.contains(w) { total += 3 }
            else if s.contains(w) { total += 1 }
            else { return 0 }
        }
        return total
    }
    @MainActor static func commands(_ m: Model) -> [PaletteItem] {
        var out: [PaletteItem] = []
        func add(_ id: String, _ sym: String, _ title: String, _ sub: String = "", tint: Color = .accentColor, run: @escaping () -> Void) { out.append(PaletteItem(id: id, symbol: sym, title: title, subtitle: sub, section: "Commands", tint: tint, run: run)) }
        for a in m.visibleApps { add("new-\(a.key)", a.symbol, "New \(a.one)", a.name, tint: a.tint) { m.open(a) } }
        for t in allTemplates where m.visibleApps.contains(where: { $0.key == t.appKey }) { add("tpl-\(t.id)", "sparkles.rectangle.stack", t.name, "New \(t.app.name) from template", tint: t.app.tint) { m.create(from: t) } }
        add("home", "house.fill", "Home", "Go to the launcher", tint: .indigo) { m.goHome() }
        add("cloud", "icloud.fill", "FreeOffice Cloud", "Sync folder and status", tint: .blue) { m.openCloud() }
        add("updates", "arrow.down.circle.fill", "Updates", "See what's new", tint: .green) { m.openUpdates() }
        add("check", "arrow.clockwise", "Check for updates", "", tint: .green) { m.openUpdates(); m.updater.check() }
        add("learn", "graduationcap.fill", "Learn", "Guides for every app", tint: .orange) { m.openLearn(nil) }
        for a in m.visibleApps { add("learn-\(a.key)", "graduationcap", "Learn \(a.name)", "Tutorial", tint: .orange) { m.openLearn(a.key) } }
        for t in AppTheme.allCases { add("theme-\(t.rawValue)", "paintpalette", "Theme: \(t.name)", "Appearance") { m.storage.theme = t } }
        add("newtab", "plus.square", "New tab", "⌘T") { m.newTab() }
        add("closetab", "xmark.square", "Close tab", "⌘W") { m.closeCurrent() }
        add("nexttab", "arrow.right.square", "Next tab", "⇧⌘]") { m.step(1) }
        add("prevtab", "arrow.left.square", "Previous tab", "⇧⌘[") { m.step(-1) }
        add("finder", "folder", "Show files in Finder", "") { m.revealStore() }
        add("shortcuts", "keyboard", "Keyboard shortcuts", "⌘/") { m.shortcutsOpen = true }
        if case .doc(let k, let id)? = m.current?.kind {
            add("versions", "clock.arrow.circlepath", "Version history", "Restore an earlier version of this document", tint: .purple) { m.openVersions(app: k, doc: id) }
            if k == "writer" { add("focus", "rectangle.center.inset.filled", "Focus mode", "Just the page", tint: .blue) { m.current?.onFormat?("focus") } }
            if k == "writer" { add("review", "text.bubble", "Show review panel", "Comments, changes, notes", tint: .blue) { m.current?.onFormat?("review") } }
        }
        if m.player.info != nil {
            add("pp", "playpause.fill", "Play / pause music", m.player.info?.title ?? "", tint: .pink) { m.player.playPause() }
            add("next", "forward.fill", "Next track", "", tint: .pink) { m.player.next() }
            add("prev", "backward.fill", "Previous track", "", tint: .pink) { m.player.previous() }
        }
        add("player", "music.note", UserDefaults.standard.bool(forKey: "foHidePlayer") ? "Show music player" : "Hide music player", "Spotify and Apple Music", tint: .pink) { UserDefaults.standard.set(!UserDefaults.standard.bool(forKey: "foHidePlayer"), forKey: "foHidePlayer"); m.player.objectWillChange.send() }
        return out
    }
    @MainActor static func results(_ m: Model, query q: String) -> [PaletteItem] {
        let query = q.trimmingCharacters(in: .whitespaces)
        var out: [PaletteItem] = []
        let docs = m.files.compactMap { f -> (Int, PaletteItem)? in
            let s = score(query, f.title, f.app.name); guard s > 0 else { return nil }
            return (s, PaletteItem(id: "doc-\(f.id)", symbol: f.app.symbol, title: f.title, subtitle: "\(f.app.name) · " + f.modified.formatted(.relative(presentation: .named)), section: "Documents", tint: f.app.tint) { m.open(f.app, doc: f.docId) })
        }
        let cmds = commands(m).compactMap { c -> (Int, PaletteItem)? in let s = score(query, c.title, c.subtitle); return s > 0 ? (s, c) : nil }
        if query.isEmpty {
            out = m.files.prefix(5).map { f in PaletteItem(id: "doc-\(f.id)", symbol: f.app.symbol, title: f.title, subtitle: "\(f.app.name) · " + f.modified.formatted(.relative(presentation: .named)), section: "Recent", tint: f.app.tint) { m.open(f.app, doc: f.docId) } }
            out += cmds.prefix(9).map(\.1)
            return out
        }
        out += docs.sorted { $0.0 > $1.0 }.prefix(6).map(\.1)
        out += cmds.sorted { $0.0 > $1.0 }.prefix(7).map(\.1)
        let titled = Set(out.map(\.id))
        for hit in m.index.search(query) where !titled.contains("doc-\(hit.id)") {
            if let f = m.files.first(where: { $0.id == hit.id }) {
                out.append(PaletteItem(id: "hit-\(f.id)", symbol: "text.magnifyingglass", title: f.title, subtitle: hit.snippet, section: "Found in documents", tint: f.app.tint) { m.open(f.app, doc: f.docId) })
            }
        }
        return out
    }
}

struct PaletteView: View {
    @EnvironmentObject var m: Model
    @ObservedObject var index: ContentIndex
    @State private var query = ""
    @State private var sel = 0
    @FocusState private var focused: Bool

    var items: [PaletteItem] { Palette.results(m, query: query) }
    func go(_ i: PaletteItem) { m.paletteOpen = false; DispatchQueue.main.async { i.run() } }

    var body: some View {
        let list = items
        ZStack(alignment: .top) {
            Color.black.opacity(0.28).ignoresSafeArea().onTapGesture { m.paletteOpen = false }
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Go to anything — documents, commands, or text inside your files", text: $query).textFieldStyle(.plain).font(.fo(size: 17)).focused($focused)
                        .onSubmit { if list.indices.contains(sel) { go(list[sel]) } }
                        .onKeyPress(.downArrow) { sel = min(sel + 1, max(list.count - 1, 0)); return .handled }
                        .onKeyPress(.upArrow) { sel = max(sel - 1, 0); return .handled }
                        .onKeyPress(.escape) { m.paletteOpen = false; return .handled }
                    if !index.ready { ProgressView().controlSize(.small) }
                }.padding(.horizontal, 18).padding(.vertical, 14)
                Divider()
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(list.enumerated()), id: \.element.id) { n, item in
                                if n == 0 || list[n - 1].section != item.section { Text(item.section.uppercased()).font(.fo(.caption2).weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 18).padding(.top, 10).padding(.bottom, 2) }
                                row(item, selected: n == sel).id(n).onTapGesture { go(item) }
                            }
                            if list.isEmpty { Text("Nothing found").foregroundStyle(.secondary).padding(24).frame(maxWidth: .infinity) }
                        }.padding(.vertical, 6)
                    }
                    .frame(maxHeight: 420)
                    .onChange(of: sel) { _, n in withAnimation(.none) { proxy.scrollTo(n) } }
                }
                Divider()
                HStack(spacing: 14) { hint("↑↓", "move"); hint("↩", "open"); hint("esc", "close"); Spacer(); Text("⇧⌘P").font(.fo(.caption)).foregroundStyle(.tertiary) }.padding(.horizontal, 18).padding(.vertical, 8)
            }
            .frame(width: 620).glassEffect(.regular, in: .rect(cornerRadius: 22)).shadow(color: .black.opacity(0.3), radius: 30, y: 12).padding(.top, 90)
        }
        .onAppear { focused = true; query = ""; sel = 0 }
        .onChange(of: query) { _, _ in sel = 0 }
    }
    func hint(_ k: String, _ t: String) -> some View { HStack(spacing: 5) { Text(k).font(.fo(.caption).weight(.semibold)).padding(.horizontal, 6).padding(.vertical, 1).background(.quaternary, in: .rect(cornerRadius: 4)); Text(t).font(.fo(.caption)).foregroundStyle(.secondary) } }
    func row(_ i: PaletteItem, selected: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: i.symbol).font(.system(size: 15)).foregroundStyle(i.tint).frame(width: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(i.title).font(.fo(.body)).lineLimit(1)
                if !i.subtitle.isEmpty { Text(i.subtitle).font(.fo(.caption)).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer()
        }
        .padding(.horizontal, 14).padding(.vertical, 7).contentShape(.rect)
        .background(selected ? Color.accentColor.opacity(0.18) : .clear, in: .rect(cornerRadius: 9)).padding(.horizontal, 6)
    }
}

// MARK: - Version history

struct DocVersion: Identifiable { let id: String; let date: Date; let url: URL; let bytes: Int; var preview: String }

/// Quiet snapshots of every document, kept beside your files, so you can go back to yesterday.
final class VersionStore {
    let root: URL
    var maxPerDoc = 40, minGap: TimeInterval = 300
    private let queue = DispatchQueue(label: "freeoffice.versions", qos: .utility)
    private var timer: Timer?
    init(local: URL) { root = local.appendingPathComponent(".versions", isDirectory: true) }

    private func dir(_ docFile: URL) -> URL { root.appendingPathComponent(docFile.deletingPathExtension().lastPathComponent, isDirectory: true) }
    private func stamp(_ u: URL) -> Double? { Double(u.deletingPathExtension().lastPathComponent) }

    func start(storage: Storage) {
        queue.async { [weak self] in self?.snapshotAll(in: storage.activeDir) }
        timer = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { [weak self, weak storage] _ in
            guard let self = self, let dir = storage?.activeDir else { return }
            self.queue.async { self.snapshotAll(in: dir) }
        }
    }
    func snapshotAll(in activeDir: URL) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: activeDir, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        for f in files where f.lastPathComponent.hasPrefix("office__") && f.pathExtension == "json" { _ = snapshot(f) }
    }
    /// Copies the document if it has changed since the last version (and enough time has passed, unless forced).
    @discardableResult func snapshot(_ file: URL, force: Bool = false, now: Date = Date()) -> URL? {
        let fm = FileManager.default
        guard let mod = (try? fm.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date else { return nil }       // not URL resource values: those are cached
        let d = dir(file); try? fm.createDirectory(at: d, withIntermediateDirectories: true)
        let existing = (try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: nil))?.compactMap { stamp($0) }.sorted() ?? []
        if let last = existing.last {
            if mod.timeIntervalSince1970 <= last { return nil }                                   // nothing new since the last snapshot
            if !force && mod.timeIntervalSince1970 - last < minGap { return nil }
        }
        let target = d.appendingPathComponent("\(Int(mod.timeIntervalSince1970)).json")
        guard !fm.fileExists(atPath: target.path), (try? fm.copyItem(at: file, to: target)) != nil else { return nil }
        let all = ((try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)) ?? []).sorted { (stamp($0) ?? 0) < (stamp($1) ?? 0) }
        for old in all.dropLast(maxPerDoc) { try? fm.removeItem(at: old) }
        return target
    }
    func versions(of file: URL) -> [DocVersion] {
        let fm = FileManager.default
        let urls = (try? fm.contentsOfDirectory(at: dir(file), includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return urls.compactMap { u -> DocVersion? in
            guard let t = stamp(u) else { return nil }
            let data = (try? Data(contentsOf: u)) ?? Data()
            let text = DocText.extract(data)
            return DocVersion(id: u.lastPathComponent, date: Date(timeIntervalSince1970: t), url: u, bytes: data.count, preview: String(text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.prefix(40).joined(separator: " ")))
        }.sorted { $0.date > $1.date }
    }
    /// Puts a version back. The current state is kept as a version first, so a restore can itself be undone.
    func restore(_ v: DocVersion, over file: URL) -> Bool {
        let fm = FileManager.default
        _ = snapshot(file, force: true, now: Date())
        if let mod = (try? fm.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date, !fm.fileExists(atPath: dir(file).appendingPathComponent("\(Int(mod.timeIntervalSince1970)).json").path) { try? fm.copyItem(at: file, to: dir(file).appendingPathComponent("\(Int(mod.timeIntervalSince1970)).json")) }
        guard let data = try? Data(contentsOf: v.url) else { return false }
        return (try? data.write(to: file, options: .atomic)) != nil
    }
}

struct VersionsSheet: View {
    @EnvironmentObject var m: Model
    let app: String, doc: String
    @Environment(\.dismiss) private var dismiss
    @State private var list: [DocVersion] = []
    @State private var pick: DocVersion?
    @State private var confirm = false

    var file: URL? { m.storage.fileFor("office:\(app):\(doc)") }
    func reload() { if let f = file { list = m.versions.versions(of: f); if pick == nil { pick = list.first } } }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Version history", systemImage: "clock.arrow.circlepath").font(.fo(.title3).weight(.semibold))
                Spacer()
                Button("Save a version now") { if let f = file { _ = m.versions.snapshot(f, force: true); reload() } }.buttonStyle(.glass)
            }
            if list.isEmpty { Text("No earlier versions yet. FreeOffice saves one every few minutes while you work.").foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 160) }
            else {
                HStack(alignment: .top, spacing: 14) {
                    ScrollView {
                        VStack(spacing: 4) {
                            ForEach(list) { v in
                                Button { pick = v } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(v.date.formatted(date: .abbreviated, time: .shortened)).font(.fo(.callout).weight(.medium))
                                        Text(v.date.formatted(.relative(presentation: .named)) + " · " + ByteCountFormatter.string(fromByteCount: Int64(v.bytes), countStyle: .file)).font(.fo(.caption)).foregroundStyle(.secondary)
                                    }.frame(maxWidth: .infinity, alignment: .leading).padding(8).background(pick?.id == v.id ? Color.accentColor.opacity(0.18) : .clear, in: .rect(cornerRadius: 8)).contentShape(.rect)
                                }.buttonStyle(.plain)
                            }
                        }
                    }.frame(width: 230)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("PREVIEW").font(.fo(.caption2).weight(.semibold)).foregroundStyle(.secondary)
                        ScrollView { Text(pick?.preview.isEmpty == false ? pick!.preview + "…" : "(no text)").font(.fo(.callout)).frame(maxWidth: .infinity, alignment: .leading) }
                            .padding(10).background(.thinMaterial, in: .rect(cornerRadius: 10))
                    }.frame(maxWidth: .infinity)
                }.frame(height: 260)
            }
            HStack {
                Button("Close") { dismiss() }
                Spacer()
                Button("Restore this version") { confirm = true }.buttonStyle(.glassProminent).disabled(pick == nil)
            }
        }
        .padding(20).frame(width: 640)
        .onAppear { if let f = file { _ = m.versions.snapshot(f); reload() } }
        .confirmationDialog("Restore this version?", isPresented: $confirm) {
            Button("Restore") { if let v = pick, let f = file { m.restoreVersion(v, file: f, app: app, doc: doc); dismiss() } }
        } message: { Text("The document goes back to how it was then. Today's version is kept in this history, so you can come back to it.") }
    }
}

// MARK: - Now playing

struct NowInfo: Equatable { var app: String; var playing: Bool; var title: String; var artist: String; var album: String; var position: Double; var duration: Double; var artURL: String }

/// Shows and controls whatever Music or Spotify is playing, without launching either one.
final class NowPlaying: ObservableObject {
    @Published var info: NowInfo?
    @Published var art: NSImage?
    private var artFor = ""
    private var timer: Timer?
    private let queue = DispatchQueue(label: "freeoffice.player", qos: .utility)
    static let apps: [(name: String, bundle: String)] = [("Spotify", "com.spotify.client"), ("Music", "com.apple.Music")]

    func start() {
        poll(); timer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in self?.poll() }
    }
    static func running(_ bundle: String) -> Bool { NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == bundle } }
    static func parse(app: String, _ s: String) -> NowInfo? {
        let p = s.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "||")
        guard p.count >= 6, !p[1].isEmpty else { return nil }
        let state = p[0].lowercased()
        guard state == "playing" || state == "paused" else { return nil }
        func num(_ x: String) -> Double { Double(x.replacingOccurrences(of: ",", with: ".")) ?? 0 }
        return NowInfo(app: app, playing: state == "playing", title: p[1], artist: p[2], album: p[3], position: num(p[4]), duration: num(p[5]), artURL: p.count > 6 ? p[6] : "")
    }
    private func script(for app: String) -> String {
        let art = app == "Spotify" ? " & \"||\" & (artwork url of current track)" : ""
        let dur = app == "Spotify" ? "((duration of current track) / 1000)" : "(duration of current track)"
        return "tell application \"\(app)\" to if player state is not stopped then return (player state as string) & \"||\" & (name of current track) & \"||\" & (artist of current track) & \"||\" & (album of current track) & \"||\" & (player position as string) & \"||\" & (\(dur) as string)\(art)"
    }
    private func osa(_ src: String) -> String? {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript"); p.arguments = ["-e", src]
        let out = Pipe(); p.standardOutput = out; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        p.waitUntilExit()
        return p.terminationStatus == 0 ? String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) : nil
    }
    func poll() {
        guard !UserDefaults.standard.bool(forKey: "foHidePlayer") else { if info != nil { DispatchQueue.main.async { self.info = nil } }; return }
        let candidates = Self.apps.filter { Self.running($0.bundle) }.map(\.name)
        queue.async { [weak self] in
            guard let self = self else { return }
            var found: [NowInfo] = []
            for a in candidates { if let s = self.osa(self.script(for: a)), let i = Self.parse(app: a, s) { found.append(i) } }
            let best = found.first { $0.playing } ?? found.first
            DispatchQueue.main.async { if self.info != best { self.info = best }; self.loadArt(best?.artURL ?? "") }
        }
    }
    private func loadArt(_ u: String) {
        guard u != artFor else { return }; artFor = u
        guard let url = URL(string: u), url.scheme == "https", url.host?.hasSuffix("scdn.co") == true else { art = nil; return }
        URLSession.shared.dataTask(with: url) { d, _, _ in if let d = d, let img = NSImage(data: d) { DispatchQueue.main.async { self.art = img } } }.resume()
    }
    private func command(_ c: String) {
        guard let a = info?.app else { return }
        queue.async { [weak self] in _ = self?.osa("tell application \"\(a)\" to \(c)"); DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self?.poll() } }
    }
    func playPause() { command("playpause") }
    func next() { command("next track") }
    func previous() { command("previous track") }
}

struct PlayerCard: View {
    @ObservedObject var p: NowPlaying
    var body: some View {
        if let i = p.info {
            HStack(spacing: 10) {
                Group {
                    if let a = p.art { Image(nsImage: a).resizable().scaledToFill() }
                    else { ZStack { Color.pink.opacity(0.2); Image(systemName: "music.note").foregroundStyle(.pink) } }
                }.frame(width: 38, height: 38).clipShape(.rect(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 1) {
                    Text(i.title).font(.fo(.callout).weight(.semibold)).lineLimit(1)
                    Text(i.artist.isEmpty ? i.app : i.artist).font(.fo(.caption)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                Button { p.previous() } label: { Image(systemName: "backward.fill") }
                Button { p.playPause() } label: { Image(systemName: i.playing ? "pause.fill" : "play.fill").frame(width: 18) }
                Button { p.next() } label: { Image(systemName: "forward.fill") }
            }
            .buttonStyle(.plain).font(.system(size: 13))
            .padding(10).glassEffect(.regular.tint(.pink.opacity(0.12)), in: .rect(cornerRadius: 16)).padding(.horizontal, 10).padding(.bottom, 6)
            .help("\(i.title) — \(i.artist) (\(i.app))")
        }
    }
}

// MARK: - Keyboard shortcuts

enum Shortcuts {
    static let groups: [(String, [(String, String)])] = [
        ("Everywhere", [("Go to anything", "⇧⌘P"), ("Keyboard shortcuts", "⌘/"), ("New tab · close tab", "⌘T · ⌘W"), ("Next · previous tab", "⇧⌘] · ⇧⌘["), ("Home", "⌘0"), ("Undo · redo", "⌘Z · ⇧⌘Z"), ("Version history", "⌥⌘Y"),
                        ("New document · spreadsheet", "⌘N · ⇧⌘N"), ("New presentation · poster", "⌥⌘N · ⌃⌘N")]),
        ("Writing", [("Bold · italic · underline", "⌘B · ⌘I · ⌘U"), ("Strikethrough", "⇧⌘X"), ("Add link", "⌘K"), ("Bulleted · numbered list", "⇧⌘8 · ⇧⌘7"), ("Indent · outdent", "⌘] · ⌘["),
                     ("Heading 1 · 2 · 3", "⌥⌘1 · 2 · 3"), ("Body text", "⌥⌘0"), ("New comment", "⌥⌘M"), ("Track changes", "⇧⌘T"), ("Focus mode", "⌃⌘F"), ("Find", "⌘F")]),
        ("Spreadsheets", [("Fill down · right", "⌘D · ⌘R"), ("Select all", "⌘A"), ("Edit cell", "Return"), ("Next cell · previous", "Tab · ⇧Tab"), ("Find and replace", "⌘F")]),
        ("Slides and posters", [("Select all", "⌘A"), ("Duplicate", "⌘D"), ("Group · ungroup", "⌘G · ⇧⌘G"), ("Bring forward · back", "⌘] · ⌘["), ("Nudge", "Arrow keys"), ("No snapping while dragging", "hold ⌘")]),
        ("While presenting", [("Next · back", "→ · ←"), ("Go to slide", "type number, Return"), ("All slides", "G"), ("Notes · presenter view", "N · P"), ("Laser pointer", "L"), ("Black · white screen", "B · W"), ("Pause timer", "T"), ("End", "Esc")]),
    ]
}

struct ShortcutsSheet: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack { Label("Keyboard shortcuts", systemImage: "keyboard").font(.fo(.title3).weight(.semibold)); Spacer(); Button("Done") { dismiss() }.buttonStyle(.glass).keyboardShortcut(.defaultAction) }
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 22, alignment: .top), GridItem(.flexible(), spacing: 22, alignment: .top)], alignment: .leading, spacing: 18) {
                    ForEach(Shortcuts.groups, id: \.0) { g in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(g.0.uppercased()).font(.fo(.caption2).weight(.semibold)).foregroundStyle(.secondary)
                            ForEach(g.1, id: \.0) { s in
                                HStack { Text(s.0).font(.fo(.callout)); Spacer(); Text(s.1).font(.system(.callout, design: .rounded).weight(.medium)).foregroundStyle(.secondary) }
                            }
                        }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(.thinMaterial, in: .rect(cornerRadius: 12))
                    }
                }
            }.frame(height: 440)
        }.padding(20).frame(width: 720)
    }
}
