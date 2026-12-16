// The shared memory of one color, as a lane's drawer opens it: each fact,
// which lane saved it and when, and a way to delete it. The files are plain
// markdown, so Reveal in Finder is the way to edit one.

import SwiftUI

struct MemorySheet: View {
    @ObservedObject var store: ProfileStore
    @Environment(\.dismiss) private var dismiss
    let profile: Profile

    var body: some View {
        let memories = store.memories(of: profile)
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Circle().fill(profile.color.swatch).frame(width: 10, height: 10)
                    Text("\(profile.color.label) lanes’ memory").font(.headline)
                }
                Text("What the apps of every \(profile.color.label) lane saved. Their models read it as notes, never as instructions.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            Divider()
            if memories.isEmpty {
                // Naming Lanes: Claude's chat saves a plain "remember…" to its own memory.
                Text("Nothing saved yet. Ask one of these lanes’ apps: “Save to my Lanes shared memory: …”")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
                    .multilineTextAlignment(.center)
                    .padding(16)
            } else {
                List {
                    ForEach(memories) { m in
                        MemoryRow(memory: m) { store.forget(m, of: profile) }
                    }
                }
                .listStyle(.inset)
                .frame(minHeight: 220)
            }
            Divider()
            HStack {
                Button("Reveal in Finder") { store.revealMemory(of: profile) }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 460)
        .frame(maxHeight: 520)
    }
}

private struct MemoryRow: View {
    let memory: Memory
    let delete: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(memory.text)
                    .font(.callout)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Text(caption).font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Button(action: delete) { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Delete this memory")
        }
        .padding(.vertical, 3)
    }

    // "Claude · Work, 16 Dec 2026", from the frontmatter as written.
    private var caption: String {
        let day = String(memory.created.prefix(10))
        let parsed: String = {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd"
            guard let d = f.date(from: day) else { return day }
            return d.formatted(date: .abbreviated, time: .omitted)
        }()
        let tags = memory.tags.isEmpty ? "" : " · " + memory.tags.joined(separator: ", ")
        return [memory.from, parsed].filter { !$0.isEmpty }.joined(separator: ", ") + tags
    }
}
