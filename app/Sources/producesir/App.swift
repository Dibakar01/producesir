// The produceSir panel: one small translucent window that floats above Ableton.

import AppKit
import Combine
import AVFoundation
import Speech
import SwiftUI

@main
enum Main {
    static func main() {
        // Self-check for the settings writer: `producesir --switch-on <a copy of Preferences.cfg>` edits that copy and exits.
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--switch-on" {
            exit(AbletonSettings.switchOn(file: CommandLine.arguments[2]) ? 0 : 1)
        }
        let app = NSApplication.shared
        if CommandLine.arguments.count == 2, CommandLine.arguments[1] == "--voice-check" {  // self-check: asks for no permission
            print("built-in microphone:", builtInMicrophone().map(String.init) ?? "none",
                  "| on-device speech:", SFSpeechRecognizer()?.supportsOnDeviceRecognition ?? false, "| language:", SFSpeechRecognizer()?.locale.identifier ?? "?")
            exit(0)
        }
        if CommandLine.arguments.count == 4, CommandLine.arguments[1] == "--voice-test" {  // transcribe a sound file, write what was heard
            VoiceTest.run(audio: CommandLine.arguments[2], out: CommandLine.arguments[3])
            exit(0)
        }
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--snapshots" {
            Snapshots.write(to: CommandLine.arguments[2])
            exit(0)
        }
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)  // menu bar only: no Dock icon
        app.run()
    }
}

/// The README pictures: `producesir --snapshots <folder>` draws the real panel views off screen in fixed states,
/// on a plain background, so a picture never shows whatever happened to be behind the window.
enum Snapshots {
    static var drawing = false

    static func write(to folder: String) {
        drawing = true
        @discardableResult
        func shot(_ name: String?, dark: Bool = false, wait: TimeInterval = 0.5, _ set: (Session) -> Void = { _ in }) -> NSBitmapImageRep? {
            let session = Session()
            session.sign = .ready; session.light = .green; session.scriptInstalled = true; session.everConnected = true
            set(session)
            let view = NSHostingView(rootView: PanelView().environmentObject(session)
                .background(dark ? Color(white: 0.2) : Color(white: 0.9)).clipShape(RoundedRectangle(cornerRadius: name == nil ? 0 : 14)))
            view.sizingOptions = []
            let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 380, height: 520), styleMask: [.borderless], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.backgroundColor = .clear
            window.isOpaque = false
            window.contentView = view
            window.orderBack(nil)
            RunLoop.main.run(until: Date().addingTimeInterval(wait))
            defer { window.orderOut(nil) }
            guard let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
            view.cacheDisplay(in: view.bounds, to: image)
            if let name { try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/\(name).png")) }
            return image
        }
        let asked = { (s: Session) in
            s.entries = [Entry(kind: .user, text: "Make a 90 BPM lo-fi beat with drums, bass and soft keys"),
                         Entry(kind: .claude, text: "I'll set the speed to 90, add drums, a bass and soft keys, and write four sections: Intro, Verse, Chorus and Outro. The Intro will start playing.")]
            s.approval = Approval(requestID: "1", tool: "set_song", input: [:], summary: "Go ahead with this?")
        }
        shot("start-light")
        shot("start-dark", dark: true)
        shot("approve-light", asked)
        shot("approve-dark", dark: true, asked)
        shot("connect-light") { $0.everConnected = false }
        shot("connected-light", wait: 3.2) { $0.connecting = true }
        shot("choices-light") { s in
            s.entries = [Entry(kind: .user, text: "I just played a guitar idea. Match the song to it."),
                         Entry(kind: .claude, text: "That's about 96, in G major. Set the song to match?")]
            s.choices = ["Yes", "It's half that", "It's double that"]
        }
        shot("switch-on-light", wait: 2.6) { $0.everConnected = false; $0.connecting = true; $0.light = .amber }

        // The demo: one request from start to finish, as an animated GIF (frames have square corners; GIF has no soft edges).
        let said = Entry(kind: .user, text: "Make a 90 BPM lo-fi beat with drums, bass and soft keys")
        let plan = Entry(kind: .claude, text: "I'll set the speed to 90, add drums, a bass and soft keys, and write four sections: Intro, Verse, Chorus and Outro. The Intro will start playing.")
        let done = Entry(kind: .claude, text: "Done. Your beat is playing: drums, bass and soft keys at 90, in four sections. Say \"go back\" if you want it undone.")
        let frames: [(NSBitmapImageRep?, Double)] = [
            (shot(nil), 1.6),
            (shot(nil) { $0.entries = [said]; $0.busy = true }, 1.2),
            (shot(nil) { $0.entries = [said, plan]; $0.approval = Approval(requestID: "1", tool: "set_song", input: [:], summary: "Go ahead with this?") }, 3.0),
            (shot(nil) { $0.entries = [said, plan]; $0.busy = true }, 1.4),
            (shot(nil) { $0.entries = [said, plan, done] }, 3.5),
        ]
        let url = URL(fileURLWithPath: "\(folder)/../demo.gif") as CFURL
        guard let gif = CGImageDestinationCreateWithURL(url, "com.compuserve.gif" as CFString, frames.count, nil) else { return }
        CGImageDestinationSetProperties(gif, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for (frame, seconds) in frames {
            guard let image = frame?.cgImage else { continue }
            CGImageDestinationAddImage(gif, image, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: seconds]] as CFDictionary)
        }
        CGImageDestinationFinalize(gif)
    }
}

/// Self-check for speech: runs the on-device recogniser over a recording and writes what each setup heard.
enum VoiceTest {
    static func run(audio: String, out: String) {
        var lines = ["speech permission: \(SFSpeechRecognizer.authorizationStatus().rawValue) (3 = allowed)"]
        let engine = AVAudioEngine(), before = engine.inputNode.outputFormat(forBus: 0)
        lines.append("system input format: \(before.sampleRate) Hz, \(before.channelCount) ch")
        if var mic = builtInMicrophone(), let unit = engine.inputNode.audioUnit {
            let status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &mic, UInt32(MemoryLayout<AudioDeviceID>.size))
            let after = engine.inputNode.outputFormat(forBus: 0)
            lines.append("after pinning to built-in mic (status \(status)): \(after.sampleRate) Hz, \(after.channelCount) ch")
        }
        for (locale, hints) in [("en-IN", true), ("en-IN", false), ("en-US", true), ("en-GB", true)] {
            guard let r = SFSpeechRecognizer(locale: Locale(identifier: locale)), r.supportsOnDeviceRecognition else { lines.append("\(locale): no on-device model"); continue }
            let request = SFSpeechURLRecognitionRequest(url: URL(fileURLWithPath: audio))
            request.requiresOnDeviceRecognition = true
            request.shouldReportPartialResults = false
            if hints { request.contextualStrings = voiceWords }
            var done = false
            r.recognitionTask(with: request) { result, error in
                if let result, result.isFinal { lines.append("\(locale) hints=\(hints): \(result.bestTranscription.formattedString)"); done = true }
                else if let error { lines.append("\(locale) hints=\(hints): ERROR \(error.localizedDescription)"); done = true }
            }
            let limit = Date().addingTimeInterval(40)
            while !done && Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
            if !done { lines.append("\(locale) hints=\(hints): timed out") }
        }
        try? lines.joined(separator: "\n").write(toFile: out, atomically: true, encoding: .utf8)
    }
}

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }  // so the text field takes typing
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    /// The red close button puts the panel away; Sir in the menu bar brings it back.
    func windowShouldClose(_ sender: NSWindow) -> Bool { session.open = false; return false }

    private var panel: FloatingPanel!
    private var status: NSStatusItem!
    private let session = Session()
    private var watching: AnyCancellable?
    private var placed = false

    func applicationDidFinishLaunching(_ note: Notification) {
        // produceSir lives in the menu bar: click Sir to open the panel, click again to put it away.
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = status.button {
            let icon = Sir.image?.copy() as? NSImage
            icon?.size = NSSize(width: 13, height: 19)
            button.image = icon
            button.toolTip = "produceSir"
            button.setAccessibilityLabel("produceSir")
            button.target = self
            button.action = #selector(clicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        panel = FloatingPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 520),
                              styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel],
                              backing: .buffered, defer: false)
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        for button in [NSWindow.ButtonType.miniaturizeButton, .zoomButton] { panel.standardWindowButton(button)?.isHidden = true }
        panel.delegate = self
        panel.isMovableByWindowBackground = true
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]  // follows Ableton, full screen too
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.minSize = NSSize(width: 320, height: 380)
        let host = NSHostingView(rootView: PanelView().environmentObject(session))
        host.sizingOptions = []  // otherwise the content's ideal height stretches the window to the full screen
        panel.contentView = host
        panel.setContentSize(NSSize(width: 380, height: 520))
        placed = panel.setFrameUsingName("produceSirPanelFrame")  // where the user last left it
        panel.setFrameAutosaveName("produceSirPanelFrame")

        watching = session.$open.sink { [weak self] open in self?.show(open) }

        // While open, the panel stays with Ableton and steps aside for every other app.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let self, self.session.open else { return }
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let ours = app?.bundleIdentifier == "com.ableton.live" || app?.processIdentifier == ProcessInfo.processInfo.processIdentifier
            if ours { self.panel.orderFrontRegardless() } else { self.panel.orderOut(nil) }
        }

        let menu = NSMenu(), edit = NSMenuItem(), editMenu = NSMenu(title: "Edit")  // gives the text field paste, copy and select all
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.submenu = editMenu
        menu.addItem(NSMenuItem())
        menu.addItem(edit)
        NSApp.mainMenu = menu

        session.checkSignIn()
        if let line = ProcessInfo.processInfo.environment["PRODUCESIR_SAY"] {  // for tests and screenshots: send one request at launch
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [session] in session.send(line) }
        }
        session.checkAbleton()
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [session] _ in session.checkAbleton() }
    }

    @objc private func clicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            let menu = NSMenu()
            menu.addItem(withTitle: "Quit produceSir", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            status.menu = menu
            status.button?.performClick(nil)
            status.menu = nil  // so a left click toggles the panel again
        } else {
            clickedSir = true
            session.open.toggle()
            clickedSir = false
        }
    }

    private func show(_ open: Bool) {
        guard open else { panel.orderOut(nil); return }
        if !placed, let screen = (status.button?.window?.screen ?? NSScreen.main)?.visibleFrame {
            // First time: drop down from Sir in the menu bar; top right if the menu bar is hidden (full-screen Ableton).
            let size = panel.frame.size
            let icon = status.button?.window?.frame ?? .zero
            let under = icon.minY > screen.midY
            let x = under ? icon.midX - size.width / 2 : screen.maxX - size.width - 12
            panel.setFrameOrigin(NSPoint(x: min(max(x, screen.minX + 8), screen.maxX - size.width - 8),
                                         y: (under ? min(icon.minY, screen.maxY) : screen.maxY) - size.height - 8))
            placed = true
        }
        // Only a click on Sir takes the keyboard. Anything else (launch, a question from Claude) shows the panel
        // without taking typing, and only over Ableton; in other apps it waits until Ableton is in front again.
        let front = NSWorkspace.shared.frontmostApplication
        if clickedSir { panel.makeKeyAndOrderFront(nil) }
        else if front?.bundleIdentifier == "com.ableton.live" || front?.processIdentifier == ProcessInfo.processInfo.processIdentifier { panel.orderFrontRegardless() }
    }
    private var clickedSir = false
}

/// The window's material. Follows "Reduce transparency" by itself.
struct Glass: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.isHidden = Snapshots.drawing  // glass has nothing behind it off screen
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

let settle = Animation.spring(response: 0.35, dampingFraction: 1)  // critically damped: no bounce
let amber = Color(red: 0.949, green: 0.639, blue: 0.227)  // Sir's colour: the one accent
let ink = Color(red: 0.106, green: 0.106, blue: 0.133)

/// Sir, the metronome with a monocle. One drawing (assets/mascot.svg) is used here and for the app icon.
struct Sir: View {
    static let image = Bundle.main.url(forResource: "mascot", withExtension: "svg").flatMap { NSImage(contentsOf: $0) }
    var height: CGFloat

    var body: some View {
        if let image = Self.image {
            Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit).frame(height: height)
                .accessibilityHidden(true)
        }
    }
}

/// "Working": a metronome arm swinging in time. A still arm when Reduce Motion is on.
struct Pendulum: View {
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @State private var right = false

    var body: some View {
        VStack(spacing: 0) {
            Circle().fill(amber).frame(width: 6, height: 6)
            Capsule().fill(amber).frame(width: 2, height: 12)
        }
        .rotationEffect(.degrees(reduceMotion ? 12 : right ? 24 : -24), anchor: .bottom)
        .frame(width: 22, height: 20, alignment: .bottom)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.5).repeatForever(autoreverses: true)) { right = true }  // 120 ticks a minute
        }
        .accessibilityLabel("Working")
    }
}

struct PanelView: View {
    @EnvironmentObject var session: Session
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            switch session.sign {
            case .checking: Spacer(); ProgressView().controlSize(.small); Spacer()
            case .missing: SignIn()
            case .ready, .signedOut:
                if session.keyEntry { SignIn() }
                else if session.connecting || session.needsConnect { Connect() }
                else { Conversation() }
            }
        }
        .padding(.top, 22)
        .background(Glass().ignoresSafeArea())
        .tint(amber)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : settle, value: session.approval?.requestID)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : settle, value: session.choices)
        .animation(.easeOut(duration: 0.25), value: session.connecting)
    }
}

/// First run, and after an update: one button, then each step ticks itself off as it is detected.
struct Connect: View {
    @EnvironmentObject var session: Session
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @State private var shown = 0  // ticks revealed so far; they land one at a time even when the work was instant

    private var steps: [(title: String, done: Bool, help: String)] { [
        ("Add produceSir to Ableton", session.scriptInstalled, session.connectProblem ?? "Copying it into Ableton's folder…"),
        ("Sign in to Claude", session.sign == .ready, "Your browser opened. Sign in there; this app never sees your password."),
        ("Open Ableton", session.light != .red, "Opening Ableton Live…"),
        ("Switch produceSir on", session.light == .green && !session.needsRestart,
         session.needsRestart ? "Ableton is still running the old version. Save your song, press Cmd+Q in Ableton to quit it fully, then open it again."
            : "In Ableton press Cmd+comma, choose Tempo & MIDI, and pick producesir under Control Surface."),
    ] }
    private var reached: Int { steps.prefix { $0.done }.count }
    private static let settingsPicture = Bundle.main.url(forResource: "ableton-settings", withExtension: "svg").flatMap { NSImage(contentsOf: $0) }

    var body: some View {
        VStack(spacing: 16) {
            Spacer(minLength: 0)
            Sir(height: 72)
            Text(shown == steps.count ? "You're connected" : "Let's connect to Ableton").font(.title2.weight(.semibold)).tracking(-0.4)
            if !session.connecting {
                Button { session.connect() } label: {  // drawn by hand: a system button turns grey while another app has the keyboard
                    Text("Connect").font(.headline).foregroundStyle(ink).padding(.horizontal, 30).padding(.vertical, 10).background(amber, in: Capsule())
                }.buttonStyle(Press())
            }
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(steps.enumerated()).filter { session.connecting && $0.offset <= shown }, id: \.offset) { i, step in
                    let active = session.connecting && i == shown
                    HStack(alignment: .top, spacing: 10) {
                        Group {
                            if active { Pendulum() } else {
                                Image(systemName: i < shown ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(i < shown ? AnyShapeStyle(amber) : AnyShapeStyle(.tertiary))
                                    .contentTransition(.symbolEffect(.replace))
                            }
                        }
                        .font(.title3).frame(width: 24, height: 22)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(step.title).font(.callout.weight(active ? .semibold : .regular))
                                .foregroundStyle(active ? .primary : .secondary)
                            if active {
                                Text(step.help).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                                if i == 3, !session.needsRestart, session.light == .amber, let picture = Self.settingsPicture {
                                    Image(nsImage: picture).resizable().aspectRatio(contentMode: .fit).frame(maxWidth: 250)
                                        .accessibilityLabel("Ableton's Settings: Tempo and MIDI on the left, producesir chosen under Control Surface")
                                }
                                if i == 1 { Button("Use an API key instead") { session.keyEntry = true }.buttonStyle(.link).font(.caption) }
                            }
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityValue(i < shown ? "done" : "in progress")
                    .transition(.opacity.combined(with: .offset(y: 8)))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 28)
            Spacer(minLength: 0)
        }
        .padding(20)
        .task(id: session.connecting) {
            guard session.connecting else { shown = 0; return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 550_000_000)
                if shown < reached { withAnimation(reduceMotion ? .easeOut(duration: 0.15) : settle) { shown += 1 } }
                else if shown > reached { withAnimation(.easeOut(duration: 0.15)) { shown = reached } }  // a step came undone, e.g. Ableton was quit
                if shown == steps.count {
                    try? await Task.sleep(nanoseconds: 1_300_000_000)
                    session.connecting = false
                    return
                }
            }
        }
    }
}

/// The Ableton connection light. Click it to read what to do.
struct StatusLight: View {
    @EnvironmentObject var session: Session
    @State private var showHelp = false

    var body: some View {
        Button { showHelp.toggle() } label: {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 8, height: 8)
                Text(label).font(.caption).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showHelp, arrowEdge: .top) {
            Text(session.lightHelp).font(.callout).padding(12).frame(width: 260)
        }
        .accessibilityLabel("Ableton connection: \(label)")
    }

    private var color: Color { session.light == .green ? .green : session.light == .amber ? .orange : .red }
    private var label: String { session.light == .green ? "Connected" : session.light == .amber ? "Not switched on" : "Ableton closed" }
}

struct SignIn: View {
    @EnvironmentObject var session: Session
    @State private var useKey = false
    @State private var key = ""

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            Sir(height: 72)
            Text(session.sign == .missing ? "produceSir needs Claude Code" : "Sign in to Claude")
                .font(.title2.weight(.semibold)).tracking(-0.4)
            Text(session.sign == .missing
                 ? "Install Claude Code from claude.com/code, then come back and press Check again."
                 : "produceSir uses your own Claude account. Your browser opens to sign in; this app never sees your password.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            if session.sign == .missing {
                Button("Check again") { session.checkSignIn() }.buttonStyle(Amber())
            } else {
                Button("Sign in") { session.signIn() }.buttonStyle(Amber())
                Button("I already signed in") { session.checkSignIn() }.buttonStyle(.link).font(.callout)
            }
            if useKey {
                HStack {
                    SecureField("Claude API key", text: $key).textFieldStyle(.roundedBorder)
                    Button("Save") { session.saveKey(key); key = "" }.disabled(key.isEmpty)
                }
                Text("Kept in your Mac's Keychain.").font(.caption).foregroundStyle(.secondary)
            } else {
                Button("Use an API key instead") { useKey = true }.buttonStyle(.link).font(.caption)
            }
            Spacer()
        }
        .padding(24)
    }
}

struct Conversation: View {
    @EnvironmentObject var session: Session
    @State private var draft = ""
    @FocusState private var typing: Bool

    var body: some View {
        if session.entries.isEmpty { Welcome().padding(14).frame(maxHeight: .infinity) } else {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(session.entries) { Bubble(entry: $0) }
                    if let approval = session.approval { ApprovalCard(approval: approval).transition(.move(edge: .bottom).combined(with: .opacity)) }
                    if !session.choices.isEmpty { Choices().transition(.opacity) }
                    if session.busy && session.approval == nil {
                        HStack(spacing: 6) { Pendulum(); Text("Working…").font(.caption).foregroundStyle(.secondary) }
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(14)
            }
            .onChange(of: session.entries.count) { _, _ in withAnimation(settle) { proxy.scrollTo("end") } }
            .onChange(of: session.approval?.requestID) { _, _ in withAnimation(settle) { proxy.scrollTo("end") } }
        }
        }
        Divider().opacity(0.4)
        VStack(spacing: 8) {
            if !session.entries.isEmpty { ActionStrip() }
            HStack(spacing: 8) {
                TextField(session.voice.listening ? "Listening…" : "Ask for anything in Ableton…", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain).lineLimit(1...4).focused($typing).onSubmit(sendDraft)
                VoiceButtons(voice: session.voice, draft: $draft)
                if session.busy {  // while a request runs, the send button is the stop button
                    Button { session.stop() } label: { Image(systemName: "stop.circle.fill").font(.title2) }
                        .buttonStyle(.plain).foregroundStyle(amber).help("Stop this request").accessibilityLabel("Stop")
                } else {
                    Button(action: sendDraft) { Image(systemName: "arrow.up.circle.fill").font(.title2) }
                        .buttonStyle(.plain).foregroundStyle(canSend ? amber : .secondary)
                        .disabled(!canSend).accessibilityLabel("Send")
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 12).fill(.background.opacity(0.55)))
            VoiceProblem(voice: session.voice)
            HStack {
                Button { session.undo() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                    .buttonStyle(.plain).font(.callout).disabled(session.busy)
                    .help("Take back the last thing produceSir did")
                Spacer()
                StatusLight()
                Spacer()
                Toggle("Teach me", isOn: $session.explain).toggleStyle(.switch).controlSize(.mini).font(.callout)
                    .help("After each change, also tell me what it did in Ableton, so I learn the real names")
            }
        }
        .padding(12)
    }

    private var canSend: Bool { !session.busy && !draft.trimmingCharacters(in: .whitespaces).isEmpty }
    private func sendDraft() {
        guard canSend else { return }
        session.send(draft)
        draft = ""
    }
}

/// The speaker (read replies aloud) and the mic (tap, speak, it sends when you stop).
struct VoiceButtons: View {
    @EnvironmentObject var session: Session
    @ObservedObject var voice: Voice
    @Binding var draft: String
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @State private var pulse = false

    var body: some View {
        Button { voice.speakReplies.toggle() } label: {
            Image(systemName: voice.speakReplies ? "speaker.wave.2.fill" : "speaker.slash").font(.body).frame(width: 22)
        }
        .buttonStyle(.plain).foregroundStyle(voice.speakReplies ? AnyShapeStyle(amber) : AnyShapeStyle(.secondary))
        .help(voice.speakReplies ? "Replies are read aloud. Click to stop that." : "Read replies aloud")
        .accessibilityLabel("Read replies aloud").accessibilityValue(voice.speakReplies ? "on" : "off")

        Button { voice.toggle() } label: {
            Image(systemName: voice.listening ? "mic.fill" : "mic").font(.title3).frame(width: 24)
                .foregroundStyle(voice.listening ? AnyShapeStyle(amber) : AnyShapeStyle(.secondary))
                .scaleEffect(voice.listening && pulse ? 1.18 : 1)
        }
        .buttonStyle(.plain).disabled(session.busy)
        .help(voice.listening ? "Listening. It sends when you stop talking, or press the arrow to send now. Click the mic to cancel." : "Talk instead of typing")
        .accessibilityLabel(voice.listening ? "Stop listening" : "Talk")
        .onChange(of: voice.heard) { _, words in if voice.listening { draft = words } }
        .onChange(of: voice.listening) { _, on in
            if !on { draft = "" }  // the sentence was sent (or cancelled); the box is free again
            pulse = false
            if on && !reduceMotion { withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) { pulse = true } }
        }
    }
}

/// What to do when the microphone or speech can't be used, in plain words.
struct VoiceProblem: View {
    @ObservedObject var voice: Voice
    var body: some View {
        if let problem = voice.problem {
            Text(problem).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
        }
    }
}

struct Bubble: View {
    let entry: Entry

    var body: some View {
        HStack {
            if entry.kind == .user { Spacer(minLength: 40) }
            Text(entry.text)
                .font(.body).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .foregroundStyle(entry.kind == .user ? ink : entry.kind == .problem ? Color.red : Color.primary)
                .background(RoundedRectangle(cornerRadius: 14).fill(entry.kind == .user ? AnyShapeStyle(amber) : AnyShapeStyle(.background.opacity(0.6))))
            if entry.kind != .user { Spacer(minLength: 40) }
        }
    }
}

struct ApprovalCard: View {
    @EnvironmentObject var session: Session
    let approval: Approval

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(approval.summary).font(.callout)
            HStack {
                Spacer()
                // No Return or Esc shortcuts: a stray key press while typing elsewhere must never approve a change.
                Button("Cancel") { session.decide(allow: false) }
                Button("Approve") { session.decide(allow: true) }.buttonStyle(Amber())
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14).fill(.background.opacity(0.75)))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(amber.opacity(0.35)))
    }
}

struct Choices: View {
    @EnvironmentObject var session: Session

    var body: some View {
        // Side by side when they fit; one under another when they don't, so a choice is never cut off.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { buttons }
            VStack(alignment: .leading, spacing: 6) { buttons }
        }
    }

    private var buttons: some View {
        ForEach(session.choices, id: \.self) { choice in
            Button(choice) { session.send(choice) }.buttonStyle(.bordered).controlSize(.regular).fixedSize()
        }
    }
}

/// The jobs a producer does, one tap each. Each sends a plain request; Claude asks what it needs from there.
struct Action: Identifiable {
    let id: String  // the button's title
    let icon: String
    let request: String

    // Each button opens a whole area of work, not one fixed action: Claude looks at the song and offers what fits.
    static let all = [
        Action(id: "Create", icon: "wand.and.stars", request: "I want to make or add something. Look at my song and offer me the choices that make sense right now."),
        Action(id: "Record", icon: "record.circle", request: "I want to record. Look at my song and ask me what I'm recording and where."),
        Action(id: "Mix", icon: "slider.horizontal.3", request: "I want to work on the mix. Measure my song, tell me in a sentence what stands out, and offer me choices."),
        Action(id: "Finish", icon: "sparkles", request: "I want to get this sounding finished. Check where the song stands and offer me the next steps."),
        Action(id: "Arrange", icon: "rectangle.split.3x1", request: "I want to work on the song's structure. Look at my sections and offer me choices."),
        Action(id: "Listen", icon: "ear", request: "Listen to what I have. Tell me what you notice about it musically and what you'd suggest."),
    ]
}

/// First thing the user sees: what produceSir can do, as six buttons.
struct Welcome: View {
    @EnvironmentObject var session: Session

    var body: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 0)
            Sir(height: 84)
            Text("What are we doing?").font(.title3.weight(.semibold)).tracking(-0.3)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(Action.all) { action in
                    Button { session.send(action.request) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Image(systemName: action.icon).font(.title3).frame(height: 24).foregroundStyle(amber)
                            Text(action.id).font(.callout.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity, minHeight: 52, alignment: .topLeading)
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 12).fill(.background.opacity(0.6)))
                        .contentShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(Press())
                }
            }
        }
    }
}

/// The same six jobs, always one tap away once a conversation is going.
struct ActionStrip: View {
    @EnvironmentObject var session: Session

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Action.all) { action in
                    Button { session.send(action.request) } label: {
                        Label(action.id, systemImage: action.icon).font(.caption.weight(.medium))
                            .padding(.horizontal, 9).padding(.vertical, 5)
                            .background(Capsule().fill(.background.opacity(0.6)))
                    }
                    .buttonStyle(Press()).disabled(session.busy)
                }
            }
        }
    }
}

/// Responds on press, not release.
/// The one primary button. Drawn by hand because a system button turns grey whenever another app has the keyboard,
/// which for this panel is most of the time.
struct Amber: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.fontWeight(.semibold).foregroundStyle(ink).padding(.horizontal, 16).padding(.vertical, 6)
            .background(amber, in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.97 : 1).opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

struct Press: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.97 : 1).opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}
