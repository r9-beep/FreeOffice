// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import AppKit

/// Keeps the Design Ideas for the current slide up to date as you edit.
@MainActor final class DesignerModel: ObservableObject {
    @Published var read: SlideRead?
    @Published var ideas: [DesignIdea] = []
    @Published var thinking = false
    @Published var aiRead = false
    @Published var tightening = false
    @Published var hasData = false
    @Published var message: String?
    let images = ImageCache()
    private var key = ""
    private var work: DispatchWorkItem?

    func signature(_ m: SlidesModel) -> String {
        let s = m.slides[m.cur]
        let texts = s.els.filter { $0.type == "text" }.map { DocLinks.plain($0.text) }.joined(separator: "|")
        let imgs = s.els.filter { $0.type == "image" && !$0.fit }.map { String($0.src.hashValue) }.joined(separator: ",")
        return "\(s.id)#\(m.deck.theme)#\(texts)#\(imgs)"
    }
    func schedule(_ m: SlidesModel) { work?.cancel(); let w = DispatchWorkItem { [weak self, weak m] in if let m = m { self?.refresh(m) } }; work = w; DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: w) }
    func refresh(_ m: SlidesModel, force: Bool = false) {
        let k = signature(m); guard force || k != key else { return }
        key = k
        let r = SlideReader.read(m.slides[m.cur].els)
        read = r; aiRead = false
        hasData = m.slides[m.cur].els.contains { $0.type == "chart" || $0.type == "table" }
        ideas = hasData ? [] : DesignModels.ideas(for: r, theme: m.theme)       // a slide with a table or chart is already designed
        guard DesignAI.available, !r.isEmpty, !hasData else { return }
        thinking = true
        Task { @MainActor in
            let ai = await DesignAI.classify(r)
            guard self.key == k else { return }
            thinking = false
            guard let ai = ai else { return }
            aiRead = true
            if ai != r.intent { var r2 = r; r2.aiIntent = ai; read = r2; ideas = DesignModels.ideas(for: r2, theme: m.theme) }
        }
    }
    func apply(_ idea: DesignIdea, to m: SlidesModel) {
        m.applyDesign(idea); message = "Applied “\(idea.name)” — ⌘Z to undo"
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.message = nil }
    }
    /// Rewrites long bullets with Apple Intelligence, in place on the slide.
    func tighten(_ m: SlidesModel) {
        guard let r = read else { return }
        let long = r.bullets.filter { $0.split(separator: " ").count > 7 }
        guard !long.isEmpty else { message = "The wording is already short."; return }
        tightening = true
        Task { @MainActor in
            let out = await DesignAI.tighten(long)
            tightening = false
            guard let out = out else { message = "Couldn't tighten that just now."; return }
            var els = m.slides[m.cur].els
            for (old, new) in zip(long, out) { for i in els.indices where els[i].type == "text" && els[i].text.contains(old) { els[i].text = els[i].text.replacingOccurrences(of: old, with: new) } }
            m.slides[m.cur].els = els
            message = "Tightened \(out.count) bullet\(out.count == 1 ? "" : "s") — ⌘Z to undo"
            refresh(m, force: true)
        }
    }
}

struct DesignerPanel: View {
    @ObservedObject var m: SlidesModel
    @ObservedObject var d: DesignerModel
    var onClose: () -> Void

    var summary: String {
        guard let r = d.read, !r.isEmpty else { return "Add a title or some text and ideas appear here." }
        var bits = [r.effectiveIntent.label]
        if !r.bullets.isEmpty { bits.append("\(r.bullets.count) point\(r.bullets.count == 1 ? "" : "s")") }
        if !r.images.isEmpty { bits.append("\(r.images.count) photo\(r.images.count == 1 ? "" : "s")") }
        if let s = r.stat { bits.append("key number \(s.value)") }
        return bits.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Design Ideas", systemImage: "wand.and.sparkles").font(.fo(.headline))
                Spacer()
                Button { d.refresh(m, force: true) } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.plain).help("Read the slide again")
                Button(action: onClose) { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("READING YOUR SLIDE").font(.fo(.caption2).weight(.semibold)).foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    Text(summary).font(.fo(.callout)).lineLimit(2)
                    if d.thinking { ProgressView().controlSize(.mini) }
                }
                if d.aiRead { Label("Read with Apple Intelligence", systemImage: "apple.intelligence").font(.fo(.caption)).foregroundStyle(.secondary) }
            }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading).background(.thinMaterial, in: .rect(cornerRadius: 12))
            if DesignAI.available, let r = d.read, r.bullets.contains(where: { $0.split(separator: " ").count > 7 }) {
                Button { d.tighten(m) } label: { Label(d.tightening ? "Tightening…" : "Tighten wording", systemImage: "text.badge.minus").frame(maxWidth: .infinity) }
                    .buttonStyle(.glass).disabled(d.tightening).help("Apple Intelligence shortens long bullets, keeping their meaning")
            }
            if d.hasData { Text("This slide has a table or chart, so Designer leaves its layout alone.").font(.fo(.caption)).foregroundStyle(.secondary) }
            if let msg = d.message { Text(msg).font(.fo(.caption)).foregroundStyle(.secondary) }
            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(d.ideas) { idea in
                        Button { d.apply(idea, to: m) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                SlideThumb(slide: Slide(els: idea.els, bg: idea.bg), deck: m.deck, number: m.cur + 1, images: d.images, width: 244)
                                    .clipShape(.rect(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.15))).shadow(color: .black.opacity(0.15), radius: 4, y: 2)
                                Text(idea.name).font(.fo(.caption)).foregroundStyle(.secondary)
                            }.contentShape(.rect)
                        }.buttonStyle(.plain).help("Apply this design")
                    }
                    if d.ideas.isEmpty, d.read?.isEmpty == false { Text("No ideas for this slide yet.").foregroundStyle(.secondary).font(.fo(.callout)).padding(.top, 20) }
                }.padding(.bottom, 10)
            }
            Text("Designs use your theme. Nothing leaves your Mac.").font(.fo(.caption2)).foregroundStyle(.secondary)
        }
        .padding(14).frame(width: 276).frame(maxHeight: .infinity, alignment: .top)
        .background(.ultraThinMaterial)
        .onAppear { d.refresh(m, force: true) }
        .onChange(of: m.slides) { _, _ in d.schedule(m) }
        .onChange(of: m.selected) { _, _ in d.refresh(m) }
        .onChange(of: m.deck.theme) { _, _ in d.refresh(m, force: true) }
    }
}
