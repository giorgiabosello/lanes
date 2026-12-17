// lanes-mcp's hook modes, for Claude Code and Codex, which use the same hook
// format and run them on every session of the lane, in the terminal and in
// the apps: Claude's Code tab, and ChatGPT's Work when the chat runs on this
// Mac. A Work chat in the cloud doesn't run them (both seen 2026-12-16): its
// model uses the server's tools instead:
//
//   lanes-mcp hook prompt --lane <folder> --lanes <path to lanes>
//       UserPromptSubmit. Lanes itself searches the memory with the user's
//       message and adds the matches to the context: the model doesn't have
//       to choose to look. Keeps the message for `stop`.
//   lanes-mcp hook stop --lane <folder> --lanes <path to lanes>
//       Stop. Never blocks, so the answer doesn't change. Refreshes the
//       snapshot, and starts `extract` in the background on the message.
//   lanes-mcp extract --lane <folder> --lanes <path> <job>
//       Asks the lane's own vendor (`lanes claude`, `lanes codex`) for the
//       durable facts in the message, and saves the new ones, tagged auto
//       (they stay out of the snapshot: see MemoryHooks.autoTag).
//       A Claude conversation never goes to OpenAI, or the other way round.
//   lanes-mcp snapshot --lane <folder> [--clear]
//       Writes the color's memory into a marked section of the lane's
//       CLAUDE.md or AGENTS.md, which every session loads at its start.
//   lanes-mcp shared --lane <folder> <file>
//       Prints "shared" when another lane, or Claude Code or Codex outside
//       Lanes, reads the same file: bin/lanes then keeps its hooks out of it.
//
// A hook never fails the user's turn: every error is swallowed. Under
// LANES_MEMORY_EXTRACTOR (the extractor's own session) the hooks do nothing.

import Foundation

enum Hooks {
    static func run(_ args: [String], server: Server) -> Int32 {
        let env = ProcessInfo.processInfo.environment
        let mode = args.count > 2 ? args[2] : ""
        let lanes = value(after: "--lanes", in: args) ?? ""
        let lane = server.lane
        guard lane.exists else { return 0 }
        switch (args[1], mode) {
        case ("shared", _):
            // Printed, not an exit code: an older lanes-mcp without this mode
            // runs as a server and exits 0 too.
            if let file = args.last, shared(file, server: server) { print("shared") }
        // Not in a file another lane or app reads too: these hooks would run
        // there with this lane's memory and account, until bin/lanes takes
        // them out at the next launch.
        case ("hook", "prompt"):
            guard env["LANES_MEMORY_EXTRACTOR"] == nil, !shared(hooksFile(server), server: server) else { return 0 }
            prompt(server: server)
        case ("hook", "stop"):
            guard env["LANES_MEMORY_EXTRACTOR"] == nil, !shared(hooksFile(server), server: server) else { return 0 }
            stop(server: server, lanes: lanes)
        case ("extract", _):
            if let job = args.last, job.hasSuffix(".json") { extract(server: server, lanes: lanes, job: job) }
        case ("snapshot", _):
            snapshot(server: server, clear: args.contains("--clear"))
        default:
            return 2
        }
        return 0
    }

    static func value(after flag: String, in args: [String]) -> String? {
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    // ---- paths ----

    static func pendingDir(_ server: Server) -> String { server.lanesDir + "/memory/.pending" }

    // One file per lane and session: two sessions never share a message.
    static func pendingFile(_ server: Server, session: String) -> String {
        let safe = String((server.lane.folder + "-" + session).map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" })
        return pendingDir(server) + "/" + safe + ".json"
    }

    static func extractorOff(_ server: Server) -> Bool {
        FileManager.default.fileExists(atPath: server.lanesDir + "/.memory-extractor-off")
    }

    // ---- prompt ----

    static func prompt(server: Server) {
        guard let input = readInput(), let message = input["prompt"] as? String else { return }
        let session = input["session_id"] as? String ?? "none"
        try? FileManager.default.createDirectory(atPath: pendingDir(server), withIntermediateDirectories: true)
        sweep(pendingDir(server))
        if let data = try? JSONSerialization.data(withJSONObject: ["prompt": message]) {
            try? data.write(to: URL(fileURLWithPath: pendingFile(server, session: session)), options: .atomic)
        }
        let found = server.store.recall(message, limit: MemoryHooks.injectLimit)
        guard let context = MemoryHooks.context(found) else { return }
        let out: [String: Any] = ["hookSpecificOutput": ["hookEventName": "UserPromptSubmit", "additionalContext": context]]
        if let data = try? JSONSerialization.data(withJSONObject: out) {
            FileHandle.standardOutput.write(data + Data("\n".utf8))
        }
    }

    // Messages whose session never reached Stop (it was closed mid-turn),
    // after a day.
    static func sweep(_ dir: String) {
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] {
            let path = dir + "/" + name
            if let date = (try? fm.attributesOfItem(atPath: path))?[.modificationDate] as? Date,
               date < Date().addingTimeInterval(-86400) { unlink(path) }
        }
    }

    // ---- stop ----

    static func stop(server: Server, lanes: String) {
        let input = readInput() ?? [:]
        snapshot(server: server, clear: false)
        if (input["stop_hook_active"] as? Bool) == true { return }
        let pending = pendingFile(server, session: input["session_id"] as? String ?? "none")
        guard FileManager.default.fileExists(atPath: pending) else { return }
        // One extraction per message: the file moves out of the way first.
        let job = pending.dropLast(5) + "-\(Int(Date().timeIntervalSince1970 * 1000)).json"
        guard rename(pending, String(job)) == 0 else { return }
        let usage = FileManager.default.contents(atPath: server.lanesDir + "/usage.json")
        if extractorOff(server) || lanes.isEmpty
            || MemoryHooks.nearLimit(usageJSON: usage, name: server.lane.name, provider: server.lane.provider) {
            unlink(String(job))
            return
        }
        spawnDetached(CommandLine.arguments[0],
                      ["extract", "--lane", server.lane.folder, "--lanes", lanes, String(job)])
    }

    // Starts a process in its own session, so it outlives the hook and the
    // session that ran it, with nothing attached to its stdin or output.
    static func spawnDetached(_ path: String, _ args: [String]) {
        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSID))
        var files: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&files)
        for fd: Int32 in [0, 1, 2] {
            posix_spawn_file_actions_addopen(&files, fd, "/dev/null", fd == 0 ? O_RDONLY : O_WRONLY, 0)
        }
        var env = ProcessInfo.processInfo.environment
        env["LANES_MEMORY_EXTRACTOR"] = "1"
        let argv = ([path] + args).map { strdup($0) } + [nil]
        let envp = env.map { strdup("\($0.key)=\($0.value)") } + [nil]
        var pid: pid_t = 0
        _ = posix_spawn(&pid, path, &files, &attr, argv, envp)
        argv.forEach { free($0) }
        envp.forEach { free($0) }
        posix_spawn_file_actions_destroy(&files)
        posix_spawnattr_destroy(&attr)
    }

    // ---- extract ----

    static func extract(server: Server, lanes: String, job: String) {
        defer { unlink(job) }
        guard let data = FileManager.default.contents(atPath: job),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let message = (obj["prompt"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !message.isEmpty else { return }
        let store = server.store
        let ask = MemoryHooks.extractionPrompt(message: message, known: store.all())
        // A folder of its own, so the extractor's runs never mix with the
        // user's projects.
        let cwd = server.lanesDir + "/memory/.extract"
        try? FileManager.default.createDirectory(atPath: cwd, withIntermediateDirectories: true)
        let ref = "\(server.lane.provider):\(server.lane.name)"
        var output = ""
        // The prompt goes on stdin, never in the arguments: any user of this
        // Mac can read those with ps while the extractor runs.
        if server.lane.provider == "chatgpt" {
            let out = cwd + "/last-\(getpid()).txt"
            _ = runCapturing("/bin/zsh", [lanes, "codex", ref, "--", "exec", "--ephemeral", "--skip-git-repo-check",
                                          // As for Claude below: none of the lane's MCP servers
                                          // (config.toml; the sign-in is still the lane's) or hooks.
                                          "--ignore-user-config", "-c", "features.codex_hooks=false",
                                          "-s", "read-only", "-o", out, "-"], cwd: cwd, input: ask)
            output = (try? String(contentsOfFile: out, encoding: .utf8)) ?? ""
            unlink(out)
        } else {
            output = runCapturing("/bin/zsh", [lanes, "claude", ref, "--", "-p", "--model", "haiku",
                                               "--no-session-persistence", "--strict-mcp-config",
                                               // No tools: the message is only read, and the lane's own
                                               // permissions could let it run something.
                                               "--tools=",
                                               #"--mcp-config={"mcpServers":{}}"#,
                                               #"--settings={"disableAllHooks":true}"#], cwd: cwd, input: ask)
        }
        let facts = MemoryHooks.facts(from: output)
        for fact in facts {
            _ = try? store.remember(fact, tags: [MemoryHooks.autoTag], from: server.lane.label)
        }
    }

    // Runs a tool to the end, at most three minutes, with `input` on its
    // stdin, and returns its stdout.
    static func runCapturing(_ tool: String, _ args: [String], cwd: String, input: String = "") -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.currentDirectoryURL = URL(fileURLWithPath: cwd)
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        let stdin = Pipe()
        p.standardInput = stdin
        do { try p.run() } catch { return "" }
        // From another thread: a prompt bigger than the pipe's buffer would
        // otherwise wait on a tool that waits on us to read its output. If
        // the tool quits before reading it all, the write fails with EPIPE
        // instead of a SIGPIPE that kills this process.
        signal(SIGPIPE, SIG_IGN)
        DispatchQueue.global().async {
            try? stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8))
            try? stdin.fileHandleForWriting.close()
        }
        let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 180, execute: killer)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        killer.cancel()
        return String(decoding: data, as: UTF8.self)
    }

    // ---- snapshot ----

    // The file every session of the lane loads at its start.
    static func snapshotFile(_ server: Server) -> String {
        server.lane.provider == "chatgpt" ? server.lane.dir + "/codex-home/AGENTS.md"
                                          : server.lane.dir + "/claude-config/CLAUDE.md"
    }

    // The file with the hooks, as memory_hooks_file in bin/lanes.
    static func hooksFile(_ server: Server) -> String {
        server.lane.provider == "chatgpt" ? server.lane.dir + "/codex-home/hooks.json"
                                          : server.lane.dir + "/claude-config/settings.json"
    }

    // Writes only when the section changes; a file that would end up empty
    // and didn't exist before isn't created. A file that's a link (dotfiles
    // kept in a repo) stays one: its target is written. A file that's there
    // but can't be read as UTF-8 is left alone, or its text would be lost.
    // A file another lane or app reads too only loses Lanes' section.
    static func snapshot(server: Server, clear: Bool) {
        let clear = clear || shared(snapshotFile(server), server: server)
        let file = canonical(snapshotFile(server))
        let old = (try? String(contentsOfFile: file, encoding: .utf8))
        if old == nil && FileManager.default.fileExists(atPath: file) { return }
        let new = MemoryHooks.snapshot(old ?? "", memories: clear ? [] : server.store.all())
        guard new != (old ?? "") else { return }
        if new.isEmpty && old == nil { return }
        try? FileManager.default.createDirectory(atPath: (file as NSString).deletingLastPathComponent,
                                                 withIntermediateDirectories: true)
        try? Data(new.utf8).write(to: URL(fileURLWithPath: file), options: .atomic)
    }

    // ---- files read by more than one lane ----

    // True when `path`, one of the lane's files, is the same file as one
    // that another lane, or Claude Code or Codex outside Lanes, reads: a
    // link to it, its target, or both links into one dotfiles folder.
    // What Lanes writes there would reach them, with this lane's color and
    // account, so Lanes keeps its hooks and snapshot out of such a file.
    // A hard link is the same file too.
    static func shared(_ path: String, server: Server) -> Bool {
        let mine = canonical(path), mineID = fileID(mine)
        let profiles = server.lanesDir + "/profiles"
        var dirs = [server.home + "/.claude", server.home + "/.codex"]
        for folder in (try? FileManager.default.contentsOfDirectory(atPath: profiles)) ?? [] where folder != server.lane.folder {
            dirs += [profiles + "/" + folder + "/claude-config", profiles + "/" + folder + "/codex-home"]
        }
        let names = ["CLAUDE.md", "AGENTS.md", "settings.json", "hooks.json"]
        return dirs.contains { dir in
            names.contains {
                let other = canonical(dir + "/" + $0)
                return other == mine || (mineID != nil && fileID(other) == mineID)
            }
        }
    }

    // The path with every link in it followed, also when the file itself
    // doesn't exist yet: resolvingSymlinksInPath leaves such a path as it
    // is, so a folder linked into dotfiles would go unnoticed until its
    // first file is written. A dangling link gives its target.
    static func canonical(_ path: String, depth: Int = 0) -> String {
        var p = URL(fileURLWithPath: path).standardized.path
        for _ in 0..<16 {
            guard let dest = try? FileManager.default.destinationOfSymbolicLink(atPath: p) else { break }
            p = URL(fileURLWithPath: dest, relativeTo: URL(fileURLWithPath: (p as NSString).deletingLastPathComponent, isDirectory: true))
                .standardized.path
        }
        let parent = (p as NSString).deletingLastPathComponent
        guard parent != p, parent != "/", depth < 64 else { return p }
        return (canonical(parent, depth: depth + 1) as NSString).appendingPathComponent((p as NSString).lastPathComponent)
    }

    static func fileID(_ path: String) -> [Int]? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: path),
              let dev = (a[.deviceIdentifier] as? NSNumber)?.intValue,
              let ino = (a[.systemFileNumber] as? NSNumber)?.intValue else { return nil }
        return [dev, ino]
    }

    static func readInput() -> [String: Any]? {
        let data = FileHandle.standardInput.readDataToEndOfFile()
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}
