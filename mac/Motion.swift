// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import AppKit

// Motion: slide transitions (including Morph) and build animations, shared by the editor, the presenter and the exports.

enum Motion {
    /// Entrance effects for builds: id, name, symbol.
    static let effects: [(id: String, name: String, symbol: String)] = [
        ("fade", "Fade", "circle.lefthalf.filled"), ("rise", "Rise", "arrow.up.circle"), ("fly-left", "Fly in from left", "arrow.right.circle"),
        ("fly-right", "Fly in from right", "arrow.left.circle"), ("fly-bottom", "Fly in from bottom", "arrow.up.to.line.circle"),
        ("zoom", "Zoom", "plus.magnifyingglass"), ("pop", "Pop", "sparkle"), ("wipe", "Wipe", "rectangle.righthalf.inset.filled.arrow.right"), ("blur", "Focus", "camera.filters"),
    ]
    static func effectName(_ id: String) -> String { effects.first { $0.id == id }?.name ?? "None" }
    static func effectSymbol(_ id: String) -> String { effects.first { $0.id == id }?.symbol ?? "circle.dashed" }

    /// Slide transitions: id, name, symbol. "slide" is kept as the id for Cover so older decks still read.
    static let transitions: [(id: String, name: String, symbol: String)] = [
        ("none", "None", "square"), ("fade", "Fade", "circle.lefthalf.filled"), ("push", "Push", "arrow.left.square"), ("slide", "Cover", "square.on.square"),
        ("zoom", "Zoom", "arrow.up.left.and.arrow.down.right.square"), ("wipe", "Wipe", "rectangle.righthalf.inset.filled"), ("flip", "Flip", "rectangle.portrait.rotate"), ("morph", "Morph", "wand.and.rays"),
    ]
    static func transitionName(_ id: String) -> String { transitions.first { $0.id == id }?.name ?? "Fade" }
    static func duration(_ t: String) -> Double {
        switch t { case "none": return 0; case "push", "slide": return 0.55; case "wipe": return 0.6; case "flip": return 0.7; case "morph": return 0.9; default: return 0.5 }
    }
    static let triggers: [(id: String, name: String, symbol: String)] = [("", "On click", "cursorarrow.click"), ("with", "With previous", "link"), ("after", "After previous", "clock")]
}

// MARK: - Builds

struct BuildItem: Equatable { let id: Int; let delay: Double; let dur: Double }
struct BuildStep: Equatable { var auto: Bool; var items: [BuildItem] }

/// What the presenter tells the canvas: which elements haven't built in yet, and when each one starts.
struct StageBuild { var hidden: Set<Int>; var timing: [Int: (delay: Double, dur: Double)] }

enum Builds {
    /// Animated elements in build order.
    static func ordered(_ els: [PEl]) -> [PEl] {
        els.enumerated().filter { !$0.element.anim.isEmpty && !$0.element.hidden }
            .sorted { ($0.element.aord, $0.offset) < ($1.element.aord, $1.offset) }.map(\.element)
    }
    /// Groups the builds into clicks. A first build set to "with" or "after" previous starts on its own when the slide appears.
    static func steps(_ els: [PEl]) -> [BuildStep] {
        var out: [BuildStep] = [], prevStart = 0.0, prevEnd = 0.0
        for e in ordered(els) {
            var start = 0.0
            if e.atrig.isEmpty { out.append(BuildStep(auto: false, items: [])) }
            else if out.isEmpty { out.append(BuildStep(auto: true, items: [])) }
            else { start = e.atrig == "with" ? prevStart : prevEnd }
            start += max(e.adel, 0)
            out[out.count - 1].items.append(BuildItem(id: e.id, delay: start, dur: max(e.adur, 0.05)))
            prevStart = start; prevEnd = start + max(e.adur, 0.05)
        }
        return out
    }
    /// Element ids still hidden after `revealed` steps.
    static func hidden(_ steps: [BuildStep], revealed: Int) -> Set<Int> { Set(steps.dropFirst(max(revealed, 0)).flatMap { $0.items.map(\.id) }) }
    static func timing(_ steps: [BuildStep]) -> [Int: (delay: Double, dur: Double)] {
        var t: [Int: (delay: Double, dur: Double)] = [:]; for s in steps { for i in s.items { t[i.id] = (i.delay, i.dur) } }; return t
    }
    /// How long a step takes to finish.
    static func length(_ s: BuildStep) -> Double { s.items.map { $0.delay + $0.dur }.max() ?? 0 }
}

// MARK: - Morph

enum Morph {
    private static func content(_ e: PEl) -> String {
        switch e.type { case "text": return "t:" + DocLinks.plain(e.text); case "image": return "i:" + e.src; default: return e.type + ":" + e.kind }
    }
    /// Pairs elements on the next slide with elements on this one: `to` id → `from` id.
    /// Matches the same object first (a duplicated slide keeps ids), then the same text or picture anywhere, then same-id shapes.
    static func match(from a: [PEl], to b: [PEl]) -> [Int: Int] {
        let av = a.filter { !$0.hidden }, bv = b.filter { !$0.hidden }
        var out: [Int: Int] = [:], used = Set<Int>()
        func pass(_ ok: (PEl, PEl) -> Bool) {
            for e in bv where out[e.id] == nil { if let f = av.first(where: { !used.contains($0.id) && $0.type == e.type && ok($0, e) }) { out[e.id] = f.id; used.insert(f.id) } }
        }
        pass { $0.id == $1.id && content($0) == content($1) }
        pass { content($0) == content($1) && ($0.type == "text" || $0.type == "image") }
        pass { $0.id == $1.id && $0.type != "text" && $0.type != "image" }
        return out
    }
    /// A shared key for every object Morph carries from slide to slide (used to name shapes in exports): keys[slide][element id].
    static func keys(_ slides: [Slide], deck: DeckSettings) -> [[Int: Int]] {
        var out: [[Int: Int]] = [], next = 1
        for (n, s) in slides.enumerated() {
            var k: [Int: Int] = [:]
            let morph = n > 0 && (s.transition.isEmpty ? deck.transition : s.transition) == "morph"
            let pairs = morph ? match(from: slides[n - 1].els, to: s.els) : [:]
            for e in s.els { if let f = pairs[e.id], let old = out[n - 1][f] { k[e.id] = old } else { k[e.id] = next; next += 1 } }
            out.append(k)
        }
        return out
    }
}

// MARK: - Entrance effects on the canvas

struct Entrance: ViewModifier {
    let e: PEl, effect: String, on: Bool
    let page: (w: Double, h: Double)
    func body(content: Content) -> some View {
        let hide = !on && !effect.isEmpty
        let fades = ["fade", "rise", "zoom", "pop", "blur"].contains(effect)
        let dx = !hide ? 0 : effect == "fly-left" ? -(e.x + e.w + 40) : effect == "fly-right" ? page.w - e.x + 40 : 0
        let dy = !hide ? 0 : effect == "fly-bottom" ? page.h - e.y + 40 : effect == "rise" ? 40 : 0
        let k = !hide ? 1 : effect == "zoom" ? 0.6 : effect == "pop" ? 0.2 : 1
        if effect == "wipe" {
            content.mask(alignment: .leading) { Rectangle().scaleEffect(x: hide ? 0.001 : 1, anchor: .leading) }
        } else {
            content.scaleEffect(k).blur(radius: hide && effect == "blur" ? 18 : 0).opacity(hide && fades ? 0 : 1).offset(x: dx, y: dy)
        }
    }
}

// MARK: - Slide transitions

private struct WipeIn: ViewModifier {
    let p: Double, forward: Bool
    func body(content: Content) -> some View { content.mask(alignment: forward ? .leading : .trailing) { Rectangle().scaleEffect(x: max(p, 0.001), anchor: forward ? .leading : .trailing) } }
}
private struct FlipIn: ViewModifier {
    let angle: Double
    func body(content: Content) -> some View { content.rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0), perspective: 0.6).opacity(abs(angle) >= 89 ? 0 : 1) }
}

func slideTransition(_ n: String, forward: Bool) -> AnyTransition {
    let edge: Edge = forward ? .trailing : .leading, out: Edge = forward ? .leading : .trailing
    switch n {
    case "none", "morph": return .identity
    case "slide": return .asymmetric(insertion: .move(edge: edge), removal: .opacity)
    case "push": return .asymmetric(insertion: .move(edge: edge), removal: .move(edge: out))
    case "zoom": return .asymmetric(insertion: .scale(scale: 0.86).combined(with: .opacity), removal: .opacity)
    case "wipe": return .asymmetric(insertion: .modifier(active: WipeIn(p: 0, forward: forward), identity: WipeIn(p: 1, forward: forward)), removal: .opacity.animation(.linear(duration: 0.01).delay(0.6)))
    case "flip": return .asymmetric(insertion: .modifier(active: FlipIn(angle: forward ? 90 : -90), identity: FlipIn(angle: 0)), removal: .modifier(active: FlipIn(angle: forward ? -90 : 90), identity: FlipIn(angle: 0)))
    default: return .opacity
    }
}

// MARK: - Editing helpers

extension SlidesModel {
    var builds: [PEl] { Builds.ordered(els) }
    private func renumber(_ ids: [Int], _ next: inout [PEl]) { for (n, id) in ids.enumerated() { if let i = next.firstIndex(where: { $0.id == id }) { next[i].aord = n + 1 } } }
    /// Gives the selection an entrance effect. New builds go to the end; the first one waits for a click, the rest of the selection comes in with it.
    func animate(_ effect: String) {
        let ids = selectedEls.map(\.id); guard !ids.isEmpty else { return }
        var list = builds.map(\.id), first = true
        var next = els
        for id in ids { guard let i = next.firstIndex(where: { $0.id == id }) else { continue }
            if next[i].anim.isEmpty { list.append(id); next[i].atrig = first ? "" : "with" }
            next[i].anim = effect; first = false
        }
        renumber(list, &next); els = next
    }
    func removeAnimation(_ id: Int) {
        guard let i = els.firstIndex(where: { $0.id == id }) else { return }
        var next = els; next[i].anim = ""; next[i].aord = 0; next[i].atrig = ""; next[i].adel = 0; next[i].adur = 0.5
        renumber(builds.map(\.id).filter { $0 != id }, &next); els = next
    }
    func moveAnimation(_ id: Int, by d: Int) {
        var list = builds.map(\.id); guard let k = list.firstIndex(of: id), list.indices.contains(k + d) else { return }
        list.swapAt(k, k + d); var next = els; renumber(list, &next); els = next
    }
    func setAnimation(_ id: Int, _ f: (inout PEl) -> Void) { if let i = els.firstIndex(where: { $0.id == id }) { var e = els[i]; f(&e); els[i] = e } }
    func transitionForAll(_ t: String) { deck.transition = t; for i in slides.indices { slides[i].transition = "" } }
    var hasMotion: Bool { slides.contains { !$0.transition.isEmpty || !Builds.ordered($0.els).isEmpty } }
}
