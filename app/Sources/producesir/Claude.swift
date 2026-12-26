// Talks to the user's own Claude Code, run in the background with only the produceSir tools.
// Claude Code uses the user's Claude sign-in; an API key from the Keychain is passed along only if one was saved.

import AppKit
import Foundation
import Security

let readTools: Set<String> = ["get_set_state", "get_clip_notes", "get_device_params", "list_sounds", "undo"]
let alwaysAsk: Set<String> = ["delete", "record"]  // plus any call carrying confirmed=true

let panelPrompt = """
You are produceSir, inside a small floating panel next to Ableton Live. Follow the produceSir tool instructions.
Panel rules:
- Plain short sentences only. No markdown, no lists of numbers, no headings.
- The panel itself shows Approve and Cancel before your first change, so do not ask "OK?" in text: say in one or two \
sentences what you are about to do, then call the tool. If the user cancels, stop and say nothing was changed.
- For tools that take confirmed, pass confirmed=true directly: the panel asks the user every time.
- When you need the user to pick, put the choices on the last line as: CHOICES: first | second | third
"""

struct Entry: Identifiable {
    enum Kind { case user, claude, note, problem }
    let id = UUID()
    var kind: Kind
    var text: String
}

struct Approval {
    let requestID: String
    let tool: String
    let input: [String: Any]
    let summary: String
}

enum Sign { case checking, missing, signedOut, ready }
enum Light { case red, amber, green }

final class Session: ObservableObject {
    @Published var entries: [Entry] = []
    @Published var approval: Approval?
    @Published var choices: [String] = []
    @Published var busy = false
    @Published var explain = false
    @Published var sign: Sign = .checking
    @Published var light: Light = .red
    @Published var open = true  // the panel is showing (toggled from Sir in the menu bar)
    @Published var scriptInstalled = false  // Ableton's folder holds this version of the script
    @Published var needsRestart = false  // Ableton is still running an older copy of it
    @Published var everConnected = false
    @Published var connecting = false  // the Connect screen is working through its steps
    @Published var connectProblem: String?
    @Published var keyEntry = false  // the user chose "Use an API key instead"
    let voice = Voice()

    init() { voice.onDone = { [weak self] in self?.send($0, spoken: true) } }

    private var process: Process?
    private var input: FileHandle?
    private var buffer = Data()
    private var approvedThisRequest = false

    // MARK: finding things

    private static func find(_ name: String) -> String? {
        let home = NSHomeDirectory()
        return ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.claude/local"]
            .map { "\($0)/\(name)" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Where the produceSir server lives. ponytail: a folder path written by build.sh; the installer (Milestone 4)
    /// replaces this with a bundled copy.
    private static var root: String? {
        ProcessInfo.processInfo.environment["PRODUCESIR_ROOT"] ?? Bundle.main.object(forInfoDictionaryKey: "ProduceSirRoot") as? String
    }

    private var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        if let key = Keychain.read() { env["ANTHROPIC_API_KEY"] = key }
        return env
    }

    // MARK: sign-in

    func checkSignIn() {
        guard let claude = Self.find("claude") else { sign = .missing; return }
        if Keychain.read() != nil { sign = .ready; return }
        DispatchQueue.global().async {
            let out = Self.run(claude, ["auth", "status"])
            let json = (try? JSONSerialization.jsonObject(with: Data(out.utf8))) as? [String: Any]
            let ok = json?["loggedIn"] as? Bool ?? false
            DispatchQueue.main.async { self.sign = ok ? .ready : .signedOut }
        }
    }

    /// Opens Claude's own sign-in in the browser; this app never sees the password.
    func signIn() {
        guard let claude = Self.find("claude") else { return }
        DispatchQueue.global().async {
            _ = Self.run(claude, ["auth", "login"])
            DispatchQueue.main.async { self.checkSignIn() }
        }
    }

    func saveKey(_ key: String) {
        keyEntry = false
        Keychain.save(key.trimmingCharacters(in: .whitespacesAndNewlines))
        checkSignIn()
    }

    private static func run(_ path: String, _ args: [String]) -> String {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: Ableton status light

    private static let installed = NSHomeDirectory() + "/Music/Ableton/User Library/Remote Scripts/producesir"
    private static let connection = NSHomeDirectory() + "/.producesir/connection.json"
    private static var bundled: String? { root.map { $0 + "/remote_script/producesir" } }

    /// The Connect screen shows until all of this is in place.
    var needsConnect: Bool { !scriptInstalled || sign == .signedOut || needsRestart || !everConnected }

    func checkAbleton() {
        let live = NSRunningApplication.runningApplications(withBundleIdentifier: "com.ableton.live").first
        let running = live != nil, launched = live?.launchDate
        DispatchQueue.global().async {
            let fm = FileManager.default
            let names = (Self.bundled.flatMap { try? fm.contentsOfDirectory(atPath: $0) } ?? []).filter { $0.hasSuffix(".py") }
            let same = !names.isEmpty && names.allSatisfy { fm.contentsEqual(atPath: "\(Self.bundled!)/\($0)", andPath: "\(Self.installed)/\($0)") }
            let changed = names.compactMap { (try? fm.attributesOfItem(atPath: "\(Self.installed)/\($0)"))?[.modificationDate] as? Date }.max()
            // Ableton writes this file each time it starts the script, and removes it when the script is switched off.
            // The panel must not test the port by connecting: the script serves one connection at a time, so a test
            // connection cuts off a request that is in progress.
            let started = (try? fm.attributesOfItem(atPath: Self.connection))?[.modificationDate] as? Date
            let open = running && started != nil && started! >= (launched ?? .distantPast)
            let light: Light = !running ? .red : open ? .green : .amber
            let stale = open && (changed ?? .distantPast) > (started ?? .distantFuture)
            DispatchQueue.main.async {
                if self.light != light { self.light = light }
                if self.scriptInstalled != same { self.scriptInstalled = same }
                if self.needsRestart != stale { self.needsRestart = stale }
                if self.everConnected != (started != nil) { self.everConnected = started != nil }
            }
        }
    }

    /// The one Connect button: adds the script to Ableton, signs in to Claude, opens Ableton. Picking producesir in
    /// Ableton's Settings is the one step Ableton gives no way to do for the user.
    func connect() {
        connecting = true
        connectProblem = nil
        if !scriptInstalled, let bundled = Self.bundled {
            let fm = FileManager.default
            do {
                try fm.createDirectory(atPath: Self.installed, withIntermediateDirectories: true)
                for name in try fm.contentsOfDirectory(atPath: bundled) where name.hasSuffix(".py") {
                    let to = "\(Self.installed)/\(name)"
                    if fm.fileExists(atPath: to) { try fm.removeItem(atPath: to) }
                    try fm.copyItem(atPath: "\(bundled)/\(name)", toPath: to)
                    try fm.setAttributes([.modificationDate: Date()], ofItemAtPath: to)  // so an Ableton started earlier counts as out of date
                }
            } catch {
                connectProblem = "I couldn't copy produceSir into Ableton's folder. Open Ableton once so it makes its User Library, then press Connect again."
            }
        }
        if sign == .signedOut { signIn() }
        if NSRunningApplication.runningApplications(withBundleIdentifier: "com.ableton.live").isEmpty { AbletonSettings.switchOn() }
        if light == .red, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.ableton.live") {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
        checkAbleton()
    }

    var lightHelp: String {
        switch light {
        case .green: return "Connected to Ableton."
        case .amber: return "Ableton is open but produceSir is not switched on. In Ableton press Cmd+comma, choose Tempo & MIDI, and pick producesir under Control Surface."
        case .red: return "Ableton is not running. Open Ableton Live and I'll connect by myself."
        }
    }

    // MARK: the conversation

    private func start() -> Bool {
        if process?.isRunning == true { return true }
        guard let claude = Self.find("claude"), let uv = Self.find("uv"), let root = Self.root else {
            say(.problem, "Part of produceSir is missing on this Mac. Run the installer again.")
            return false
        }
        let config: [String: Any] = ["mcpServers": ["producesir": ["command": uv, "args": ["run", "--directory", root, "producesir"]]]]
        let configText = String(decoding: (try? JSONSerialization.data(withJSONObject: config)) ?? Data(), as: UTF8.self)
        let p = Process(), stdin = Pipe(), stdout = Pipe()
        p.executableURL = URL(fileURLWithPath: claude)
        p.arguments = ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
                       "--mcp-config", configText, "--strict-mcp-config", "--tools", "", "--setting-sources", "",
                       "--permission-prompt-tool", "stdio",  // permission questions arrive here as control_request lines
                       "--allowedTools", readTools.map { "mcp__producesir__\($0)" }.joined(separator: ","),
                       "--append-system-prompt", panelPrompt, "--model", "sonnet"]
        p.environment = environment
        p.currentDirectoryURL = FileManager.default.temporaryDirectory
        p.standardInput = stdin
        p.standardOutput = stdout
        p.standardError = FileHandle.nullDevice
        stdout.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            DispatchQueue.main.async { self?.received(data) }
        }
        p.terminationHandler = { [weak self] _ in DispatchQueue.main.async { self?.busy = false } }
        do { try p.run() } catch {
            say(.problem, "Claude could not be started. Open the Terminal app, type claude, and check it opens.")
            return false
        }
        process = p
        input = stdin.fileHandleForWriting
        return true
    }

    private func write(_ object: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return }
        input?.write(data + Data("\n".utf8))
    }

    func send(_ text: String, spoken: Bool = false) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !busy, start() else { return }
        voice.stop(send: false)  // the microphone is never open while a request runs, so a voice command can't land in a take
        say(.user, text)
        choices = []
        approvedThisRequest = false
        busy = true
        let note = explain ? "\n\n(Explain mode is ON: after each change add one last line starting \"What Ableton did:\" in real Ableton terms.)" : ""
        let heard = spoken ? "\n\n(This request was spoken and turned into text by speech recognition, so a word may be misheard, often a musical or Ableton word replaced by something that sounds like it. Read it by sound and musical sense and carry on. Only if it still makes no sense, say what you heard and ask them to say it again.)" : ""
        write(["type": "user", "message": ["role": "user", "content": text + note + heard]])
    }

    func undo() { send("Undo") }

    /// Stop the request that is running. Claude is interrupted mid-way; the conversation carries on afterwards.
    /// What Ableton already changed stays changed, so the note points at Undo.
    func stop() {
        guard busy else { return }
        stopping = true
        if approval != nil { answer(allow: false) }
        write(["type": "control_request", "request_id": UUID().uuidString, "request": ["subtype": "interrupt"]])
        say(.note, "Stopped. If something already changed, press Undo to take it back.")
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in  // Claude did not answer the interrupt: end it
            guard let self, self.stopping, self.busy else { return }
            self.process?.terminate()
            self.stopping = false
        }
    }
    private var stopping = false

    /// The user pressed Approve or Cancel. Approving covers the rest of this request, except the always-ask tools.
    func decide(allow: Bool) {
        if allow { approvedThisRequest = true }
        answer(allow: allow)
    }

    private func answer(allow: Bool) {
        guard let a = approval else { return }
        approval = nil
        let response: [String: Any] = allow
            ? ["behavior": "allow", "updatedInput": a.input]
            : ["behavior": "deny", "message": "The user pressed Cancel. Change nothing and say so briefly."]
        write(["type": "control_response", "response": ["subtype": "success", "request_id": a.requestID, "response": response]])
    }

    private func say(_ kind: Entry.Kind, _ text: String) { entries.append(Entry(kind: kind, text: text)) }

    private func received(_ data: Data) {
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = buffer.subdata(in: buffer.startIndex..<newline)
            buffer.removeSubrange(buffer.startIndex...newline)
            if let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] { handle(object) }
        }
    }

    private func handle(_ m: [String: Any]) {
        switch m["type"] as? String {
        case "assistant":
            let content = (m["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
            for block in content where block["type"] as? String == "text" {
                showReply(block["text"] as? String ?? "")
            }
        case "control_request":
            guard let id = m["request_id"] as? String, let request = m["request"] as? [String: Any],
                  request["subtype"] as? String == "can_use_tool" else { return }
            let tool = (request["tool_name"] as? String ?? "").replacingOccurrences(of: "mcp__producesir__", with: "")
            let input = request["input"] as? [String: Any] ?? [:]
            let risky = alwaysAsk.contains(tool) || input["confirmed"] as? Bool == true
            approval = Approval(requestID: id, tool: tool, input: input, summary: Self.summary(tool, input, risky))
            if readTools.contains(tool) || (approvedThisRequest && !risky) { answer(allow: true) }
            else if !open { open = true }  // a real question brings the panel back (shown over Ableton, never over other apps)
        case "result":
            busy = false
            if stopping { stopping = false; return }  // an interrupted request reports itself as an error; it is not one
            if m["is_error"] as? Bool == true {
                let text = m["result"] as? String ?? ""
                if text.lowercased().contains("authenticate") { sign = .signedOut }
                else { say(.problem, "Claude ran into a problem and stopped. Try that again in a moment.") }
            }
        default: break
        }
    }

    private func showReply(_ raw: String) {
        var lines = raw.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n")
        if let last = lines.last, last.hasPrefix("CHOICES:") {
            choices = last.dropFirst("CHOICES:".count).split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            lines.removeLast()
        }
        let text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { say(.claude, text); voice.speak(text) }
    }

    /// The line on the Approve card. Claude's own sentence above it says what will happen; this names the risk.
    private static func summary(_ tool: String, _ input: [String: Any], _ risky: Bool) -> String {
        switch tool {
        case "delete": return "This removes something from your song. You can undo it."
        case "record": return "This starts recording \(input["bars"] as? Int ?? 8) bars."
        default: return risky ? "This replaces something already in your song. You can undo it." : "Go ahead with this?"
        }
    }
}

/// The optional API key, kept in the macOS Keychain and nowhere else.
enum Keychain {
    private static let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                               kSecAttrService as String: "producesir", kSecAttrAccount as String: "anthropic-api-key"]

    static func read() -> String? {
        var q = query
        q[kSecReturnData as String] = true
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    static func save(_ key: String) {
        SecItemDelete(query as CFDictionary)
        guard !key.isEmpty else { return }
        var q = query
        q[kSecValueData as String] = Data(key.utf8)
        SecItemAdd(q as CFDictionary, nil)
    }
}

/// Picks producesir as a Control Surface for the user by writing Ableton's own settings file. Ableton has no official
/// way to do this, so it is careful: only while Ableton is closed (Ableton rewrites the file when it quits), only if
/// the file ends exactly as expected (7 slots of script, input, output), and a backup is kept beside it. Anything
/// unexpected changes nothing and the Connect screen shows the manual step instead.
/// Seen on Live 12.4.6: the file ends with 21 length-prefixed UTF-16 strings and four zero bytes.
enum AbletonSettings {
    static func switchOn() {
        let fm = FileManager.default, base = NSHomeDirectory() + "/Library/Preferences/Ableton"
        let folders = ((try? fm.contentsOfDirectory(atPath: base)) ?? []).filter { $0.hasPrefix("Live ") }
        // the version used last
        let newest = folders.max { a, b in
            let date = { (f: String) in (try? fm.attributesOfItem(atPath: "\(base)/\(f)/Preferences.cfg"))?[.modificationDate] as? Date ?? .distantPast }
            return date(a) < date(b)
        }
        guard let newest else { return }
        switchOn(file: "\(base)/\(newest)/Preferences.cfg")
    }

    @discardableResult static func switchOn(file: String) -> Bool {
        let fm = FileManager.default, backup = file + ".before-producesir"
        guard let old = fm.contents(atPath: file), let new = adding(to: [UInt8](old)) else { return false }
        try? fm.removeItem(atPath: backup)
        guard (try? fm.copyItem(atPath: file, toPath: backup)) != nil else { return false }  // no backup, no change
        return (try? Data(new).write(to: URL(fileURLWithPath: file), options: .atomic)) != nil
    }

    /// The file with producesir in the first free slot; nil if it is already there or the file is not as expected.
    static func adding(to d: [UInt8]) -> [UInt8]? {
        guard d.count > 200, d.suffix(4).allSatisfy({ $0 == 0 }) else { return nil }
        let end = d.count - 4
        func slots(from p: Int) -> [String]? {
            var q = p, out: [String] = []
            while out.count < 21, q + 4 <= end {
                let n = Int(d[q]) | Int(d[q + 1]) << 8 | Int(d[q + 2]) << 16 | Int(d[q + 3]) << 24
                guard n > 0, n <= 200, q + 4 + 2 * n <= end,
                      let s = String(bytes: d[(q + 4)..<(q + 4 + 2 * n)], encoding: .utf16LittleEndian),
                      !s.unicodeScalars.contains(where: { $0.value < 32 }) else { return nil }
                out.append(s)
                q += 4 + 2 * n
            }
            return out.count == 21 && q == end ? out : nil
        }
        for p in stride(from: end - 84, to: max(end - 6000, 0), by: -1) {
            guard var s = slots(from: p) else { continue }
            let scripts = stride(from: 0, to: 21, by: 3).map { s[$0] }
            guard !scripts.contains("producesir"), let free = scripts.firstIndex(of: "None") else { return nil }
            s[free * 3] = "producesir"
            var out = Array(d[..<p])
            for text in s {
                let n = text.utf16.count
                out += [UInt8(n & 255), UInt8(n >> 8 & 255), UInt8(n >> 16 & 255), UInt8(n >> 24 & 255)]
                out += text.utf16.flatMap { [UInt8($0 & 255), UInt8($0 >> 8)] }
            }
            return out + [0, 0, 0, 0]
        }
        return nil
    }
}
