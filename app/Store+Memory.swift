// ProfileStore: the shared memory (`lanes memory`). The script registers
// lanes-mcp in each lane's app settings; the app shows where it's on, turns
// it on or off after asking, and shows each color's memories, which it reads
// and deletes itself (app/Memory.swift).

import AppKit

struct MemoryState: Identifiable, Equatable {
    enum State: String {
        case on, off, pendingOn = "pending-on", pendingOff = "pending-off", other, invalid, failed

        // On, or coming on at the lane's next launch: what its switch shows.
        var isOn: Bool { self == .on || self == .pendingOn }
    }
    let profile: String     // as shown
    let provider: String
    let state: State
    let color: String
    let file: String        // the app's config that Lanes writes to
    let folder: String      // the profile folder: Profile.id
    var id: String { folder }

    // `lanes memory --tsv`: name, provider, state, color, config file,
    // folder. "added" and "removed" are what on and off just did, so they
    // read as on and off.
    static func parse(tsv: String) -> [MemoryState] {
        tsv.split(separator: "\n").compactMap { line in
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 6 else { return nil }
            let raw = f[2] == "added" ? "on" : f[2] == "removed" ? "off" : f[2]
            guard let s = State(rawValue: raw) else { return nil }
            return MemoryState(profile: f[0], provider: f[1], state: s, color: f[3], file: f[4], folder: f[5])
        }
    }
}

extension ProfileStore {
    var memoryOn: [MemoryState] { memory.filter { $0.state.isOn } }
    var memoryOff: [MemoryState] { memory.filter { $0.state == .off || $0.state == .pendingOff } }

    func memoryState(of p: Profile) -> MemoryState? {
        p.isDefault ? nil : memory.first { $0.folder == p.id }
    }

    // One line for Settings.
    var memorySummary: String {
        if memory.isEmpty { return "Create a lane first." }
        let on = memoryOn.count, all = memory.count
        var s = on == 0 ? "Off" : on == all ? "On for every lane" : "On for \(on) of \(all) lanes"
        let waiting = memory.filter { $0.state == .pendingOn || $0.state == .pendingOff }.map(\.profile)
        if !waiting.isEmpty { s += ". " + Self.joined(waiting) + " catch" + (waiting.count == 1 ? "es" : "") + " up at the next launch" }
        let own = memory.filter { $0.state == .other }.map(\.profile)
        if !own.isEmpty { s += ". " + Self.joined(own) + (own.count == 1 ? " has" : " have") + " its own server named lanes" }
        let bad = memory.filter { $0.state == .invalid }.map(\.profile)
        if !bad.isEmpty { s += ". Can't read the settings of " + Self.joined(bad) }
        return s + "."
    }

    // The memories a lane sees: its color's.
    func memories(of p: Profile) -> [Memory] {
        MemoryStore(lanesDir: memoryRoot, color: p.colorName).all()
    }

    func forget(_ m: Memory, of p: Profile) {
        do {
            try MemoryStore(lanesDir: memoryRoot, color: p.colorName).forget(m.id)
        } catch {
            errorMessage = "Couldn't delete that memory: \(error.localizedDescription)"
        }
        objectWillChange.send()
    }

    func revealMemory(of p: Profile) {
        let dir = MemoryStore(lanesDir: memoryRoot, color: p.colorName).dir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([dir])
    }

    func checkMemory() {
        memoryForNewLanes = FileManager.default.fileExists(atPath: memoryRoot + "/.memory-new-lanes")
        memoryExtractor = !FileManager.default.fileExists(atPath: memoryRoot + "/.memory-extractor-off")
        runMemory(["--tsv"])
    }

    // Whether the Stop hook asks the lane's own model for new facts after
    // each message. It costs a little of that lane's usage, so it pauses
    // near a limit on its own.
    func setMemoryExtractor(_ on: Bool) {
        guard live, let lanes = scriptPath else { return }
        memoryExtractor = on
        DispatchQueue.global(qos: .userInitiated).async {
            _ = try? runTool("/bin/zsh", [lanes, "memory", "extractor", on ? "on" : "off"], env: ["LANES_FROM_CHOOSER": "1"])
            let now = !FileManager.default.fileExists(atPath: self.memoryRoot + "/.memory-extractor-off")
            DispatchQueue.main.async { self.memoryExtractor = now }
        }
    }

    // Whether lanes created from now on start with the memory on. Nothing
    // existing changes, so no need to ask.
    func setMemoryForNewLanes(_ on: Bool) {
        guard live, let lanes = scriptPath else { return }
        memoryForNewLanes = on
        DispatchQueue.global(qos: .userInitiated).async {
            _ = try? runTool("/bin/zsh", [lanes, "memory", "new-lanes", on ? "on" : "off"], env: ["LANES_FROM_CHOOSER": "1"])
            let now = FileManager.default.fileExists(atPath: self.memoryRoot + "/.memory-new-lanes")
            DispatchQueue.main.async { self.memoryForNewLanes = now }
        }
    }

    // Asks first, naming the lanes whose settings change: every lane that
    // isn't there yet (Settings), or just one (its drawer).
    func confirmMemory(on: Bool, only lane: Profile? = nil) {
        var targets = on ? memoryOff : memoryOn
        if let lane { targets = targets.filter { $0.folder == lane.id } }
        guard !targets.isEmpty else { return }
        let alert = NSAlert()
        let names = Self.joined(targets.map { "\($0.profile) (\(Providers.named($0.provider).name))" })
        alert.messageText = on ? "Give your lanes a shared memory?" : "Turn off the shared memory?"
        alert.informativeText = on
            ? "Lanes adds its memory server to the app settings of \(names), and keeps a copy of each file it changes. "
              + "Lanes of the same color share what their apps remember; nothing crosses to another color. "
              + "A lane that's open picks it up the next time it starts."
            : "Lanes removes its memory server from the app settings of \(names). The memories stay in the Lanes folder."
        alert.addButton(withTitle: on ? "Turn On" : "Turn Off")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        runMemory([on ? "on" : "off", "--tsv"] + targets.map { "\($0.provider):\($0.profile)" })
    }

    private func runMemory(_ args: [String]) {
        guard live, let lanes = scriptPath else { return }
        isUpdatingMemory = true
        DispatchQueue.global(qos: .userInitiated).async {
            // With --tsv the script exits 0; a file it couldn't write comes
            // back as a "failed" row.
            let out = (try? runTool("/bin/zsh", [lanes, "memory"] + args, env: ["LANES_FROM_CHOOSER": "1"])) ?? ""
            DispatchQueue.main.async {
                self.isUpdatingMemory = false
                let rows = MemoryState.parse(tsv: out)
                if args.first == "--tsv" {
                    self.memory = rows
                    return
                }
                var all = self.memory
                for r in rows {
                    if let i = all.firstIndex(where: { $0.id == r.id }) { all[i] = r } else { all.append(r) }
                }
                self.memory = all
                if rows.contains(where: { $0.state == .failed }) {
                    self.errorMessage = "Lanes couldn't write some apps' settings. Run lanes memory in the Terminal to see which."
                } else if args.first == "on" && rows.isEmpty {
                    self.errorMessage = "Lanes couldn't install its memory server. Run lanes memory on in the Terminal to see why."
                }
            }
        }
    }
}
