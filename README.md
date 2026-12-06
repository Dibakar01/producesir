<p align="center"><img src="assets/banner.svg" alt="produceSir: make music in Ableton by just saying what you want" width="820"></p>

# produceSir

You have a song in your head. Ableton has four hundred buttons.

produceSir sits between the two. You say what you want in plain words. It tells you what it is about to do, waits for your yes, and does it inside Ableton Live. If you don't like the result, one tap takes it all back.

It is not a music generator. It doesn't write the song for you. It handles the software so you can stay with the music.

<p align="center">
  <img src="assets/screenshots/start-light.png" alt="The produceSir panel: Sir the metronome, the question What are we doing, and six buttons" width="270">
  <img src="assets/screenshots/approve-light.png" alt="produceSir describing a beat it is about to build, with Cancel and Approve buttons" width="270">
  <img src="assets/screenshots/choices-light.png" alt="produceSir reporting the tempo and key of a recording, with three answer buttons" width="270">
</p>

## What you can say

No Ableton words needed. These all work.

| You say | What happens |
| --- | --- |
| "Make a 90 BPM lo-fi beat with drums, bass and soft keys." | Sets the speed, adds three instruments, writes four sections, and plays the first. |
| "Put Am, F, C, G on the keys, one chord per bar." | A looping four-bar part with those chords. |
| "I want to record my guitar over a simple beat." | Builds the beat, adds a track for the guitar, and asks before it records. |
| "The drums feel too busy." | Thins out the quieter hits and softens the rest. |
| "Make it warmer." | Rolls off the harsh top end on the last thing you touched. |
| "Mix this so everything sits right." | Measures each part, balances levels, spreads parts left and right, adds a little room. |
| "Make it sound finished." | A gentle finishing chain on the main output, checked so it never clips. |
| "Turn this into a three-minute song." | Lays your sections end to end on the timeline. |
| "I just played an idea. Match the song to it." | Reads the take, tells you its speed and key, and offers to set the song to match. |
| "Go back, I liked it before." | Undoes the whole last request, not one step of it. |

The six buttons on the start screen (Create, Record, Mix, Finish, Arrange, Listen) are shortcuts into the same conversation. The text box takes anything.

## How it behaves

1. It reads your song before every request, so it knows what "the guitar" means.
2. It says what it will do in one or two plain sentences, then shows Approve and Cancel. Nothing changes until you approve.
3. Deleting, replacing a part, and recording always ask, every time.
4. If your request is unclear, it asks one question with two or three buttons. Never a form.
5. Undo takes back the whole last request.
6. The Teach me switch adds one line after each change, in Ableton's real terms. Leave it off for plain language. Turn it on when you want to learn the software as you go.

<p align="center">
  <img src="assets/screenshots/start-dark.png" alt="The start screen in dark mode" width="270">
  <img src="assets/screenshots/approve-dark.png" alt="The Approve card in dark mode" width="270">
</p>

## Install

You need:

- A Mac on macOS 14 or later
- Ableton Live 12 Lite (tested on 12.4.6). It has been opened at least once.
- [Claude Code](https://claude.com/code), signed in with your Claude account
- [uv](https://docs.astral.sh/uv/)
- Apple's Command Line Tools: `xcode-select --install`

Then three steps.

**1. Download and build.** Quit Ableton first.

```bash
git clone https://github.com/Dibakar01/producesir.git
cd producesir
./install.sh
```

**2. Press Connect.** Sir appears in your menu bar. Click him, then press Connect. Each step ticks itself off.

<p align="center">
  <img src="assets/screenshots/connect-light.png" alt="The Connect screen with one Connect button" width="270">
  <img src="assets/screenshots/connected-light.png" alt="All four steps ticked: You're connected" width="270">
</p>

**3. Make something.** Ableton opens with produceSir switched on. Click Sir and ask.

If Ableton was already open when you pressed Connect, there is one step to do by hand, once: in Ableton press `Cmd+,`, choose **Tempo & MIDI**, and pick **producesir** under **Control Surface**. The panel shows this when it is needed.

### Using it from the Claude desktop app instead

The panel is optional. `install.sh` offers to add produceSir to the Claude desktop app, so you can ask from a normal chat. Same tools, same rules.

## How it works

<p align="center"><img src="assets/architecture.svg" alt="You, the produceSir panel, the produceSir tools, Ableton Live" width="820"></p>

Three small parts:

- **A script inside Ableton** (`remote_script/`). Plain Python, nothing installed into Live. It listens on your own Mac only, on a random port, behind a token that only your user account can read.
- **A tool server** (`src/producesir_mcp/`). 24 actions Claude can take, plus the plain-language rules and the music sense. It speaks MCP, so any MCP client can use it.
- **The panel** (`app/`). A native menu-bar app in SwiftUI. It runs your own Claude Code in the background with only the produceSir tools switched on.

Three Python packages in total: `mcp`, `numpy`, `soundfile`. No Electron. No database. No server of ours.

## What it can't do

Better you hear it here than find out mid-song.

- **Lite's limits are its limits.** 8 tracks, 16 sections, 2 effect channels. It plans inside them.
- **It can't hear your mix.** Ableton only gives a script level meters. Mixing and finishing are done from level readings and engineering rules, not by ear. The result is safe and balanced. Taste is still yours.
- **It can't export for you.** It gets the song ready, then tells you the one step: `Cmd+Shift+R`, Export.
- **It can't set the count-in or pick your audio device.** Ableton keeps those to itself. It checks them and tells you what to change.
- **Tempo from a recording is a good guess.** Reliable on tapping and strumming, shaky on soft singing. That is why it always asks before changing the song's speed.
- **One note at a time.** It can turn a hummed or played line into notes. Chords from audio are not in this version.
- **No electric piano in Lite.** "Rhodes" becomes the closest soft keys Lite has.
- **Undo has edges.** Solo, arm, metronome, loop and key changes sit outside Ableton's undo history. produceSir tells you when an undo left one of those as it was.

## Privacy

- Your requests go to Claude through your own Claude account. produceSir has no server and collects nothing.
- Your audio never leaves your Mac. Recordings are read locally to find tempo and key.
- If you choose an API key instead of signing in, it is kept in the macOS Keychain and nowhere else.
- The Connect button writes to two places outside this folder: Ableton's `Remote Scripts` folder, and, only when Ableton is closed, Ableton's settings file, with a backup saved beside it.

## Troubleshooting

| What you see | What to do |
| --- | --- |
| The light says "Ableton closed" | Open Ableton. It connects by itself. |
| The light says "Not switched on" | In Ableton: `Cmd+,`, Tempo & MIDI, Control Surface, pick producesir. |
| Connect stops at "Switch produceSir on" and asks you to quit Ableton | Ableton is running an older copy. Save, `Cmd+Q`, open it again. |
| "Sign in to Claude" | Press Sign in. Your browser opens. The panel never sees your password. |
| The panel is gone | Click Sir in the menu bar. It also steps aside whenever you are in another app. |
| Something went wrong mid-request | Press Undo, then ask again in other words. |

## Development

```bash
uv run pytest -q        # 124 tests, no Ableton needed: the tools run against a fake Live
app/build.sh            # builds app/build/produceSir.app (unsigned)
```

All Ableton calls live in one file, `remote_script/producesir/ops.py`. If a Live update breaks something, that is where to look.

Issues and pull requests are welcome. Say what you asked for, what you expected, and what Ableton did.

## Built on

produceSir stands on other people's work, and says so.

- [ok2ju/ableton-mcp](https://github.com/ok2ju/ableton-mcp): the base of the Ableton script, the connection and the tools.
- [wstierhout/ableton-live-mcp](https://github.com/wstierhout/ableton-live-mcp): level meters, input and monitoring, fixed-length recording, capture, quantize, redo.
- [adamjmurray/producer-pal](https://github.com/adamjmurray/producer-pal): an automation fix, and careful notes on how undo behaves.

Full notices are in [THIRD_PARTY_NOTICES](THIRD_PARTY_NOTICES).

produceSir is an independent project. It is not made or endorsed by Ableton or Anthropic. Ableton and Live are trademarks of Ableton AG.

## Licence

[MIT](LICENSE).

Made by Dibakar Upadhyaya, a musician who wanted fewer buttons between the idea and the sound.

First make it exist, then make it perfect. Go make the song exist.
