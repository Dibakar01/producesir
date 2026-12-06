"""produceSir MCP stdio server: 24 tools that drive Ableton Live through the producesir Remote Script.

Forked from ok2ju/ableton-mcp (MIT). Every tool returns a CallToolResult; failures come back as isError
results whose text says what happened and what to do, so the model can tell the user in plain words.
Tracks and scenes are given by index (0-based) or by name. Tools that delete, overwrite or record refuse
until called with confirmed=true. Tests replace the module global `client` with a fake.
"""

import json
import time
from dataclasses import asdict, dataclass
from typing import Literal

from mcp.server.mcpserver import MCPServer
from mcp.types import CallToolResult, TextContent, ToolAnnotations

from . import listen
from .instructions import INSTRUCTIONS
from .live_client import INSTALL_HINT, PROTOCOL_VERSION, LiveClient, LiveError, LiveTimeout, LiveUnavailable

LITE_TRACK_LIMIT = 8
LITE_SCENE_LIMIT = 16
KEY_CLEAR = 0.6  # key match below this is a guess (a clapped take scored 0.41, a keys part 0.72)

client = LiveClient()
mcp = MCPServer("producesir", instructions=INSTRUCTIONS)
sleep = time.sleep  # tests replace this

READ_ONLY = ToolAnnotations(read_only_hint=True, open_world_hint=False)
WRITES = ToolAnnotations(read_only_hint=False, destructive_hint=False, open_world_hint=False)
DESTRUCTIVE = ToolAnnotations(read_only_hint=False, destructive_hint=True, open_world_hint=False)

TrackRef = int | str  # index, track name, "main", or "return A"
SceneRef = int | str  # index or scene name
NOTE_NAMES = {"C": 0, "C#": 1, "DB": 1, "D": 2, "D#": 3, "EB": 3, "E": 4, "F": 5, "F#": 6, "GB": 6,
              "G": 7, "G#": 8, "AB": 8, "A": 9, "A#": 10, "BB": 10, "B": 11}
SOUND_CATEGORIES = ("sounds", "drums", "instruments", "audio_effects", "midi_effects", "plugins", "packs", "user_library")
Category = Literal[SOUND_CATEGORIES]


class Refused(Exception):
    """A request this server turns down before or after calling Live; the message goes to the model."""


@dataclass
class Note:
    pitch: int  # 0-127; for a drum kit use the notes in drum_pads from get_set_state
    start_time: float  # beats from the start of the part (4 beats = 1 bar in 4/4)
    duration: float  # beats
    velocity: int = 100  # 1-127, how hard the note is played


@dataclass
class Section:
    scene: SceneRef
    bars: int  # 1-256 bars of 4/4


@dataclass
class Point:
    time: float  # beats from the start of the part
    value: float | str  # dB for volume and sends, -50..50 for pan, raw (or an item name) for a device control


def _ok(result) -> CallToolResult:
    return CallToolResult(content=[TextContent(text=json.dumps(result, ensure_ascii=False))], structured_content=result)


def _error(message: str) -> CallToolResult:
    return CallToolResult(content=[TextContent(text=message)], is_error=True)


# ---- undo bookkeeping ------------------------------------------------------------------------------------------
# Live makes one undo step per changing bridge op (probed on Live 12.4.6 Lite). A request is the changes made since
# the last get_set_state(new_request=true); undo takes back that many steps.
# ponytail: counts steps, so edits the user makes by hand in Live between a request and its undo shift the count.
# Upgrade path: none in the Live API (no undo history); keep the count and say what was undone.
# Changes Live keeps out of its undo history (probed on 12.4.6): an op made only of these adds no undo step.
# None = every argument. ponytail: undo leaves these as they are and says so; remember and restore the old values
# if users miss it.
NOT_IN_UNDO: dict[str, set[str] | None] = {
    "set_mix": {"solo"},
    "set_track_io": {"arm", "monitoring"},
    "set_transport": {"metronome", "loop", "loop_start", "loop_length"},
    "set_scale": None,
    "record_session": None,  # starting a recording is no step; the finished take is one (counted in record)
    "record_arrangement": None,
}
WHERE = {"track", "slot", "scene", "device_path"}


def _not_undoable(op: str, args: dict) -> list[str]:
    """The parts of this change that Live's undo will not take back."""
    if op not in NOT_IN_UNDO:
        return []
    names = NOT_IN_UNDO[op]
    if op.startswith("record_"):
        return ["arm"]  # the track stays ready to record
    return [op] if names is None else [k for k, v in args.items() if k in names and v is not None]


def _makes_undo_step(op: str, args: dict) -> bool:
    names = NOT_IN_UNDO.get(op, set())
    return names is not None and any(k not in names and k not in WHERE and v is not None for k, v in args.items()) or op not in NOT_IN_UNDO
_mutating: set[str] | None = None
_requests: list[list[str]] = [[]]
_kept: list[list[str]] = [[]]  # per request: changes undo will leave as they are
_undone: list[list[str]] = []
_last_changed: dict | None = None


def _live(op: str, args: dict | None = None):
    """Call the bridge; count an undo step for a changing op. Raises Refused with advice on any failure."""
    global _mutating, _last_changed
    try:
        if _mutating is None:
            hello = client.call("hello", {})
            if hello.get("protocol_version") != PROTOCOL_VERSION:
                raise Refused(f"The produceSir script inside Ableton is out of date. {INSTALL_HINT}")
            _mutating = set(hello.get("mutating_ops", ()))
        result = client.call(op, args or {})
    except LiveError as e:
        if e.message.startswith("unknown op"):
            raise Refused(f"The produceSir script inside Ableton is out of date. {INSTALL_HINT}") from None
        raise Refused(e.message) from None
    except (LiveUnavailable, LiveTimeout) as e:
        raise Refused(str(e)) from None
    if op in _mutating:
        if _makes_undo_step(op, args or {}):
            _requests[-1].append(op)
            _undone.clear()
        _kept[-1].extend(_not_undoable(op, args or {}))
        _last_changed = {"change": op, **{k: v for k, v in (args or {}).items() if k in ("track", "slot", "scene", "device_path")}}
    return result


def _tool(fn):
    """Turn Refused (and bad values) into an isError result."""
    import functools

    @functools.wraps(fn)
    def wrapper(*args, **kwargs):
        try:
            return _ok(fn(*args, **kwargs))
        except Refused as e:
            return _error(str(e))
        except ValueError as e:
            return _error(str(e))

    return wrapper


def _overview() -> dict:
    return _live("get_overview")


def _by_name(items: list[dict], ref, what: str) -> int:
    if isinstance(ref, bool):
        raise Refused(f"{what} must be an index or a name")
    if isinstance(ref, int) or (isinstance(ref, str) and ref.strip().isdigit()):
        i = int(ref)
        if not 0 <= i < len(items):
            raise Refused(f"There is no {what} {i}; the song has {len(items)} (indices start at 0).")
        return i
    want = ref.strip().lower()
    exact = [it["index"] for it in items if it["name"].strip().lower() == want]
    close = exact or [it["index"] for it in items if want in it["name"].lower()]
    if len(close) == 1:
        return close[0]
    names = ", ".join(repr(it["name"]) for it in items)
    raise Refused(f"{'More than one' if close else 'No'} {what} matches {ref!r}. The song has: {names}.")


def _track(ref: TrackRef, overview: dict | None = None) -> int | str:
    """Index of a track, or "main" / "return A" passed through for the bridge."""
    if isinstance(ref, str):
        low = ref.strip().lower()
        if low in ("main", "master", "main output"):
            return "main"
        if low.startswith("return "):
            return "return " + ref.strip()[7:].upper()
    return _by_name((overview or _overview())["tracks"], ref, "track")


def _scene(ref: SceneRef, overview: dict | None = None) -> int:
    return _by_name((overview or _overview())["scenes"], ref, "section")


def _given(**fields) -> dict:
    return {k: v for k, v in fields.items() if v is not None}


def _confirm(confirmed: bool, what: str):
    if not confirmed:
        raise Refused(f"Not done yet: {what} Ask the user in plain words first; after a clear yes, call again with confirmed=true.")


# ---- 1-4: reading ----------------------------------------------------------------------------------------------

@mcp.tool(annotations=READ_ONLY)
@_tool
def get_set_state(new_request: bool = False):
    """Read the whole song: tempo, time signature, key (scale), whether it is playing, transport (metronome, loop,
    count_in_bars), every track (index, name, type, devices, drum_pads, mix, io, clip_slots), the sections (scenes),
    the shared effect channels (return_tracks) and the main output. Indices are 0-based.
    Pass new_request=true on the FIRST call of each new user request: it marks where `undo` goes back to.
    mix is {volume_db, pan -50..50, mute, solo, sends by letter}; dB null means silent. io (tracks that can record) is
    {arm, input, input_channel, input_channels_available, monitoring}. drum_pads lists {note, name} for a drum kit:
    use those notes as pitches. room_left says how many tracks and sections can still be added (Lite: 8 and 16).
    last_changed is what the previous change touched, for "this" and "that"."""
    hello = _live("hello")
    if new_request and (_requests[-1] or _kept[-1]):
        _requests.append([])
        _kept.append([])
    overview = _overview()
    lite = hello.get("variant") == "Lite"
    used = sum(1 for t in overview["tracks"] if t["type"] in ("midi", "audio"))
    return {
        **overview,
        "live_version": hello.get("live_version"), "edition": hello.get("variant"),
        "room_left": {
            "tracks": LITE_TRACK_LIMIT - used if lite else None,
            "sections": LITE_SCENE_LIMIT - overview["scene_count"] if lite else None,
        },
        "last_changed": _last_changed,
        "changes_this_request": len(_requests[-1]),
    }


@mcp.tool(annotations=READ_ONLY)
@_tool
def get_clip_notes(track: TrackRef, scene: SceneRef):
    """Read one part (clip): name, length in beats, loop, and for a part with notes its notes
    [{pitch, start_time, duration, velocity}] sorted by time, in the shape `write_clip` takes. For a recording
    (is_audio true) you get file, gain, pitch and warping instead of notes."""
    ov = _overview()
    where = {"track": _track(track, ov), "slot": _scene(scene, ov)}
    clip = _live("get_clip", where)
    if not clip["is_audio"]:
        clip["notes"] = _live("get_notes", where)["notes"]
    return clip


def _device_path(device) -> list[int]:
    return [device] if isinstance(device, int) and not isinstance(device, bool) else list(device)


@mcp.tool(annotations=READ_ONLY)
@_tool
def get_device_params(track: TrackRef, device: int | list[int] = 0):
    """Read one sound's or effect's controls: {name, value, min, max, display, quantized, enabled}; switches also list
    their choices in items. display is Ableton's own text for the value, e.g. "1.20 kHz". device is its position on
    the track (0 = first; see devices in `get_set_state`), or a path [device, chain, device] into a rack.
    track may be "main" or "return A"."""
    return _live("get_device", {"track": _track(track), "device_path": _device_path(device)})


def _matches(name: str, want: str) -> bool:
    return all(word in name.lower() for word in want.lower().split())


@mcp.tool(annotations=READ_ONLY)
@_tool
def list_sounds(category: Category, folder: list[str] | None = None, search: str | None = None):
    """Find instruments, drum kits, ready-made sounds and effects in Ableton's library.
    category: sounds (ready-made instruments by type: Bass, Piano & Keys, Pad...), drums (kits), instruments,
    audio_effects, midi_effects, plugins (the user's own VST/AU), packs, user_library.
    Without search you get one folder level: items [{name, is_folder, is_loadable}]; open a folder by adding its name
    to folder. With search you get every loadable item in this folder and one level below whose name contains all
    the words, e.g. category sounds, search "e-piano". Pass a result's path to `load_device` or `create_track`."""
    path = folder or []
    level = _live("browse", {"root": category, "path": path})
    if not search:
        return level
    found = [{"name": i["name"], "path": path + [i["name"]]} for i in level["items"] if i["is_loadable"] and _matches(i["name"], search)]
    for sub in [i["name"] for i in level["items"] if i["is_folder"]]:
        for i in _live("browse", {"root": category, "path": path + [sub]})["items"]:
            if i["is_loadable"] and _matches(i["name"], search):
                found.append({"name": i["name"], "path": path + [sub, i["name"]]})
    return {"category": category, "search": search, "found": found[:60], "total": len(found)}


# ---- 5-6: transport and song settings --------------------------------------------------------------------------

@mcp.tool(annotations=WRITES)
@_tool
def transport(action: Literal["play", "continue", "stop", "play_timeline"], from_bar: int = 1):
    """Start or stop playback. play starts from the beginning, continue carries on from where it stopped,
    stop stops everything. play_timeline plays the finished song on the timeline (the Arrangement, after
    `arrange_song`) from from_bar; it stops the looping sections first. To hear a section, use `launch`."""
    if action == "stop":
        return _live("stop")
    if action == "play_timeline":
        return _live("play_arrangement", {"from_bar": from_bar})
    return _live("play", {"resume": action == "continue"})


@mcp.tool(annotations=WRITES)
@_tool
def set_song(
    tempo: float | None = None, key_root: str | None = None, key_scale: str | None = None,
    time_signature: str | None = None, metronome: bool | None = None,
    loop: bool | None = None, loop_start_bar: int | None = None, loop_bars: int | None = None,
):
    """Change song-wide settings; give only what should change. tempo in BPM (20-999). key_root like "A" or "F#"
    with key_scale "Major" or "Minor" (Ableton's scale names; both are needed). time_signature like "4/4" or "6/8".
    metronome on/off (the click). loop with loop_start_bar and loop_bars repeats that stretch of the timeline."""
    done = {}
    if tempo is not None:
        done.update(_live("set_tempo", {"bpm": tempo}))
    if (key_root is None) != (key_scale is None):
        raise Refused("Give key_root and key_scale together, e.g. A and Minor.")
    if key_root is not None:
        root = NOTE_NAMES.get(key_root.strip().upper())
        if root is None:
            raise Refused(f"{key_root!r} is not a note name; use C, C#, D ... B.")
        done["key"] = _live("set_scale", {"root_note": root, "scale_name": key_scale.strip().title()})
    more = _given(metronome=metronome, loop=loop)
    if time_signature is not None:
        try:
            top, bottom = (int(x) for x in time_signature.split("/"))
        except ValueError:
            raise Refused('time_signature looks like "4/4" or "6/8".') from None
        more.update(signature_numerator=top, signature_denominator=bottom)
    if loop_start_bar is not None or loop_bars is not None:
        ov = _overview()
        per_bar = ov["signature_numerator"] * 4 / ov["signature_denominator"]
        if loop_start_bar is not None:
            more["loop_start"] = (loop_start_bar - 1) * per_bar
        if loop_bars is not None:
            more["loop_length"] = loop_bars * per_bar
    if more:
        done.update(_live("set_transport", more))
    if not done:
        raise Refused("Give at least one setting to change.")
    return done


# ---- 7-8: tracks -----------------------------------------------------------------------------------------------

def _load(track, name: str | None = None, path: list[str] | None = None, category: str | None = None):
    """Put a sound or effect on a track: a built-in device by name, else the library item at category/path,
    else the first library item whose name matches."""
    if path:
        return _live("load_item", {"track": track, "root": category or "sounds", "path": path})
    if not name:
        raise Refused("Give a name, or a category and path from list_sounds.")
    try:
        return _live("insert_device", {"track": track, "device_name": name})
    except Refused as builtin:
        if isinstance(track, str):  # library items load onto the selected regular track only
            raise Refused(f"{builtin} Only Ableton's built-in effects can go on {track}.") from None
    for root in ([category] if category else ("sounds", "drums", "instruments", "audio_effects", "plugins")):
        hits = list_sounds.__wrapped__(root, None, name)["found"]
        exact = [h for h in hits if h["name"].lower().rsplit(".", 1)[0] == name.lower()]
        if exact or hits:
            hit = (exact or hits)[0]
            return {**_live("load_item", {"track": track, "root": root, "path": hit["path"]}), "loaded": hit["name"]}
    raise Refused(f"Nothing called {name!r} in Ableton's library. Use list_sounds to see what there is.")


@mcp.tool(annotations=WRITES)
@_tool
def create_track(
    kind: Literal["midi", "audio"], name: str | None = None, sound: str | None = None,
    sound_category: Category | None = None, sound_path: list[str] | None = None, position: int = -1,
):
    """Add a track. kind midi is for parts with notes (drums, bass, keys); audio is for recording a voice or an
    instrument through the microphone. sound puts an instrument on a midi track in the same call: a built-in name
    ("Drift") or a library sound by name ("808 Core Kit", "E-Piano Rhodish"), or give sound_category and sound_path
    from `list_sounds`. position -1 adds it at the end. Lite allows 8 tracks: reuse an empty track when there is one
    (name it with `update_track`, add a sound with `load_device`)."""
    hello, ov = _live("hello"), _overview()
    used = sum(1 for t in ov["tracks"] if t["type"] in ("midi", "audio"))
    if hello.get("variant") == "Lite" and used >= LITE_TRACK_LIMIT:
        raise Refused(f"Ableton Live Lite allows {LITE_TRACK_LIMIT} tracks and the song has {used}. Reuse a track or ask the user which one to remove.")
    made = _live(f"create_{kind}_track", _given(index=position, name=name))
    if sound or sound_path:
        if kind != "midi":
            raise Refused("The track was added, but only midi tracks take an instrument sound.")
        made["sound"] = _load(made["index"], sound, sound_path, sound_category)
    return made


@mcp.tool(annotations=WRITES)
@_tool
def update_track(
    track: TrackRef, name: str | None = None, volume_db: float | None = None, pan: float | None = None,
    mute: bool | None = None, solo: bool | None = None, sends: dict[str, float] | None = None,
    arm: bool | None = None, input: str | None = None, input_channel: str | None = None,
    monitoring: Literal["in", "auto", "off"] | None = None,
):
    """Change one track; give only what should change. track may be "main" (the main output) or "return A"/"return B"
    (the shared effect channels) for volume_db and pan.
    volume_db: 0 is the default, max +6. pan: -50 (left) .. 50 (right). sends: how much goes to the shared effects,
    by letter in dB, e.g. {"A": -15}. solo does not unsolo other tracks.
    Recording: arm readies the track; input and input_channel pick what it records by the names Ableton shows
    (e.g. "Ext. In" and "1"); a wrong name returns the valid choices. monitoring: "auto" lets the player hear
    themselves while recording (use with headphones), "off" does not (use with speakers), "in" always."""
    t = _track(track)
    done = {}
    if name is not None:
        if isinstance(t, str):
            raise Refused("The main output and shared effect channels keep their names.")
        done["name"] = _live("set_label", {"track": t, "name": name})["name"]
    mix = _given(volume_db=volume_db, pan=pan, mute=mute, solo=solo, sends=sends)
    if mix:
        done["mix"] = _live("set_mix", {"track": t, **mix})
    io = _given(arm=arm, input=input, input_channel=input_channel, monitoring=monitoring)
    if io:
        done["io"] = _live("set_track_io", {"track": t, **io})
    if not done:
        raise Refused("Give at least one thing to change.")
    return done


# ---- 9-12: parts (clips) ---------------------------------------------------------------------------------------

@mcp.tool(annotations=DESTRUCTIVE)
@_tool
def write_clip(
    track: TrackRef, scene: SceneRef, notes: list[Note], length_beats: float = 16.0, name: str | None = None,
    mode: Literal["replace", "add"] = "replace", confirmed: bool = False,
):
    """Write a part with notes on a midi track, in the given section. length_beats: 16 is 4 bars of 4/4.
    mode replace writes the part fresh; if the slot already holds a part it is replaced, which needs the user's yes
    and confirmed=true. mode add keeps the existing notes and adds these. Times and durations are in beats.
    For a drum kit, take pitches from drum_pads in `get_set_state`. The track needs a sound or it plays silent."""
    ov = _overview()
    t, s = _track(track, ov), _scene(scene, ov)
    if isinstance(t, str):
        raise Refused("Parts live on regular tracks, not on the main output or shared effect channels.")
    slot = ov["tracks"][t]["clip_slots"][s]
    payload = [asdict(n) for n in notes]
    if mode == "add" and slot["has_clip"]:
        return _live("add_notes", {"track": t, "slot": s, "notes": payload})
    if slot["has_clip"]:
        _confirm(confirmed, f"this would replace the part {slot['name']!r} already there.")
    return _live("write_clip", {"track": t, "slot": s, "length_beats": length_beats, "notes": payload, **_given(name=name)})


@mcp.tool(annotations=WRITES)
@_tool
def quantize_clip(track: TrackRef, scene: SceneRef, grid: Literal["1/4", "1/8", "1/8T", "1/16", "1/16T", "1/32"] = "1/16", amount: float = 1.0):
    """Tighten the timing of a part: pull its notes towards the grid. amount 1 snaps them exactly, 0.5 moves them
    halfway (keeps some human feel)."""
    ov = _overview()
    return _live("quantize_clip", {"track": _track(track, ov), "slot": _scene(scene, ov), "grid": grid, "amount": amount})


@mcp.tool(annotations=WRITES)
@_tool
def update_clip(
    track: TrackRef, scene: SceneRef, name: str | None = None,
    looping: bool | None = None, loop_start: float | None = None, loop_end: float | None = None,
    start_marker: float | None = None, end_marker: float | None = None,
    gain: float | None = None, pitch_semitones: int | None = None, warping: bool | None = None,
):
    """Change one part; give only what should change. name renames it. looping, loop_start, loop_end and
    start_marker, end_marker (beats) trim or loop it. For a recording only: gain (raw 0..1; read gain_display in the
    result), pitch_semitones (-48..48), warping (stretch to follow the song's tempo; set it on its own)."""
    ov = _overview()
    where = {"track": _track(track, ov), "slot": _scene(scene, ov)}
    done = {}
    if name is not None:
        done["name"] = _live("set_label", {**where, "name": name})["name"]
    fields = _given(looping=looping, loop_start=loop_start, loop_end=loop_end, start_marker=start_marker,
                    end_marker=end_marker, gain=gain, pitch_coarse=pitch_semitones, warping=warping)
    if fields:
        done.update(_live("set_clip", {**where, **fields}))
    if not done:
        raise Refused("Give at least one thing to change.")
    return done


@mcp.tool(annotations=WRITES)
@_tool
def launch(scene: SceneRef | None = None, track: TrackRef | None = None, stop: bool = False):
    """Play a section, or one part. scene alone plays every part in that section together; scene and track plays just
    that track's part. stop=true stops the looping parts (all of them, or one track's) while the song keeps running;
    use `transport` stop to stop everything. Playback starts by itself."""
    ov = _overview()
    if stop:
        return _live("stop_clips", _given(track=None if track is None else _track(track, ov)))
    if scene is None:
        raise Refused("Say which section to play.")
    if track is None:
        return _live("fire_scene", {"scene": _scene(scene, ov)})
    return _live("fire_clip", {"track": _track(track, ov), "slot": _scene(scene, ov)})


# ---- 13-14: copying and sections -------------------------------------------------------------------------------

@mcp.tool(annotations=WRITES)
@_tool
def duplicate(
    what: Literal["clip", "scene", "track"], track: TrackRef | None = None, scene: SceneRef | None = None,
    to_track: TrackRef | None = None, to_scene: SceneRef | None = None, name: str | None = None,
):
    """Copy a part, a section or a track. clip: track and scene say which part, to_scene (and to_track, default the
    same track) say where; the target must be empty. scene: copies the whole section with all its parts to a new
    section directly below it; name names the copy. track: copies the track with its sound and parts."""
    hello, ov = _live("hello"), _overview()
    lite = hello.get("variant") == "Lite"
    if what == "clip":
        if track is None or scene is None or to_scene is None:
            raise Refused("To copy a part give track, scene and to_scene.")
        t = _track(track, ov)
        return _live("copy_clip", {"track": t, "slot": _scene(scene, ov),
                                   "to_track": t if to_track is None else _track(to_track, ov), "to_slot": _scene(to_scene, ov)})
    if what == "scene":
        if scene is None:
            raise Refused("Say which section to copy.")
        if lite and ov["scene_count"] >= LITE_SCENE_LIMIT:
            raise Refused(f"Ableton Live Lite allows {LITE_SCENE_LIMIT} sections and the song has them all. Reuse an empty one.")
        return _live("create_scene", {"copy_of": _scene(scene, ov), **_given(name=name)})
    if track is None:
        raise Refused("Say which track to copy.")
    used = sum(1 for t in ov["tracks"] if t["type"] in ("midi", "audio"))
    if lite and used >= LITE_TRACK_LIMIT:
        raise Refused(f"Ableton Live Lite allows {LITE_TRACK_LIMIT} tracks and the song has {used}.")
    made = _live("duplicate_track", {"track": _track(track, ov)})
    if name is not None:
        made["name"] = _live("set_label", {"track": made["index"], "name": name})["name"]
    return made


@mcp.tool(annotations=WRITES)
@_tool
def set_scene(name: str, scene: SceneRef | None = None, position: int = -1):
    """Name a section, or add a new one. With scene, renames that section (e.g. "Verse"). Without scene, adds a new
    empty section called name at position (-1 = at the end). Lite allows 16 sections: a new song starts with 8 empty
    ones, so name and reuse those first."""
    ov = _overview()
    if scene is not None:
        return _live("set_label", {"scene": _scene(scene, ov), "name": name})
    if _live("hello").get("variant") == "Lite" and ov["scene_count"] >= LITE_SCENE_LIMIT:
        raise Refused(f"Ableton Live Lite allows {LITE_SCENE_LIMIT} sections and the song has them all. Rename an empty one instead.")
    return _live("create_scene", {"index": position, "name": name})


# ---- 15-17: sounds, effects and movement -----------------------------------------------------------------------

@mcp.tool(annotations=WRITES)
@_tool
def load_device(track: TrackRef, name: str | None = None, category: Category | None = None, path: list[str] | None = None):
    """Put an instrument or effect on a track. name: a built-in effect or instrument ("Reverb", "Compressor",
    "Channel EQ", "Limiter", "Auto Filter", "Drift") is added after what is there; any other name is looked up in the
    library (a sound, a drum kit, the user's own plugin). Or give category and path exactly as `list_sounds` returned
    them. Loading an instrument replaces the track's current instrument; effects are added. track "main" (the main
    output) and "return A"/"return B" take built-in effects only. The result's device_index is its position, for
    `get_device_params`."""
    return _load(_track(track), name, path, category)


@mcp.tool(annotations=WRITES)
@_tool
def set_device_params(track: TrackRef, values: dict[str, float | str], device: int | list[int] = 0):
    """Turn the controls of one sound or effect, all at once. values maps a control name from `get_device_params`
    (case ignored) to a raw number between its min and max, or for a switch one of its items, e.g.
    {"Frequency": 0.6, "Device On": "Off"}. Raw numbers are not units: read display in the result and adjust.
    If any entry is wrong, nothing changes."""
    return _live("set_parameters", {"track": _track(track), "device_path": _device_path(device), "values": values})


@mcp.tool(annotations=WRITES)
@_tool
def write_automation(track: TrackRef, scene: SceneRef, target: str, points: list[Point], device: int | list[int] | None = None):
    """Make something move over time inside one part: a fade, a rise, a filter sweep. Without device, target is
    "volume", "pan", or "send A"/"send B" (volume and sends in dB, pan -50..50). With device (position on this
    track), target is one of its control names and values are raw, between that control's min and max.
    points [{time, value}] in rising time order, time in beats from the start of the part; the value glides between
    points and holds after the last. Replaces any earlier movement of that control in this part; points [] clears it."""
    ov = _overview()
    args = {"track": _track(track, ov), "slot": _scene(scene, ov), "parameter": target, "points": [asdict(p) for p in points]}
    if device is not None:
        args["device_path"] = _device_path(device)
    return _live("set_envelope", args)


# ---- 18-19: measuring and arranging ----------------------------------------------------------------------------

@mcp.tool(annotations=WRITES)
@_tool
def measure_levels(bars: int = 4, scene: SceneRef | None = None):
    """Play for a few bars and report how loud each track and the main output got: peak_db per track (approximate;
    null = silent) and for main, with clipped true if the main output hit its ceiling. scene plays that section
    first; without it, whatever is playing is measured (or playback starts). This is the only way to "hear":
    use it before and after mixing or mastering. Takes as long as the bars last (max 16)."""
    if not 1 <= bars <= 16:
        raise Refused("bars must be 1 to 16.")
    ov = _overview()
    started = False
    if scene is not None:
        _live("fire_scene", {"scene": _scene(scene, ov)})
        started = not ov["is_playing"]
    elif not ov["is_playing"]:
        _live("play", {"resume": True})
        started = True
    per_bar = ov["signature_numerator"] * 4 / ov["signature_denominator"]
    sleep(0.6)  # a launched section starts on the next bar line; let it get going
    _live("meter_start")
    sleep(min(60.0, bars * per_bar * 60 / ov["tempo"]))
    levels = _live("meter_read")
    if started:
        _live("stop")
    return {**levels, "bars": bars, "note": "Readings are peak levels, approximate; they are not loudness (LUFS)."}


@mcp.tool(annotations=DESTRUCTIVE)
@_tool
def arrange_song(sections: list[Section], replace: bool = False, confirmed: bool = False):
    """Lay sections end to end on the timeline to make the full song, e.g. [{"scene": "Intro", "bars": 8},
    {"scene": "Verse", "bars": 16}, ...]. Each part repeats to fill its section, so bars*4 must be a multiple of the
    part's length in beats. If the timeline already has material it is refused unless replace=true, which clears it
    first and needs the user's yes and confirmed=true. Then `transport` play_timeline plays it. 4/4 only."""
    if replace:
        _confirm(confirmed, "this would clear what is already on the timeline.")
    ov = _overview()
    return _live("arrange", {"sections": [{"scene": _scene(s.scene, ov), "bars": s.bars} for s in sections], "replace": replace})


# ---- 20-22: capturing, recording, listening --------------------------------------------------------------------

@mcp.tool(annotations=WRITES)
@_tool
def capture_midi():
    """Keep what the user just played on their keyboard, even though recording was not on: it becomes a new part.
    For "I just played something good, keep it"."""
    return _live("capture_midi")


@mcp.tool(annotations=DESTRUCTIVE)
@_tool
def record(
    track: TrackRef, bars: int = 8, where: Literal["section", "timeline"] = "section",
    scene: SceneRef | None = None, from_bar: int = 1, confirmed: bool = False,
):
    """Record the user's voice, instrument or keyboard onto one track for a set number of bars, then stop by itself.
    Always tell the user what will happen and get a yes first ("I'll count you in, then record 8 bars. Start?"),
    then call with confirmed=true. where section: records into that section's empty slot on the track while the
    section's other parts play along (scene defaults to the first section where the track is free); the take then
    loops. where timeline: records onto the timeline from from_bar. Waits until the take is finished and returns it.
    The count-in length is the user's Ableton setting (count_in_bars in `get_set_state`)."""
    _confirm(confirmed, f"recording {bars} bars has not started.")
    ov = _overview()
    t = _track(track, ov)
    if isinstance(t, str) or ov["tracks"][t]["io"] is None:
        raise Refused("That track cannot record. Use an audio track for a microphone or a midi track for a keyboard.")
    per_bar = ov["signature_numerator"] * 4 / ov["signature_denominator"]
    count_in = ov["transport"]["count_in_bars"] or 0
    seconds = (bars + count_in + 1) * per_bar * 60 / ov["tempo"]
    if where == "timeline":
        started = _live("record_arrangement", {"track": t, "bars": bars, "from_bar": from_bar})
    else:
        slots = ov["tracks"][t]["clip_slots"]
        if scene is not None:
            s = _scene(scene, ov)
        else:
            free = [sl["slot"] for sl in slots if not sl["has_clip"]]
            if not free:
                raise Refused("Every section already has a part on that track. Ask the user which one to replace, or add a section.")
            s = free[0]
        # Without this, tracks with no part in this section play the song laid out on the timeline while the
        # take records (heard on Live 12.4.6): the player hears the wrong thing and the microphone picks it up.
        _live("stop_clips")
        started = _live("record_session", {"track": t, "slot": s, "bars": bars})
    deadline = time.monotonic() + seconds + 15
    seen = False
    while time.monotonic() < deadline:
        sleep(0.5)
        state = _live("recording_state")
        busy = bool(state["session_recording"]) or state["arrangement_recording"] or state["counting_in"]
        seen = seen or busy
        if seen and not busy:
            break
    else:
        return {**started, "finished": False, "note": "Recording did not finish in time; it may be waiting. Check Ableton."}
    _requests[-1].append("recorded take")  # Live adds its own undo step for the new take
    if where == "timeline":
        return {**started, "finished": True}
    return {**started, "finished": True, "take": _live("get_clip", {"track": t, "slot": s})}


@mcp.tool(annotations=WRITES)
@_tool
def listen_to_take(
    track: TrackRef, scene: SceneRef, want: Literal["tempo_and_key", "rhythm", "melody"] = "tempo_and_key",
    apply: Literal["as_heard", "half", "double"] | None = None,
    to_track: TrackRef | None = None, to_scene: SceneRef | None = None, drum_note: int = 36,
):
    """Listen to a recording (the part at track/scene) and work out what was played.
    want tempo_and_key: returns bpm (with bpm_half and bpm_double, the usual mix-ups) and the key; when key_clear is
    false (clapping, tapping, noise) do not mention a key, and applying leaves the song's key alone. It changes nothing
    unless apply is given: tell the user what you heard and offer Yes / half / double, then call again with apply
    as_heard, half or double. Applying sets the song's tempo and key and switches the take's stretching off first,
    so the take itself keeps its speed.
    want rhythm: turns tapped or beatboxed hits into notes (pitch drum_note) on to_track/to_scene, a midi track.
    want melody: turns a hummed, sung or single-string line into notes on to_track/to_scene. One note at a time only;
    chords are not recognised. Both snap to sixteenth notes and replace nothing: the target slot must be empty."""
    ov = _overview()
    where = {"track": _track(track, ov), "slot": _scene(scene, ov)}
    take = _live("get_clip", where)
    if not take["is_audio"]:
        raise Refused("That part has notes, not a recording. Read it with get_clip_notes.")
    if want == "tempo_and_key":
        heard = listen.analyze(take["file"], prior=ov["tempo"])
        heard["key_clear"] = heard["key_confidence"] >= KEY_CLEAR  # claps and taps have no key
        if apply is None:
            return {**heard, "song_tempo": ov["tempo"], "applied": False}
        bpm = {"as_heard": heard["bpm"], "half": heard["bpm_half"], "double": heard["bpm_double"]}[apply]
        if not 20 <= bpm <= 999:
            raise Refused(f"{bpm} is outside the tempos Ableton allows.")
        if take["warping"]:
            _live("set_clip", {**where, "warping": False})
        _live("set_tempo", {"bpm": bpm})
        key = _live("set_scale", {"root_note": heard["key_root_note"], "scale_name": heard["key_scale"]}) if heard["key_clear"] else None
        return {**heard, "applied": True, "tempo": bpm, "key": key}
    if to_track is None or to_scene is None:
        raise Refused("Say where the notes should go: to_track (a midi track with a sound) and to_scene.")
    tt, ts = _track(to_track, ov), _scene(to_scene, ov)
    if isinstance(tt, str) or ov["tracks"][tt]["type"] != "midi":
        raise Refused("Notes need a midi track.")
    if ov["tracks"][tt]["clip_slots"][ts]["has_clip"]:
        raise Refused("That slot already has a part. Pick an empty section for the notes.")
    # A take recorded in Live starts start_marker beats into its file and plays at the song tempo.
    offset = take["start_marker"] if take["warping"] else take["start_marker"] * ov["tempo"] / 60
    if want == "rhythm":
        hits = listen.to_grid(listen.onsets(take["file"]), ov["tempo"], offset)
        notes = [{"pitch": drum_note, "start_time": beat, "duration": 0.25, "velocity": max(1, min(127, int(50 + 77 * s)))} for beat, s in hits]
    else:
        runs = listen.to_grid(listen.melody(take["file"]), ov["tempo"], offset)
        notes = [{"pitch": pitch, "start_time": beat, "duration": max(0.25, round(sec * ov["tempo"] / 60 / 0.25) * 0.25), "velocity": 100}
                 for beat, sec, pitch in runs]
    if not notes:
        raise Refused("Nothing clear enough to turn into notes was heard. A cleaner, louder take works better.")
    length = max(4.0, -(-max(n["start_time"] + n["duration"] for n in notes) // 4) * 4)
    written = _live("write_clip", {"track": tt, "slot": ts, "length_beats": length, "notes": notes, "name": f"from {take['name'] or 'take'}"})
    return {**written, "want": want, "lowest": min(n["pitch"] for n in notes), "highest": max(n["pitch"] for n in notes)}


# ---- 23-24: deleting and undo ----------------------------------------------------------------------------------

@mcp.tool(annotations=DESTRUCTIVE)
@_tool
def delete(
    what: Literal["track", "clip", "device"], track: TrackRef, scene: SceneRef | None = None,
    device: int | list[int] | None = None, confirmed: bool = False,
):
    """Remove a track (with everything on it), one part (track and scene), or one sound/effect (track and device
    position). Always ask the user first in plain words and get a yes, then call with confirmed=true. `undo` brings
    it back. After removing a track the later tracks' indices shift down by one."""
    ov = _overview()
    t = _track(track, ov)
    if what == "device":
        if device is None:
            raise Refused("Say which device: its position on the track.")
        _confirm(confirmed, "removing that sound or effect needs the user's yes.")
        return _live("delete_device", {"track": t, "device_path": _device_path(device)})
    if isinstance(t, str):
        raise Refused("The main output and shared effect channels cannot be removed.")
    if what == "track":
        _confirm(confirmed, f"removing the track {ov['tracks'][t]['name']!r} and everything on it needs the user's yes.")
        return _live("delete_track", {"track": t})
    if scene is None:
        raise Refused("Say which section's part to remove.")
    _confirm(confirmed, "removing that part needs the user's yes.")
    return _live("delete_clip", {"track": t, "slot": _scene(scene, ov)})


@mcp.tool(annotations=WRITES)
@_tool
def undo(direction: Literal["back", "forward"] = "back", steps: int | None = None):
    """Take back the last request, or bring it back. back with no steps undoes everything changed in the most recent
    request (all of it, in one go); forward redoes what was just undone. steps undoes or redoes exactly that many
    single changes instead. For "undo", "go back", "I liked it before", "I don't like it"."""
    if direction == "forward":
        group = _undone.pop() if _undone and steps is None else None
        n = len(group) if group else (steps or 1)
        done = 0
        for _ in range(n):
            try:
                client.call("redo", {})
            except LiveError:
                break
            except (LiveUnavailable, LiveTimeout) as e:
                raise Refused(str(e)) from None
            done += 1
        if group:
            _requests.append(group)
            _kept.append([])
        return {"redone": done}
    if steps is None:
        while len(_requests) > 1 and not _requests[-1] and not _kept[-1]:
            _requests.pop()
            _kept.pop()
        group, kept = _requests[-1], sorted(set(_kept[-1]))
        _kept[-1].clear()
        if not group and not kept:
            raise Refused("Nothing made through produceSir is left to undo.")
        if not group:
            raise Refused(f"Ableton's undo does not cover that change ({', '.join(kept)}). Set it back directly instead.")
        n = len(group)
    else:
        group, n = None, steps
    done = 0
    for _ in range(n):
        try:
            client.call("undo", {})
        except LiveError:
            break
        except (LiveUnavailable, LiveTimeout) as e:
            raise Refused(str(e)) from None
        done += 1
    if group is not None:
        _undone.append(list(group))
        group.clear()
    else:
        del _requests[-1][max(0, len(_requests[-1]) - done):]
    result = {"undone": done, "what": group_summary(_undone[-1]) if group is not None else None}
    if group is not None and kept:
        result["left_as_is"] = kept  # Ableton's undo skips these; set them back directly if the user wants
    return result


def group_summary(ops: list[str]) -> str:
    counts: dict[str, int] = {}
    for op in ops:
        counts[op] = counts.get(op, 0) + 1
    return ", ".join(f"{op} x{n}" if n > 1 else op for op, n in counts.items())


def main():
    mcp.run("stdio")
