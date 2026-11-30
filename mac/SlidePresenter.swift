// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import AppKit

// The show: transitions (with Morph), builds, a presenter console (on a second display, or P),
// jump to slide (type a number, Return), slide grid (G), laser pointer (L), blackout (B/W), rehearsed timings.

final class ShowState: ObservableObject {
    let slides: [Slide], deck: DeckSettings, images: ImageCache
    @Published var i: Int
    @Published var step = 0                 // builds revealed on the current slide
    @Published var forward = true
    @Published var shown: [PEl]             // the current slide's elements, renumbered so Morph can carry objects across
    @Published var key = 0                  // changes when the slide is replaced (not morphed)
    @Published var transition = "fade"
    @Published var notes = false
    @Published var console = false
    @Published var grid = false
    @Published var laser = false
    @Published var cover: Color?            // b = black, w = white
    @Published var typed = ""               // slide number being typed
    @Published var paused = false
    @Published var noteSize = 22.0
    var preview = false                     // a preview in the editor: never closes a window
    var rehearse = false
    var times: [Double]
    private var idMap: [Int: Int] = [:]     // slide element id → displayed id
    private var nextId = 1_000_000
    private var started = Date(), pausedAt: Date?, pausedTotal = 0.0, slideStart = Date()
    private var autoWork: DispatchWorkItem?

    init(_ s: [Slide], _ d: DeckSettings, _ im: ImageCache, _ i: Int) {
        slides = s; deck = d; images = im; self.i = i; shown = s[i].els; times = Array(repeating: 0, count: s.count)
        idMap = Dictionary(uniqueKeysWithValues: s[i].els.map { ($0.id, $0.id) })
        transition = name(i)
    }

    func name(_ n: Int) -> String { let t = slides[n].transition; return t.isEmpty ? deck.transition : t }
    var steps: [BuildStep] { Builds.steps(slides[i].els) }
    /// The canvas build state for the slide on screen.
    var build: StageBuild {
        let st = steps
        let hid = Builds.hidden(st, revealed: step).map { idMap[$0] ?? $0 }
        var t: [Int: (delay: Double, dur: Double)] = [:]; for (k, v) in Builds.timing(st) { t[idMap[k] ?? k] = v }
        return StageBuild(hidden: Set(hid), timing: t)
    }
    var current: Slide { var s = slides[i]; s.els = shown; return s }
    var elapsed: Double { Date().timeIntervalSince(started) - pausedTotal - (pausedAt.map { Date().timeIntervalSince($0) } ?? 0) }
    var onSlide: Double { Date().timeIntervalSince(slideStart) }

    // MARK: moving through the show
    func next() {
        if step < steps.count { step += 1; scheduleAuto() }
        else if i + 1 < slides.count { go(i + 1) }
        else if deck.loop && !rehearse { go(0) }
        else if !preview { Presenter.end() }
    }
    func prev() {
        let st = steps
        if step > (st.first?.auto == true ? 1 : 0) { step -= 1; scheduleAuto() }
        else if i > 0 { go(i - 1, built: true) }
    }
    func go(_ n: Int, built: Bool = false) {
        guard slides.indices.contains(n), n != i else { return }
        let fwd = n > i
        if !preview { times[i] += onSlide }
        slideStart = Date(); grid = false; typed = ""
        let t = fwd ? name(n) : name(i)
        let target = slides[n]
        let full = Builds.steps(target.els).count
        if t == "morph" && abs(n - i) == 1 {
            let pairs = Morph.match(from: slides[i].els, to: target.els)
            var map: [Int: Int] = [:]
            for e in target.els { if let from = pairs[e.id], let shownId = idMap[from] { map[e.id] = shownId } else { map[e.id] = nextId; nextId += 1 } }
            let els = target.els.map { e -> PEl in var c = e; c.id = map[e.id]!; return c }
            forward = fwd; transition = t
            withAnimation(.easeInOut(duration: Motion.duration("morph"))) { idMap = map; shown = els; i = n; step = built ? full : 0 }
        } else {
            forward = fwd; transition = t
            withAnimation(.easeInOut(duration: Motion.duration(t))) {
                key += 1; idMap = Dictionary(uniqueKeysWithValues: target.els.map { ($0.id, $0.id) }); shown = target.els; i = n; step = built ? full : 0
            }
        }
        startAutoBuild(after: Motion.duration(t))
        scheduleAuto()
    }
    /// Builds set to start with or after the previous one begin by themselves.
    func startAutoBuild(after d: Double) {
        guard step == 0, steps.first?.auto == true else { return }
        let k = key, n = i
        DispatchQueue.main.asyncAfter(deadline: .now() + d + 0.05) { [weak self] in
            guard let s = self, s.key == k, s.i == n, s.step == 0 else { return }
            s.step = 1; s.scheduleAuto()
        }
    }
    /// Plays the show by itself using rehearsed timings.
    func scheduleAuto() {
        autoWork?.cancel()
        guard deck.auto, !rehearse, !preview, !paused, slides[i].secs > 0 else { return }
        let per = slides[i].secs / Double(steps.count + 1)
        let w = DispatchWorkItem { [weak self] in self?.next() }; autoWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + max(per, 0.5), execute: w)
    }
    func togglePause() {
        if paused { pausedTotal += pausedAt.map { Date().timeIntervalSince($0) } ?? 0; pausedAt = nil; paused = false; scheduleAuto() }
        else { pausedAt = Date(); paused = true; autoWork?.cancel() }
    }
    func resetTimer() { started = Date(); pausedTotal = 0; pausedAt = paused ? Date() : nil }
    func finish() -> [Double] { autoWork?.cancel(); times[i] += onSlide; slideStart = Date(); return times }
    /// Starts an editor preview: the previous slide, then this one arriving with its transition and builds.
    func playPreview() {
        guard preview else { return }
        let target = i
        if target > 0 {
            i = target - 1; shown = slides[i].els; idMap = Dictionary(uniqueKeysWithValues: shown.map { ($0.id, $0.id) }); step = steps.count; key += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.go(target); self?.autoPlayBuilds() }
        } else {
            step = 0; key += 1; startAutoBuild(after: 0.1); autoPlayBuilds()
        }
    }
    private func autoPlayBuilds() {
        let k = i
        func tick(_ wait: Double) {
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                guard let s = self, s.i == k, s.step < s.steps.count else { return }
                s.step += 1; tick(Builds.length(s.steps[s.step - 1]) + 0.5)
            }
        }
        tick(Motion.duration(name(k)) + (steps.first?.auto == true ? Builds.length(steps[0]) : 0) + 0.6)
    }

    // MARK: keys
    func key(_ e: NSEvent) -> Bool {
        if let c = e.charactersIgnoringModifiers, c.count == 1, let d = Int(c), e.keyCode != 36 { typed = String((typed + String(d)).suffix(3)); return true }
        switch e.keyCode {
        case 53: if grid { grid = false } else if !typed.isEmpty { typed = "" } else { Presenter.end() }
        case 36, 76: if let n = Int(typed) { go(min(max(n, 1), slides.count) - 1); typed = "" } else { next() }
        case 124, 125, 49, 121: next()                  // → ↓ space pgdn
        case 123, 126, 116, 51: prev()                  // ← ↑ pgup delete
        case 115: go(0)                                 // home
        case 119: go(slides.count - 1, built: true)     // end
        default:
            switch e.charactersIgnoringModifiers?.lowercased() {
            case "n": notes.toggle()
            case "p": console.toggle()
            case "g": grid.toggle()
            case "l": laser.toggle()
            case "b": cover = cover == .black ? nil : .black
            case "w": cover = cover == .white ? nil : .white
            case "t": togglePause()
            case "r": resetTimer()
            case "+", "=": noteSize = min(noteSize + 2, 48)
            case "-": noteSize = max(noteSize - 2, 12)
            default: return false
            }
        }
        return true
    }
}

final class PresentWindow: NSWindow {
    var state: ShowState!
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func keyDown(with e: NSEvent) { if !state.key(e) { super.keyDown(with: e) } }
    override func rightMouseDown(with e: NSEvent) { state.prev() }
}

enum Presenter {
    static var windows: [PresentWindow] = []
    static var state: ShowState?
    static var onTimings: (([Double]) -> Void)?

    static func start(_ slides: [Slide], _ deck: DeckSettings, _ images: ImageCache, from: Int, rehearse: Bool = false, onTimings: (([Double]) -> Void)? = nil) {
        guard let main = NSScreen.main, !slides.isEmpty else { return }
        end(save: false)
        let st = ShowState(slides, deck, images, min(max(0, from), slides.count - 1))
        st.rehearse = rehearse; state = st; self.onTimings = onTimings
        func make(_ screen: NSScreen, _ view: some View) -> PresentWindow {
            let w = PresentWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            w.state = st; w.isReleasedWhenClosed = false; w.backgroundColor = .black; w.level = .mainMenu + 1
            w.contentView = NSHostingView(rootView: view); w.setFrame(screen.frame, display: true); return w
        }
        if let other = NSScreen.screens.first(where: { $0 != main }) {          // a second display: audience there, console here
            windows = [make(other, ShowView(state: st, audienceOnly: true)), make(main, ConsoleView(state: st, standalone: true))]
        } else {
            windows = [make(main, ShowView(state: st, audienceOnly: false))]
        }
        for w in windows { w.orderFront(nil) }
        windows.last?.makeKey(); NSApp.activate(ignoringOtherApps: true)
        st.startAutoBuild(after: 0.2); st.scheduleAuto()
    }
    static func end(save: Bool = true) {
        guard let st = state else { return }
        let times = st.finish(); state = nil
        NSCursor.unhide()
        for w in windows { w.orderOut(nil) }; windows = []
        if save, st.rehearse, let cb = onTimings {
            let total = Int(times.reduce(0, +))
            let a = NSAlert(); a.messageText = "Keep the new slide timings?"
            a.informativeText = String(format: "The show took %d:%02d. Keeping the timings lets the deck play by itself.", total / 60, total % 60)
            a.addButton(withTitle: "Keep timings"); a.addButton(withTitle: "Discard")
            if a.runModal() == .alertFirstButtonReturn { cb(times) }
        }
        onTimings = nil
    }
}

// MARK: - The slide on screen

/// The current slide with its builds, at any width.
struct StageSlide: View {
    @ObservedObject var state: ShowState
    var width: CGFloat
    var body: some View {
        CanvasPage(m: StaticSlideHost(slide: state.current, deck: state.deck, number: state.i + 1, images: state.images), interactive: false, build: state.build)
            .scaleEffect(width / slideW, anchor: .topLeading)
            .frame(width: width, height: width * slideH / slideW, alignment: .topLeading)
    }
}

/// The slide with its transition: what the audience sees.
struct AudienceStage: View {
    @ObservedObject var state: ShowState
    var width: CGFloat
    var body: some View {
        ZStack {
            StageSlide(state: state, width: width)
                .id(state.key).transition(slideTransition(state.transition, forward: state.forward)).zIndex(Double(state.key))
        }
        .frame(width: width, height: width * slideH / slideW).clipped()
    }
}

/// A look at what comes next: the next build on this slide, or the next slide.
struct NextPreview: View {
    @ObservedObject var state: ShowState
    var width: CGFloat
    var body: some View {
        let st = state.steps
        if state.step < st.count {
            CanvasPage(m: StaticSlideHost(slide: state.current, deck: state.deck, number: state.i + 1, images: state.images), interactive: false, build: StageBuild(hidden: Set(Builds.hidden(st, revealed: state.step + 1)), timing: [:]))
                .scaleEffect(width / slideW, anchor: .topLeading).frame(width: width, height: width * slideH / slideW, alignment: .topLeading).clipped()
        } else if state.i + 1 < state.slides.count {
            let s = state.slides[state.i + 1]
            CanvasPage(m: StaticSlideHost(slide: s, deck: state.deck, number: state.i + 2, images: state.images), interactive: false, build: StageBuild(hidden: Builds.hidden(Builds.steps(s.els), revealed: Builds.steps(s.els).first?.auto == true ? 1 : 0), timing: [:]))
                .scaleEffect(width / slideW, anchor: .topLeading).frame(width: width, height: width * slideH / slideW, alignment: .topLeading).clipped()
        } else {
            ZStack { Color.white.opacity(0.06); Text("End of show").font(.fo(.callout)).foregroundStyle(.white.opacity(0.6)) }.frame(width: width, height: width * slideH / slideW)
        }
    }
    static func label(_ s: ShowState) -> String { s.step < s.steps.count ? "Next build" : s.i + 1 < s.slides.count ? "Next slide" : "Next" }
}

private func clock(_ s: Double) -> String { let t = max(Int(s), 0); return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60) }

struct ShowView: View {
    @ObservedObject var state: ShowState
    var audienceOnly: Bool
    @State private var pointer: CGPoint?

    var body: some View {
        GeometryReader { g in
            let k = min(g.size.width / slideW, g.size.height / slideH)
            ZStack {
                Color.black
                if state.console && !audienceOnly { ConsoleView(state: state, standalone: false) }
                else {
                    AudienceStage(state: state, width: slideW * k).contentShape(.rect).onTapGesture { state.next() }
                    if let c = state.cover { c.ignoresSafeArea() }
                    if state.laser, let p = pointer {
                        Circle().fill(Color.red).frame(width: 14, height: 14).shadow(color: .red, radius: 8).shadow(color: .red.opacity(0.6), radius: 18)
                            .position(p).allowsHitTesting(false)
                    }
                    if !audienceOnly {
                        VStack {
                            if state.rehearse { rehearseBar.padding(.top, 16) }
                            Spacer()
                            if state.notes { notesPanel.padding(20) }
                            else { HStack { Spacer(); Text("\(state.i + 1) / \(state.slides.count)").font(.fo(.caption)).foregroundStyle(.white.opacity(0.4)).padding(14) } }
                        }
                    }
                }
                if state.grid { SlideGrid(state: state) }
                if !state.typed.isEmpty { Text("Go to slide \(state.typed)").font(.fo(.title2).weight(.semibold)).foregroundStyle(.white).padding(.horizontal, 22).padding(.vertical, 12).background(.black.opacity(0.75), in: .capsule) }
            }
            .frame(width: g.size.width, height: g.size.height).clipped()
            .onContinuousHover { ph in if case .active(let p) = ph { pointer = p } else { pointer = nil } }
            .onChange(of: state.laser) { _, on in if on { NSCursor.hide() } else { NSCursor.unhide() } }
        }
        .ignoresSafeArea()
    }

    var rehearseBar: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            HStack(spacing: 14) {
                Label("Rehearsing", systemImage: "record.circle").foregroundStyle(.red)
                Text("This slide \(clock(state.onSlide))").monospacedDigit()
                Text("Total \(clock(state.elapsed))").monospacedDigit().foregroundStyle(.white.opacity(0.6))
            }
            .font(.fo(.callout).weight(.medium)).foregroundStyle(.white).padding(.horizontal, 16).padding(.vertical, 8).background(.black.opacity(0.75), in: .capsule)
        }
    }

    var notesPanel: some View {
        HStack(alignment: .top, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Notes").font(.fo(.caption).weight(.semibold)).foregroundStyle(.white.opacity(0.6))
                ScrollView { Text(state.slides[state.i].notes.isEmpty ? "No notes for this slide." : state.slides[state.i].notes).font(.fo(size: state.noteSize)).foregroundStyle(.white).frame(maxWidth: .infinity, alignment: .leading) }
            }
            VStack(alignment: .trailing, spacing: 6) {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text(clock(state.elapsed)).font(.system(size: 26, weight: .semibold, design: .monospaced)).foregroundStyle(state.paused ? .orange : .white)
                }
                Text("Slide \(state.i + 1) of \(state.slides.count) · P for presenter view").font(.fo(.caption)).foregroundStyle(.white.opacity(0.6))
                NextPreview(state: state, width: 230).clipShape(.rect(cornerRadius: 6))
                Text(NextPreview.label(state)).font(.fo(.caption)).foregroundStyle(.white.opacity(0.6))
            }
        }
        .padding(18).frame(maxHeight: 300).background(.black.opacity(0.82), in: .rect(cornerRadius: 18))
    }
}

/// Every slide at once; click one to jump there.
struct SlideGrid: View {
    @ObservedObject var state: ShowState
    var body: some View {
        ZStack {
            Color.black.opacity(0.92).onTapGesture { state.grid = false }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 260), spacing: 18)], spacing: 18) {
                    ForEach(Array(state.slides.enumerated()), id: \.element.id) { n, s in
                        VStack(spacing: 6) {
                            SlideThumb(slide: s, deck: state.deck, number: n + 1, images: state.images, width: 220).clipShape(.rect(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(n == state.i ? Color.accentColor : .white.opacity(0.15), lineWidth: n == state.i ? 3 : 1))
                            Text("\(n + 1)").font(.fo(.caption)).foregroundStyle(.white.opacity(0.7))
                        }
                        .contentShape(.rect).onTapGesture { state.go(n) }
                    }
                }.padding(40)
            }
        }
    }
}

/// The presenter console: the slide now, what's next, notes, timers and controls.
struct ConsoleView: View {
    @ObservedObject var state: ShowState
    var standalone: Bool        // its own window (second display), rather than swapped in with P

    var body: some View {
        GeometryReader { g in
            let big = max(min(g.size.width * 0.6, (g.size.height - 200) * slideW / slideH), 200)
            VStack(spacing: 16) {
                topBar
                HStack(alignment: .top, spacing: 20) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Now · slide \(state.i + 1) of \(state.slides.count)").font(.fo(.caption).weight(.semibold)).foregroundStyle(.white.opacity(0.6))
                        ZStack {
                            AudienceStage(state: state, width: big)
                            if let c = state.cover { c.overlay(Text(c == .black ? "Screen is black" : "Screen is white").foregroundStyle(.gray)) }
                        }
                        .clipShape(.rect(cornerRadius: 8)).contentShape(.rect).onTapGesture { state.next() }
                        controls
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text(NextPreview.label(state)).font(.fo(.caption).weight(.semibold)).foregroundStyle(.white.opacity(0.6))
                        NextPreview(state: state, width: max(g.size.width - big - 80, 160)).clipShape(.rect(cornerRadius: 8)).opacity(0.9)
                        HStack {
                            Text("Notes").font(.fo(.caption).weight(.semibold)).foregroundStyle(.white.opacity(0.6))
                            Spacer()
                            Button { state.noteSize = max(state.noteSize - 2, 12) } label: { Image(systemName: "textformat.size.smaller") }
                            Button { state.noteSize = min(state.noteSize + 2, 48) } label: { Image(systemName: "textformat.size.larger") }
                        }.buttonStyle(.plain).foregroundStyle(.white.opacity(0.8)).padding(.top, 8)
                        ScrollView {
                            Text(state.slides[state.i].notes.isEmpty ? "No notes for this slide." : state.slides[state.i].notes)
                                .font(.fo(size: state.noteSize)).foregroundStyle(state.slides[state.i].notes.isEmpty ? .white.opacity(0.4) : .white).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
            .padding(24).frame(width: g.size.width, height: g.size.height, alignment: .top)
            .overlay { if state.grid && standalone { SlideGrid(state: state) } }
        }
        .background(Color(white: 0.08))
    }

    var topBar: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            HStack(spacing: 18) {
                Text(clock(state.elapsed)).font(.system(size: 34, weight: .semibold, design: .monospaced)).foregroundStyle(state.paused ? .orange : .white)
                Button { state.togglePause() } label: { Image(systemName: state.paused ? "play.fill" : "pause.fill") }.help("Pause the timer (T)")
                Button { state.resetTimer() } label: { Image(systemName: "arrow.counterclockwise") }.help("Reset the timer (R)")
                if state.slides[state.i].secs > 0 {
                    Text("Rehearsed \(clock(state.slides[state.i].secs)) · on slide \(clock(state.onSlide))").font(.fo(.callout)).foregroundStyle(state.onSlide > state.slides[state.i].secs ? .orange : .white.opacity(0.6)).monospacedDigit()
                }
                Spacer()
                Text(ctx.date, format: .dateTime.hour().minute()).font(.system(size: 22, weight: .medium)).foregroundStyle(.white.opacity(0.7))
                Button { Presenter.end() } label: { Text("End show").padding(.horizontal, 12).padding(.vertical, 6).background(.red.opacity(0.8), in: .capsule) }
            }
            .buttonStyle(.plain).foregroundStyle(.white)
        }
    }

    var controls: some View {
        HStack(spacing: 16) {
            Button { state.prev() } label: { Image(systemName: "chevron.left.circle.fill").font(.system(size: 28)) }.help("Back")
            Button { state.next() } label: { Image(systemName: "chevron.right.circle.fill").font(.system(size: 28)) }.help("Next")
            Divider().frame(height: 22)
            Button { state.grid.toggle() } label: { Label("Slides", systemImage: "square.grid.3x3") }.help("See every slide (G)")
            Button { state.laser.toggle() } label: { Label("Laser", systemImage: "light.max") }.foregroundStyle(state.laser ? .red : .white).help("Laser pointer (L)")
            Button { state.cover = state.cover == .black ? nil : .black } label: { Label("Black", systemImage: "rectangle.fill") }.help("Black screen (B)")
            if !standalone { Button { state.console = false } label: { Label("Audience view", systemImage: "rectangle.on.rectangle") }.help("P") }
        }
        .buttonStyle(.plain).foregroundStyle(.white).font(.fo(.callout))
    }
}
