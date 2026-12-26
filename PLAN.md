# produceSir — PLAN.md (Phase 1, revision 3)

## Context

You want to make, record, mix and finish music in Ableton Live 12 Lite by talking to Claude, without needing to know Ableton. Two parts: an MCP server so Claude can read and control the Live set, and a small floating Mac panel to type or speak into.

**Approving this means:** I save it as `PLAN.md` in the project folder and start Phase 2 at Milestone 1, stopping at every "stop and ask" point in your brief. It also covers downloading the named open-source repos below at the named versions; I read every file in full before any of it runs.

**What changed since revision 1 (your three notes)**
1. **Mixing, mastering and arranging a full song are in scope.**
2. **Reuse, don't rebuild.** The base is now a fork of an existing MIT project that is already tested on Live 12 Lite, with pieces lifted from three others. See section 3.
3. **Recognising recordings is in scope:** after a take, produceSir can work out its tempo and key and set the song to match, and turn a tapped rhythm or a single-note hummed/played line into notes.

Checked on your Mac (6 Dec 2026): Live 12 Lite **12.4.6**, empty project folder, no `Remote Scripts` folder in your User Library yet, Command Line Tools only (no full Xcode), macOS 26.7, `uv` and Swift 6.3 present. Producer Pal is installed in Claude Desktop but needs Max for Live, so it can't run on Lite.

**Voice mode (26 Dec 2026):** tap the mic, speak, it sends when you stop. It replaces the hold-to-talk idea dropped on 7 Dec. Speech becomes text on the Mac (Apple's recogniser, on-device only). produceSir always listens on the Mac's built-in microphone, so Ableton can record from another one (an iPhone, an interface) at the same time. The microphone is never open while a request runs. Approve stays a click. Replies can be read aloud (speaker button, off by default). The app is signed locally, with no Apple account, so macOS can ask for the microphone.

**Honest limits (stated, not faked)**
- **8 tracks, 16 sections.** Every plan must fit.
- **No EQ Eight** in Lite (Channel EQ and EQ Three instead). Correction after checking your library: Lite does ship electric-piano sounds (E-Piano Rhodish, Roads, Wurli), so "Rhodes" works.
- **Count-in and the audio input device can't be set by a script.** One-time setup steps; produceSir checks them and explains in plain words if they're off.
- **It can't hear while mixing.** Scripts only get peak level meters. Mixing and mastering are done from level readings plus engineering rules, with no true loudness (LUFS) figure.
- **No export API.** produceSir gets the song ready, then walks you through the one export step.
- **Recognition:** tempo is reliable on tapping and strummed guitar, shaky on soft singing (so the panel offers Half / Double buttons). Notes work for one note at a time; chords need a ~300 MB add-on, left out of v1.
- Still out: generating audio or samples, stem export, multi-user.

---

## 1. Live 12 Lite limits

| Item | Lite limit | Source |
|---|---|---|
| Audio + MIDI tracks | 8 | ableton.com/en/products/live-lite/features |
| Scenes | 16 | same |
| Send/return tracks | 2 | same |
| Audio I/O | 8 mono in, 8 mono out | same |
| Max for Live | Not included | same |
| Third-party plugins | VST2, VST3, AU v2/v3 | same |
| Instruments (5) | Drum Rack, Impulse, Instrument Rack, Simpler, Drift | same |
| Audio effects (16) | Audio Effect Rack, Auto Filter, Beat Repeat, Channel EQ, Chorus-Ensemble, Compressor, Delay, EQ Three, Erosion, Limiter, Phaser-Flanger, Redux, Reverb, Saturator, Tuner, Utility | same |
| MIDI effects (10) | Arpeggiator, Chord, MIDI Effect Rack, MIDI Monitor, MPE Control, Note Length, Pitch, Random, Scale, Velocity | same |
| Packs | Core Library, Beat Tools, Build and Drop (~1.3 GB) | same |
| Recording | Multitrack audio, comping, Capture MIDI | same |
| Audio-to-MIDI conversion | Not in Lite, and no API | ableton.com/en/manual/converting-audio-to-midi |
| Over-limit behaviour | API raises a limitation error; an over-limit set can't be saved | photonicvelocity.github.io/LiveAPI; help.ableton.com/hc/en-us/articles/209769925 |
| Custom Remote Scripts in Lite | No official statement; **ok2ju/ableton-mcp reports working on 12.1.10 and 12.4.16 Lite** | github.com/ok2ju/ableton-mcp README |
| Remote Script folder | `~/Music/Ableton/User Library/Remote Scripts/producesir/` | help.ableton.com/hc/en-us/articles/209072009 |
| Enabling it | Live › Settings › Link, Tempo & MIDI › Control Surface | ableton.com/en/live-manual/12/midi-and-key-remote-control |
| Script Python | 3.11, no numpy (verified in your install) | local check |
| Count-in | Read-only from scripts | docs.cycling74.com/apiref/lom/song |
| Audio input device | No API | absence in Application API |
| Song key | `root_note`, `scale_name`, `scale_mode` settable | docs.cycling74.com/apiref/lom/song |
| Recorded file location | read from `Clip.file_path` | docs.cycling74.com/apiref/lom/clip |

---

## 2. Use cases (11)

**Maker**
1. **Beat.** "Make a 90 BPM lo-fi beat with drums, bass and soft keys across 4 scenes." → tempo 90; three tracks with a drum kit, a bass and the closest keys sound; four named sections, each with its own 4-bar parts; the first one plays.
2. **Chords.** "Put Am–F–C–G on the keys, one chord per bar." → a looping 4-bar part with those chords.
3. **Recording.** "Arm track 3 and record 8 bars." → after you confirm: track 3 is readied, recording runs exactly 8 bars, then plays back.
4. **Arranging.** "Copy the verse to a new section called Chorus and drop the bass out of it." → duplicated, renamed, bass part removed after a plain confirmation.
5. **Sound tweak.** "Add some echo to the keys, not too much." → Delay on the keys at about 20% mix.

**Non-technical, feel-based**
6. "The drums feel too busy." → removes the quieter in-between hits and softens the rest. "I thinned out the drums and made them a bit softer."
7. "I want to record my guitar over a simple beat." → one question ("Are you wearing headphones?" Yes / No), builds a simple beat, adds a track for the guitar, checks the mic is heard, then "Ready. I'll count you in, then record 8 bars. Start?"
8. "Make it warmer." → rolls off the top end on the keys. Then "Hmm, go back, I liked it before." → the whole change is undone; "Done, it's back to how it was."

**Finishing and listening (added)**
9. **Mix.** "Mix this so everything sits right." → plays the song once while measuring each part, balances levels, spreads parts left and right, clears mud from everything but the bass, tightens the drums, adds shared room and echo. One line per part on what changed.
10. **Master and full song.** "Turn this into a 3-minute song with a fade at the end, and make it sound finished." → sections laid end to end on the timeline, fade added, a gentle finishing chain on the main output, checked so it never clips. "It's ready. To save it as a file, press Cmd+Shift+R and click Export."
11. **Listen to my take.** "I just played a guitar idea. Match the song to it." → reads the take, says "That's about 96, in G major. Set the song to match?" with [Yes] [It's half that] [It's double that]. Then "Now turn what I hummed into a keys part" → the hummed line appears as notes on the keys.

---

## 3. What is reused, from where

Nothing below is rebuilt from scratch. All MIT unless noted; a `THIRD_PARTY_NOTICES` file keeps each copyright line.

| Source (version) | What we take | Why this one |
|---|---|---|
| **ok2ju/ableton-mcp** @ `2e3806cc37` — **the base, forked** | Remote Script (`surface.py`, `bridge.py`, `ops.py`), `live_client.py`, `server.py` trimmed, the beginner-first instruction text, its fake-Live test harness | Only project tested on Live 12 Lite. ~1,400 lines, stdlib only, no threads, no telemetry, token-protected local socket, one undo step per change, already enforces the 8-track / 16-scene limits, already on MCP SDK v2. Already has: notes, sounds browser, add device, mix levels and sends, clip envelopes, lay sections on the timeline, scenes, clip gain/pitch/warp, undo. |
| **wstierhout/ableton-live-mcp** @ `v2.0.1` | Individual functions ported into `ops.py`: level meters, input choice, monitoring, arm, fixed-length recording, capture MIDI, quantize, redo, main-output and effect-channel controls | Has every piece the base lacks, but the whole project is too heavy to adopt (4,300-line file, bundled FFmpeg, C extension). |
| **adamjmurray/producer-pal** @ `v2.6.1` | Multi-step undo/redo logic (`undo.py`), the automation fix (`re_enable_automation`), and its notes on how undo behaves on Live **12.4.6** | Its device needs Max for Live, but these parts are plain Python and were probed on your exact version. |
| **glincker/ableton-skills** | Mixing and pre-master rules as seed text for the recipes | Open-licensed mix knowledge; devices swapped for the ones Lite has. |
| ahujasid/ableton-mcp (the popular one) | Ideas only: its ask-before-delete safety categories | **Not used as a base:** it sends usage data to a cloud service by default and is woven through with it. |
| AbletonOSC, ableton-js, uisato fork, bschoepke | Not used | OSC or Node stacks, missing undo, or allows running arbitrary code inside Live. |

**Stripped from the base:** synth-preset, sample, MIDI-file and tutorial extras (`vital.py`, `samples.py`, `midifile.py`, `hearing.py`, lesson prompts). Renamed to `producesir` throughout.

**Written new, because no project has it** (small):
1. Peak level measured over a stretch of playback, not a single snapshot.
2. Arrangement recording for a fixed number of bars.
3. Whole-request undo (count the steps in a request, undo that many).
4. Ask-before-delete/overwrite/record flags on tools, plus the plain-language instruction text and recipes.
5. Take analysis: tempo and key (about 60 lines of numpy), tapped rhythm and single-note line to notes.
6. The Swift panel (about 5 small files, Apple frameworks only). No open-source floating chat app with a usable licence exists to adopt.

Risk of the base: one author, a month old, 3 stars. Acceptable because we fork and own it; I read all ~1,400 lines before it runs.

---

## 4. Architecture

```
 Claude Desktop ─────────stdio────────┐
                                      ▼
 produceSir panel ──stdio──►  MCP server "producesir" (Python, uv)
   (SwiftUI)                    - tool list, plain-language instructions, recipes
     │                          - take analysis (tempo, key, notes)
     └─ runs the user's own     - confirm flags per tool
        Claude Code (signed in)        │ TCP 127.0.0.1, random port + token
                                       ▼  (~/.producesir/connection.json, private)
                    ┌───────────────────────────────────────────┐
                    │ Ableton Live 12 Lite                      │
                    │  Remote Script "producesir"               │
                    │   - socket polled on Live's main thread   │
                    │   - ops table → Live Object Model calls   │
                    └───────────────────────────────────────────┘
```

- **One tool registry, in the MCP server.** Claude Desktop and the panel both launch the same server, so they get identical tools, wording and safety rules. The panel does not talk to the server itself: it runs the user's own Claude Code in the background with only the produceSir tools, and Claude Code launches the server.
- **Analysis runs in the MCP server**, never inside Live (Live's Python has no numpy and must not be blocked).
- **No AU/VST plugin.** It can't reach Live's song API and adds nothing over the floating panel.

---

## 5. Tools (24)

Tracks and sections by number or name; "track" also accepts `master`, `return A`, `return B`. ⚠ = always asks first in plain words. Origin: **B** = already in the base, **P** = ported from wstierhout or producer-pal, **N** = new.

| # | Tool | Does | Origin | Live API |
|---|---|---|---|---|
| 1 | `get_set_state` | tempo, time signature, key, playing, metronome, loop, count-in, tracks (type, name, arm/mute/solo, level, pan, input, devices, drum pad names, parts), sections, last thing changed, room left under Lite limits | B+P | `Song.*`, `Track.*`, `ClipSlot.*`, `Scene.*` |
| 2 | `get_clip_notes` | read a part's notes | B | `Clip.get_all_notes_extended` |
| 3 | `get_device_params` | an effect's or instrument's controls and ranges | B | `Device.parameters` |
| 4 | `list_sounds` | find loadable instruments, kits, presets, effects | B | `Application.browser` |
| 5 | `transport` | play / stop / continue | B | `start_playing`, `stop_playing`, `continue_playing` |
| 6 | `set_song` | tempo, time signature, key, metronome, loop | B+N | `Song.tempo`, `signature_*`, `root_note`, `scale_name`, `metronome`, `loop*` |
| 7 | `create_track` | new MIDI or audio track, named, optional sound | B | `create_midi_track`, `create_audio_track` |
| 8 | `update_track` | name, level, pan, mute, solo, arm, input, monitoring, sends | B+P | `mixer_device.*`, `input_routing_*`, `current_monitoring_state`, `Song.master_track`, `return_tracks` |
| 9 | `write_clip` (⚠ if replacing) | create a part and write notes (add or replace) | B | `create_clip`, `add_new_notes`, `remove_notes_extended` |
| 10 | `quantize_clip` | tighten timing | P | `Clip.quantize` |
| 11 | `update_clip` | name, loop; for recordings: loudness, pitch, stretch on/off | B | `Clip.gain`, `pitch_coarse`, `warping`, `loop_*` |
| 12 | `launch` | play a section or one part; stop | B | `Scene.fire`, `ClipSlot.fire`, `stop_all_clips` |
| 13 | `duplicate` | copy a part, section or track | B+P | `duplicate_clip_to`, `duplicate_scene`, `duplicate_track` |
| 14 | `set_scene` | create or rename a section | B | `create_scene`, `Scene.name` |
| 15 | `load_device` | add an instrument, effect, preset or your own plugin | B | `Track.insert_device`, `browser.load_item` |
| 16 | `set_device_params` | turn its controls, switch it on/off | B | `DeviceParameter.value` |
| 17 | `write_automation` | movement over time (fades, sweeps) inside a part | B+P | `automation_envelope`, `insert_step`, `re_enable_automation` |
| 18 | `measure_levels` | play N bars and report each track's and the main output's peak, and any clipping | P+N | `Track.output_meter_left/right` sampled each tick |
| 19 | `arrange_song` (⚠ if timeline not empty) | lay sections end to end on the timeline | B | `Track.duplicate_clip_to_arrangement` |
| 20 | `capture_midi` | keep what was just played | P | `Song.capture_midi` |
| 21 | `record` ⚠ | ready a track and record N bars, in a section or on the timeline | P+N | `Track.arm`, `trigger_session_record(length)`, `record_mode` |
| 22 | `listen_to_take` | read a recording: tempo and key (offers to set them), or turn a tapped / single-note take into notes on another track | N | `Clip.file_path`, `warping`; analysis in numpy; `add_new_notes` |
| 23 | `delete` ⚠ | remove a track, part or device | B | `delete_track`, `delete_clip`, `delete_device` |
| 24 | `undo` | back (the whole last request) or forward | B+P | `Song.undo`, `redo`, `can_undo` |

Plus one panel-only tool, `ask_choice(question, options)`, which draws the tappable buttons. Mixing and mastering are **recipes in the instruction text**, not extra tools.

---

## 6. Plain language → actions

**Claude is the intent mapper**; there is no hand-written intent parser. The instruction text (started from the base's beginner-first text) tells Claude to: read the set first, every request; say in one or two jargon-free sentences what it will do before the first change; ask at most one question with 2–3 choices, otherwise pick the default and say so; never say clip, scene, arm, quantize, send, return, MIDI, device, rack or warp unless Explain is on ("your song", "sections", "parts"); stay within 8 tracks and 16 sections.

| They say | produceSir does |
|---|---|
| too busy / too much | remove the quietest off-beat notes, lower loudness ~15% |
| warmer / softer / darker | Auto Filter low-pass or Channel EQ highs down on the last-touched melodic track |
| brighter | Channel EQ highs up |
| bigger / more space | Reverb ~20% mix |
| punchier | Compressor on drums, or Saturator |
| faster / slower | tempo ±8 BPM |
| louder / quieter | that track ±3 dB |
| sing / play over this | new audio track, first mic input, 8 bars, monitoring off unless headphones |
| go back / I don't like it / undo | undo the whole last request |
| mix it / sounds messy | mix recipe |
| make it sound finished / louder / master it | master recipe |
| make it a real song | intro, verse, chorus, verse, chorus, outro on the timeline |
| match the song to what I played / what tempo is this | `listen_to_take` |
| I just played something good | `capture_midi` |
| nothing specified | 4 bars, A minor, current tempo |

**Mix recipe** (one request, one undo): measure the busiest section → set levels (drums and bass loudest, voice just above the music) → spread parts left/right, keeping drums, bass and voice centred → Channel EQ low cut on everything but bass and kick → Compressor on drums and voice → Reverb on effect channel A, Delay on B, a little of each from melodic parts and voice → measure again so the main output has headroom.
**Master recipe:** main output gets Channel EQ (tiny tilt), Compressor (about 2:1), Saturator (light), Limiter with a −1 dB ceiling → measure the loudest section → adjust until loud without clipping. Always states it worked from level readings, not by ear.

**Context.** The conversation; `last_changed` (recorded by the script, returned in the set state); Live's own selection. "The guitar" matches by track name. Two candidates → that's the one question.

**Approval is structural in the panel.** Read tools run straight away. The first changing tool of a request pauses on Claude's preview with Approve / Cancel; once approved, the rest of that request runs. ⚠ tools pause every time. In Claude Desktop the same is asked by instruction, backed by Desktop's own tool prompts.

**Explain toggle** adds one instruction: after each change, add "What Ableton did: …" in real terms.
**Errors** come back as two plain fields, what happened and what to do next. Stack traces go to Live's log only.

---

## 7. Tech stack

| Part | Choice | Why |
|---|---|---|
| Remote Script | Python 3.11, stdlib only (forked) | Only language Live loads; nothing installed inside Live. |
| MCP server | Python, `mcp` SDK v2, run with `uv` (forked) | The base already uses it; `uv` is on your Mac. |
| Take analysis | `numpy` + `soundfile` (~25 MB) | Lightest thing that reads Live's recordings and does the maths; librosa (~200 MB) and basic-pitch (~300 MB) left out. |
| Mac panel | SwiftUI + `NSPanel`, built with `swift build` | Native, tiny, floats over Live; builds with the tools you have. |
| Claude in the panel | The user's own Claude Code, run in the background (`claude -p`, stream-json), model `sonnet` | Uses the Claude sign-in they already have: no key to paste, no separate bill. |
| API key (optional fallback) | macOS Keychain, passed to Claude Code at runtime | Never in code or files. Only for people who prefer a key to signing in. |

Third-party packages: **three** (`mcp`, `numpy`, `soundfile`). No Electron, database or backend. Any further dependency needs your OK.

---

## 8. Panel UX

```
┌─ produceSir ───────────────────── ● Connected ─┐
│                                                │
│  You: I want to sing over this                 │
│                                                │
│  ┌──────────────────────────────────────────┐  │
│  │ I'll add a new track for your voice and  │  │
│  │ get it ready to record 8 bars. OK?       │  │
│  │                    [ Cancel ] [ Approve ]│  │
│  └──────────────────────────────────────────┘  │
│                                                │
│  That's about 96, in G major. Match the song?  │
│  [ Yes ]  [ It's half that ]  [ Double ]       │
│                                                │
├────────────────────────────────────────────────┤
│ Ask for anything in Ableton…            [Send] │
│ [↶ Undo]                         Explain ( ○ ) │
└────────────────────────────────────────────────┘
```

**As built (revision 4):** produceSir lives in the menu bar. Clicking Sir there opens and closes the panel; it hides by itself when you switch to an app other than Ableton. The start screen is Sir, "What are we doing?" and six buttons (Create, Record, Mix, Finish, Arrange, Listen); the bottom row is Undo, the connection light, and a "Teach me" switch (the Explain toggle, renamed). The drawing above is the original sketch.

One window, about 380 × 520, always above Live including full screen. Status light: green connected, amber Ableton open but produceSir not switched on, red Ableton not running; tapping it says what to do. Undo is one tap for the whole last request. If you are not signed in to Claude, the panel opens on a Sign in button (with "Use an API key instead" underneath).

**First run is one screen with one button: Connect.**

```
┌─ produceSir ───────────────────────────────────┐
│                                                │
│                 (mascot)                       │
│                                                │
│           Let's connect to Ableton.            │
│                                                │
│              [   Connect   ]                   │
│                                                │
│   ① Adding produceSir to Ableton      ✓        │
│   ② Open Ableton's Settings and pick           │
│      "producesir" in the list  (picture)  …    │
│   ③ Your Claude key                    …       │
└────────────────────────────────────────────────┘
```

Connect copies the Remote Script into Ableton's folder (the app asks permission in plain words first), shows the single step Ableton can't do for us (choosing "producesir" once in its Settings, with a picture of exactly where), and signs you in to Claude if you aren't already (or takes an API key, saved to the Keychain). Each line ticks itself green as it's detected. After that the panel just opens connected.

**Look and feel** (built with `/apple-design`, plus the taste skill — installed here as `design-taste-frontend`; tell me if you meant a different one):
- **Simple, not just minimal:** one job per screen, the common path first, plain words. Every element earns its place.
- **Material:** native macOS translucent panel (`NSVisualEffectView`), no scrim, so Live stays visible behind it. Solid surface automatically when "Reduce transparency" is on.
- **Type:** the system font (SF Pro), hierarchy from weight and size, tighter tracking on the one large heading. Respects the user's text size.
- **Colour:** neutral greys that follow light/dark mode, one accent colour taken from the mascot, used only for the primary button and the status light.
- **Motion:** critically damped springs (no bounce) for the preview card and choice buttons; buttons respond on press, not release; cards arrive from where the message was sent. Cross-fades when "Reduce motion" is on.
- **Feedback:** four kinds only — status (the light), completion ("Done"), warning (the preview), error (what happened, what to do).
- Checked in the real app in light and dark, not from mock-ups.

---

## 9. Risks

| Risk | Handling |
|---|---|
| Remote Script API is undocumented and shifts between versions; Live 13 is due early 2027 with no Lite edition announced | All Live calls sit in one file (`ops.py`); the script reports Live's version on connect; README says "tested on 12.4.6". |
| Custom scripts on Lite | Reported working by the base on Lite 12.1.10 and 12.4.16; still the first thing Milestone 1 proves on yours. |
| **Undo grouping: the three source projects disagree** on how steps merge in 12.4.x | Probed on your Live in Milestone 1 before anything depends on it. Known ceiling: hand edits between a request and "undo" can shift the count. |
| The base is young and single-author | Forked and owned; every taken file read before it runs. |
| Mixing without hearing | Safe and balanced, not tasteful. Says so; one undo away. Meter readings are 0–1 and need calibrating to dB first. |
| Tempo detection picks half or double, or struggles on soft singing | Guess nearest the current tempo; Half / Double buttons; always asks before changing the tempo. Changing tempo would stretch the take, so stretching is switched off on it first. |
| Count-in and input device can't be set by script; your last session had input "No Device" | Setup steps plus a plain-language check before any recording. |
| Built-in mic + speakers feed back; Bluetooth speakers add delay | Monitoring off unless headphones; README recommends wired headphones. |
| "No jargon" relies on Claude following instructions | Tool results and errors are already plain; the README test scripts check for it. |
| Scope grew well past "lightweight" | Held to 24 tools and 3 packages; most new ability is instruction text and ported functions, not new machinery. |

---

## 10. Build order

Folder: `~/Claude/Code Directory/projects/produceSir/` (name kept; your rule is never rename a project folder. Everything inside is lowercase `producesir`).

```
produceSir/
  PLAN.md  README.md  install.sh  THIRD_PARTY_NOTICES
  remote_script/producesir/{__init__,surface,bridge,ops}.py   # forked + ported ops
  mcp_server/{server,live_client,listen}.py  pyproject.toml   # forked, trimmed; listen.py new
  tests/{fake_live,test_bridge,test_ops,test_listen}.py       # forked harness + one new
  app/Package.swift  app/Info.plist  app/build.sh
  app/Sources/producesir/{App,Claude}.swift
```

| # | Milestone | Done when |
|---|---|---|
| 1 | Fork the base, rename, strip extras; Remote Script running in your Live with `ping` + `get_set_state` | A one-line terminal command returns your set's tempo and tracks. Also probes on your Live: undo grouping, quantize, meters and their scale, automation, timeline copy, available keys/bass/drum presets. Needs your OK to copy into the User Library. |
| 2 | MCP server with all 24 tools, in three passes: (a) making and recording, (b) mixing, mastering, arranging, (c) listening to takes | From Claude Desktop: use case 1 on an empty set, then 9 and 10 on that beat, then 11 on a short test recording you approve. |
| 3 | SwiftUI panel | Preview, Approve, Undo, Explain, choice buttons and status light work against the same server. |
| 4 | Install: the panel's Connect screen, plus `install.sh` doing the same from a terminal (also adds produceSir to Claude Desktop, after asking) | A fresh user gets to a green light with one button and one step in Ableton. |
| 5 | Mascot and app icon (vector), then `README.md` | Setup under 10 minutes; visuals in place; troubleshooting; the eleven use cases as test scripts. |
| 6 | Open-source release prep — **nothing is published until you say so** | Section 11 checklist passes; you review, then you publish (or tell me to). |

After each: `✅ [what was completed] | [how to test it in Live in under 2 minutes]`.

**Verification.** The forked fake-Live tests run without Ableton (`uv run pytest`), extended for each ported op; `test_listen.py` feeds a generated 97 BPM click and a known scale and must get 97 and the right key back. Live testing uses an **empty, unsaved** set; anything that records or overwrites asks you first. Final check: your six "done when" items, plus: "mix it" then "master it" on the lo-fi beat leaves a song whose main output never clips, each undone with one "undo"; and a tapped 8-bar take sets the tempo within 2 BPM.

**Not doing**
- No fleet of parallel agents: the milestones depend on each other in a line, so it would buy well under 2×.
- No `/graphify` run yet: the folder is empty. Worth running once the code is in.
- No project `CLAUDE.md` unless you ask.
- `/i-have-adhd` isn't an installed skill, so it wasn't applied.

---

## 11. Open-source release (after the final version)

**Licence: MIT.** Matches every project we build on, and is the simplest for others to adopt. `THIRD_PARTY_NOTICES` credits ok2ju, wstierhout / Siddharth Ahuja, Adam Murray and Glincker; the README has a visible "Built on" section thanking them.

**Mascot and icon (vector, drawn as SVG by hand, no image generator):** "Sir" — a small metronome character with a monocle and a bow tie, built from a few flat geometric shapes so it stays sharp at 16 px. One accent colour, which becomes the app's accent. From the same SVG: the app icon (`.icns`, made with macOS's built-in `sips` and `iconutil`), the panel's Connect-screen figure, the README banner, and a small favicon-size mark. I'll show you two or three rough directions before finishing one.

**Repo contents added for release**
```
LICENSE  THIRD_PARTY_NOTICES  .gitignore
assets/  mascot.svg  icon.svg  banner.svg  architecture.svg
         screenshots/ (connect, preview, mix, listen — light and dark)
         demo.gif
```

**README, built to look professional**
1. Banner with the mascot, name, and one line: "Make music in Ableton by just saying what you want."
2. A short demo GIF (say it → preview → approve → it plays).
3. "What you can say" — the eleven use cases as a visual grid, plain language only.
4. Install in three steps, each with a picture: download, press Connect, pick produceSir in Ableton.
5. Screenshots of the panel in light and dark.
6. "How it works" — the architecture as a clean SVG, one paragraph.
7. What it can't do (the honest limits from the top of this plan) and "tested on Live 12 Lite 12.4.6".
8. Troubleshooting in plain words; privacy (your Claude sign-in stays with Claude Code; an optional key stays in your Keychain, audio never leaves your Mac, no tracking); Built on / credits; how to contribute; licence.
Screenshots are captured from the real running app. The demo GIF needs Live on screen, so we record that one together at the end.

**Simple install for other people — one decision to make at publish time**
- **Without an Apple Developer account:** people install with one pasted terminal line that builds the app on their Mac (needs Apple's free Command Line Tools) and opens it. Works, but it's a terminal step.
- **With an Apple Developer account ($99/yr):** a signed, notarized app they download and double-click. Much friendlier for musicians. This is on your "stop and ask" list, so I'll ask when we get there rather than assume.
- Claude Desktop users also get a one-click extension file (`.mcpb`, the same format Producer Pal uses) if you want it; that needs one build-time tool, so I'll ask first.

**Before anything goes public (checklist)**
- No keys, tokens, personal paths, your email or name anywhere in the files or history, unless you choose to put your name on it.
- Third-party notices complete; every borrowed file carries its origin.
- All tests pass; the eleven use cases run on your Live.
- You pick the repo name (suggest `producesir`), public/private, and your GitHub account. **I don't create the repo, commit or push without you telling me to** — that's your standing rule and it stays.
