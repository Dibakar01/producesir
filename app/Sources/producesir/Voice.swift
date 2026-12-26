// Voice mode: tap the mic, speak, and the request sends itself when you stop.
// Speech becomes text on this Mac with Apple's own recogniser; no audio leaves the machine.

import AVFoundation
import CoreAudio
import Speech

/// Words the recogniser should expect, so "BPM" does not come back as "be PM".
/// ponytail: a fixed list. Feed it the song's own track and section names if mishearing those becomes a problem.
let voiceWords = ["BPM", "lo-fi", "reverb", "delay", "compressor", "limiter", "saturator", "EQ", "hi-hat", "kick", "snare",
                          "bass", "bassline", "chords", "verse", "chorus", "intro", "outro", "bridge", "bars", "metronome", "tempo",
                          "quantize", "A minor", "C major", "G major", "E minor", "D minor", "F major", "undo", "mix", "master",
                          "arrange", "Ableton", "produceSir", "drums", "keys", "pad", "synth", "arpeggio", "swing", "808"]

/// The Mac's own built-in microphone, whatever the system input is set to. produceSir listens on this one so that
/// Ableton can record from another microphone (an iPhone, an interface) at the same time without the two sharing a device.
func builtInMicrophone() -> AudioDeviceID? {
    func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
    let system = AudioObjectID(kAudioObjectSystemObject)
    var all = address(kAudioHardwarePropertyDevices), size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(system, &all, 0, nil, &size) == noErr else { return nil }
    var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
    guard AudioObjectGetPropertyData(system, &all, 0, nil, &size, &ids) == noErr else { return nil }
    return ids.first { id in
        var kind = address(kAudioDevicePropertyTransportType), transport: UInt32 = 0, n = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &kind, 0, nil, &n, &transport) == noErr, transport == kAudioDeviceTransportTypeBuiltIn else { return false }
        var inputs = address(kAudioDevicePropertyStreams, kAudioDevicePropertyScopeInput), bytes: UInt32 = 0
        return AudioObjectGetPropertyDataSize(id, &inputs, 0, nil, &bytes) == noErr && bytes > 0
    }
}

final class Voice: NSObject, ObservableObject {
    @Published var listening = false
    @Published var heard = ""  // the words so far, shown live in the text box
    @Published var problem: String?
    @Published var speakReplies = UserDefaults.standard.bool(forKey: "speakReplies") {
        didSet { UserDefaults.standard.set(speakReplies, forKey: "speakReplies"); if !speakReplies { talker.stopSpeaking(at: .immediate) } }
    }
    /// Called once with the finished sentence.
    var onDone: (String) -> Void = { _ in }

    private let engine = AVAudioEngine()
    private let recognizer = SFSpeechRecognizer()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var pause: Timer?
    private let talker = AVSpeechSynthesizer()

    func toggle() { listening ? stop(send: false) : ask() }

    /// macOS shows its own two prompts the first time (Speech Recognition, Microphone). The user answers them.
    private func ask() {
        problem = nil
        SFSpeechRecognizer.requestAuthorization { status in
            DispatchQueue.main.async {
                guard status == .authorized else {
                    self.problem = "Speech is switched off for produceSir. Open System Settings, Privacy & Security, Speech Recognition, and switch produceSir on."
                    return
                }
                AVCaptureDevice.requestAccess(for: .audio) { allowed in
                    DispatchQueue.main.async {
                        if allowed { self.start() } else {
                            self.problem = "The microphone is switched off for produceSir. Open System Settings, Privacy & Security, Microphone, and switch produceSir on."
                        }
                    }
                }
            }
        }
    }

    private func start() {
        guard let recognizer, recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            // Never fall back to sending audio to a server: the promise is that it stays on this Mac.
            problem = "This Mac can't turn speech into text by itself yet. Open System Settings, Keyboard, switch Dictation on once, then try again."
            return
        }
        talker.stopSpeaking(at: .immediate)
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = true
        request.addsPunctuation = true
        request.contextualStrings = voiceWords
        let input = engine.inputNode
        if var mic = builtInMicrophone(), let unit = input.audioUnit {  // no built-in mic (a desktop Mac): the system input is used
            AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &mic, UInt32(MemoryLayout<AudioDeviceID>.size))
        }
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            problem = "No microphone found. Plug one in, or pick one in System Settings, Sound, Input."
            return
        }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            request.append(buffer)
            guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
            var sum: Float = 0
            for i in 0..<Int(buffer.frameLength) { sum += samples[i] * samples[i] }
            let level = (sum / Float(buffer.frameLength)).squareRoot()
            DispatchQueue.main.async { self?.hear(level) }
        }
        do { engine.prepare(); try engine.start() } catch {
            input.removeTap(onBus: 0)
            problem = "The microphone could not be started. Try again in a moment."
            return
        }
        self.request = request
        heard = ""
        listening = true
        ending = false
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, self.listening else { return }
                if let result {
                    if result.bestTranscription.formattedString != self.heard { self.lastWord = Date() }
                    self.heard = result.bestTranscription.formattedString
                    if result.isFinal { self.finish(send: true) }
                } else if error != nil { self.finish(send: true) }
            }
        }
        began = Date(); lastWord = began; lastSound = began; room = 1
        pause?.invalidate()
        pause = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in self?.check() }
    }

    private var began = Date(), lastWord = Date(), lastSound = Date()
    private var room: Float = 1  // how loud the room is when nobody is talking
    private var ending = false  // the microphone is closed and the recogniser is finishing the sentence

    /// A voice is anything clearly louder than the room. The room level is learned as it goes, so this works on a
    /// quiet laptop microphone and next to a humming amp alike.
    private func hear(_ level: Float) {
        room = level < room ? level : room + (level - room) * 0.002
        if level > max(room * 3, 0.003) { lastSound = Date() }
    }

    /// The sentence is over when you have gone quiet and the words have stopped arriving. The words on screen trail
    /// the voice by a second or more, so quiet is the main signal; the words are only a backstop.
    private func check() {
        guard !ending else { return }
        let now = Date(), quiet = now.timeIntervalSince(lastSound), noWords = now.timeIntervalSince(lastWord)
        let heardAVoice = lastSound > began
        if heard.isEmpty {
            if now.timeIntervalSince(began) > 10 { stop(send: false) }  // nothing said at all: give up quietly
        } else if heardAVoice ? (quiet > 1.8 && noWords > 1.2) || noWords > 7 : noWords > 3 {
            stop(send: true)
        }
    }

    /// Close the microphone. With send, the recogniser is first given a moment to finish: what is on screen while
    /// you talk is a rough early guess, and the complete sentence only arrives once the audio has ended.
    func stop(send: Bool) {
        guard listening else { return }
        pause?.invalidate()
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()  // the microphone is released here; it is only ever held between the tap and the end of the sentence
        request?.endAudio()
        guard send, !ending else { finish(send: send); return }
        ending = true
        pause = Timer.scheduledTimer(withTimeInterval: 4, repeats: false) { [weak self] _ in self?.finish(send: true) }
    }

    private func finish(send: Bool) {
        guard listening else { return }
        pause?.invalidate()
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        listening = false
        ending = false
        task?.cancel()
        task = nil
        request = nil
        let text = Self.tidy(heard)
        heard = ""
        if send, !text.isEmpty { onDone(text) }
    }

    /// Names the on-device recogniser reliably gets wrong (measured: "Ableton" comes back as "Able tennis", and the
    /// vocabulary hints are ignored on-device). Claude is also told the request was spoken, for everything else.
    static func tidy(_ text: String) -> String {
        var out = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for (wrong, right) in [("able tennis", "Ableton"), ("able ton", "Ableton"), ("produce sir", "produceSir"), ("low fi", "lo-fi"), ("basin soft", "bass and soft")] {
            out = out.replacingOccurrences(of: wrong, with: right, options: .caseInsensitive)
        }
        return out
    }

    func speak(_ text: String) {
        guard speakReplies, !text.isEmpty else { return }
        talker.speak(AVSpeechUtterance(string: text))
    }
}
