// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import AppKit

/// Transitions, builds and timings for the current slide.
struct AnimatePanel: View {
    @ObservedObject var m: SlidesModel
    var onClose: () -> Void
    @State private var preview: ShowState?

    private func section<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) { Text(title).font(.fo(.caption2).weight(.semibold)).foregroundStyle(.secondary); c() }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading).background(.thinMaterial, in: .rect(cornerRadius: 12))
    }
    private var slideTransition: String { m.slides[m.cur].transition }
    private var effective: String { slideTransition.isEmpty ? m.deck.transition : slideTransition }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Animate", systemImage: "sparkles.rectangle.stack").font(.fo(.headline))
                Spacer()
                Button(action: onClose) { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain)
            }
            previewBox
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    transitions
                    builds
                    timings
                }.padding(.bottom, 10)
            }
        }
        .padding(14).frame(width: 276).frame(maxHeight: .infinity, alignment: .top)
        .background(.ultraThinMaterial)
        .onChange(of: m.selected) { _, _ in preview = nil }
    }

    // MARK: preview
    var previewBox: some View {
        VStack(spacing: 6) {
            Group {
                if let p = preview { AudienceStage(state: p, width: 248) }
                else { SlideThumb(slide: m.slides[m.cur], deck: m.deck, number: m.cur + 1, images: m.images, width: 248) }
            }
            .clipShape(.rect(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.15)))
            HStack {
                Button { play() } label: { Label("Preview", systemImage: "play.circle") }.buttonStyle(.glass)
                Spacer()
                Button { Presenter.start(m.slides, m.deck, m.images, from: m.cur) } label: { Label("Present", systemImage: "play.fill") }.buttonStyle(.glass)
            }.font(.fo(.callout))
        }
    }
    func play() {
        let s = ShowState(m.slides, m.deck, m.images, m.cur); s.preview = true
        preview = s
        DispatchQueue.main.async { s.playPreview() }
    }

    // MARK: transition
    var transitions: some View {
        section("TRANSITION TO THIS SLIDE") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(Motion.transitions, id: \.id) { t in
                    Button { m.setTransition(t.id); play() } label: {
                        VStack(spacing: 3) { Image(systemName: t.symbol).font(.system(size: 16)); Text(t.name).font(.fo(size: 10)) }
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(effective == t.id ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.05), in: .rect(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(effective == t.id ? Color.accentColor : .clear, lineWidth: 1.5))
                    }.buttonStyle(.plain).help(t.name)
                }
            }
            HStack {
                Text(slideTransition.isEmpty ? "Deck default (\(Motion.transitionName(m.deck.transition)))" : "Just this slide").font(.fo(.caption)).foregroundStyle(.secondary)
                Spacer()
                Button("Use for all") { m.transitionForAll(effective) }.font(.fo(.caption)).buttonStyle(.glass).help("Make this the transition for every slide")
            }
            if effective == "morph" {
                Text("Morph moves, resizes and recolours things that appear on both slides. Duplicate a slide, rearrange it, and Morph animates the change.")
                    .font(.fo(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if m.cur > 0 {
                    let n = Morph.match(from: m.slides[m.cur - 1].els, to: m.slides[m.cur].els).count
                    Label(n == 0 ? "Nothing here matches the slide before, so it will fade." : "\(n) object\(n == 1 ? "" : "s") will morph from the slide before.", systemImage: n == 0 ? "exclamationmark.triangle" : "checkmark.circle")
                        .font(.fo(.caption)).foregroundStyle(n == 0 ? .orange : .green)
                }
            }
        }
    }

    // MARK: builds
    var builds: some View {
        section("BUILDS ON THIS SLIDE") {
            let sel = m.selectedEls
            Menu {
                ForEach(Motion.effects, id: \.id) { f in Button { m.animate(f.id) } label: { Label(f.name, systemImage: f.symbol) } }
            } label: {
                Label(sel.isEmpty ? "Select something to animate" : sel.allSatisfy({ !$0.anim.isEmpty }) ? "Change effect" : "Add build to \(sel.count == 1 ? sel[0].label : "\(sel.count) items")", systemImage: "plus.circle.fill")
                    .lineLimit(1)
            }
            .disabled(sel.isEmpty).menuStyle(.borderlessButton)
            let list = m.builds, steps = Builds.steps(m.els)
            if list.isEmpty {
                Text("Builds bring things onto the slide one click at a time. Select a title, bullet list or picture and add one.").font(.fo(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(list.enumerated()), id: \.element.id) { n, e in
                row(e, n: n, count: list.count, click: steps.firstIndex { $0.items.contains { $0.id == e.id } } ?? 0, auto: steps.first?.auto == true && steps[0].items.contains { $0.id == e.id })
            }
        }
    }
    func row(_ e: PEl, n: Int, count: Int, click: Int, auto: Bool) -> some View {
        let on = m.selection.contains(e.id)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(auto ? "A" : "\(click + 1 - (Builds.steps(m.els).first?.auto == true ? 1 : 0))").font(.fo(size: 10).weight(.bold)).foregroundStyle(.white)
                    .frame(width: 18, height: 18).background(auto ? Color.orange : Color.accentColor, in: .circle).help(auto ? "Starts by itself" : "Click number")
                Image(systemName: Motion.effectSymbol(e.anim)).foregroundStyle(.secondary)
                Text(e.label).font(.fo(.callout)).lineLimit(1)
                Spacer()
                Button { m.moveAnimation(e.id, by: -1) } label: { Image(systemName: "chevron.up") }.disabled(n == 0)
                Button { m.moveAnimation(e.id, by: 1) } label: { Image(systemName: "chevron.down") }.disabled(n == count - 1)
                Button { m.removeAnimation(e.id) } label: { Image(systemName: "xmark") }.help("Remove this build")
            }.buttonStyle(.plain)
            if on {
                Picker("Effect", selection: Binding(get: { e.anim }, set: { v in m.setAnimation(e.id) { $0.anim = v } })) { ForEach(Motion.effects, id: \.id) { Text($0.name).tag($0.id) } }
                Picker("Start", selection: Binding(get: { e.atrig }, set: { v in m.setAnimation(e.id) { $0.atrig = v } })) { ForEach(Motion.triggers, id: \.id) { Text($0.name).tag($0.id) } }
                HStack {
                    Text("Duration"); Slider(value: Binding(get: { e.adur }, set: { v in m.setAnimation(e.id) { $0.adur = (v * 10).rounded() / 10 } }), in: 0.2...3)
                    Text(String(format: "%.1fs", e.adur)).monospacedDigit().frame(width: 34, alignment: .trailing)
                }
                HStack {
                    Text("Delay"); Slider(value: Binding(get: { e.adel }, set: { v in m.setAnimation(e.id) { $0.adel = (v * 10).rounded() / 10 } }), in: 0...5)
                    Text(String(format: "%.1fs", e.adel)).monospacedDigit().frame(width: 34, alignment: .trailing)
                }
            } else {
                Text("\(Motion.effectName(e.anim)) · \(Motion.triggers.first { $0.id == e.atrig }?.name ?? "On click")").font(.fo(.caption)).foregroundStyle(.secondary)
            }
        }
        .font(.fo(.caption))
        .padding(8).background(on ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04), in: .rect(cornerRadius: 8))
        .contentShape(.rect).onTapGesture { m.select(e.id) }
    }

    // MARK: timings
    var timings: some View {
        section("TIMINGS") {
            Button { rehearse() } label: { Label("Rehearse timings", systemImage: "stopwatch").frame(maxWidth: .infinity) }.buttonStyle(.glass)
                .help("Run through the show; FreeOffice records how long you spend on each slide")
            let secs = m.slides[m.cur].secs, total = m.slides.reduce(0) { $0 + $1.secs }
            if total > 0 {
                HStack {
                    Text("This slide \(fmt(secs)) · whole show \(fmt(total))").font(.fo(.caption)).foregroundStyle(.secondary).monospacedDigit()
                    Spacer()
                    Button("Clear") { for i in m.slides.indices { m.slides[i].secs = 0 }; m.deck.auto = false }.font(.fo(.caption)).buttonStyle(.plain).foregroundStyle(Color.accentColor)
                }
                Toggle("Play by itself using timings", isOn: $m.deck.auto).font(.fo(.callout))
            }
            Toggle("Loop until Esc", isOn: $m.deck.loop).font(.fo(.callout)).help("Start again after the last slide — good for kiosks")
        }
    }
    func fmt(_ s: Double) -> String { let t = Int(s.rounded()); return String(format: "%d:%02d", t / 60, t % 60) }
    func rehearse() {
        Presenter.start(m.slides, m.deck, m.images, from: 0, rehearse: true) { [weak m] times in
            guard let m = m else { return }
            var s = m.slides; for i in s.indices where i < times.count { s[i].secs = (times[i] * 10).rounded() / 10 }
            m.slides = s; m.deck.auto = true
        }
    }
}
