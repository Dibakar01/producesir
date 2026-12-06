"""The 24 tools, run against the real ops on the fake Live (no socket)."""

import asyncio
import re

import pytest

from fake_live import Application, Song, install_fake_live_module
from producesir import ops
from producesir.bridge import OpError
from producesir_mcp import server
from producesir_mcp.instructions import INSTRUCTIONS
from producesir_mcp.live_client import LiveError


class FakeClient:
    def __init__(self):
        install_fake_live_module()
        self.song = Song()
        self.app = Application(song=self.song)
        self.calls = []

    def call(self, op, args=None):
        self.calls.append(op)
        if op not in ops.OPS:
            raise LiveError("UNKNOWN_OP", f"unknown op {op}")
        try:
            return ops.OPS[op][0](self.song, self.app, args or {})
        except OpError as e:
            raise LiveError(e.code, str(e)) from None


@pytest.fixture
def live(monkeypatch):
    fake = FakeClient()
    monkeypatch.setattr(server, "client", fake)
    monkeypatch.setattr(server, "sleep", lambda s: None)
    monkeypatch.setattr(server, "_mutating", None)
    monkeypatch.setattr(server, "_requests", [[]])
    monkeypatch.setattr(server, "_kept", [[]])
    monkeypatch.setattr(server, "_undone", [])
    monkeypatch.setattr(server, "_last_changed", None)
    return fake


def ok(result):
    assert not result.is_error, result.content[0].text
    return result.structured_content


def refused(result):
    assert result.is_error
    return result.content[0].text


NOTES = [server.Note(pitch=60, start_time=0, duration=1)]


def test_there_are_24_tools_and_instructions_name_only_real_ones():
    names = {t.name for t in asyncio.run(server.mcp.list_tools())}
    assert len(names) == 24
    mentioned = set(re.findall(r"`([a-z_]+)`", INSTRUCTIONS))
    assert mentioned and mentioned <= names, mentioned - names


def test_tracks_and_sections_by_name(live):
    ok(server.create_track("midi", name="Keys"))
    ok(server.set_scene("Verse", scene=0))
    ok(server.write_clip("keys", "Verse", NOTES, length_beats=4))
    assert ok(server.get_clip_notes("Keys", 0))["notes"][0]["pitch"] == 60
    assert "No track matches" in refused(server.get_clip_notes("Guitar", 0))


def test_replacing_a_part_and_deleting_need_a_yes(live):
    ok(server.create_track("midi", name="Bass"))  # Live refuses to delete the only track
    ok(server.create_track("midi", name="Keys"))
    ok(server.write_clip("Keys", 0, NOTES, length_beats=4))
    assert "confirmed=true" in refused(server.write_clip("Keys", 0, NOTES))
    ok(server.write_clip("Keys", 0, NOTES, confirmed=True))
    ok(server.write_clip("Keys", 0, NOTES, mode="add"))  # adding replaces nothing
    assert "confirmed=true" in refused(server.delete("clip", "Keys", 0))
    assert "confirmed=true" in refused(server.delete("track", "Keys"))
    assert "confirmed=true" in refused(server.record("Keys"))
    assert "delete_track" not in live.calls and "record_session" not in live.calls
    ok(server.delete("track", "Keys", confirmed=True))


def test_undo_takes_back_the_whole_last_request(live):
    ok(server.get_set_state(new_request=True))
    ok(server.create_track("midi", name="Keys"))
    ok(server.get_set_state(new_request=True))
    ok(server.set_song(tempo=90))
    ok(server.update_track("Keys", volume_db=-3, name="Soft keys"))  # set_label + set_mix
    live.calls.clear()
    assert ok(server.undo())["undone"] == 3
    assert live.calls.count("undo") == 3
    live.calls.clear()
    assert ok(server.undo("forward"))["redone"] == 3
    ok(server.undo())
    live.calls.clear()
    assert ok(server.undo())["undone"] == 1  # now the request before it: the new track
    assert "Nothing" in refused(server.undo())


def test_reads_and_refusals_cost_no_undo_steps(live):
    ok(server.create_track("midi", name="Keys"))
    ok(server.get_set_state(new_request=True))
    server.get_clip_notes("Keys", 0)
    server.set_song(tempo=5)  # refused by Live
    server.launch(scene=0)
    assert ok(server.get_set_state())["changes_this_request"] == 0


def test_lite_track_limit(live):
    for i in range(8 - len(live.song.tracks)):
        ok(server.create_track("midi", name=f"T{i}"))
    assert ok(server.get_set_state())["room_left"]["tracks"] == 0
    assert "allows 8 tracks" in refused(server.create_track("audio"))


def test_set_song_key_and_bad_values(live):
    assert ok(server.set_song(key_root="a", key_scale="minor"))["key"]
    assert live.song.root_note == 9
    assert "together" in refused(server.set_song(key_root="A"))
    assert "4/4" in refused(server.set_song(time_signature="waltz"))


def test_old_script_is_reported_plainly(live, monkeypatch):
    monkeypatch.setattr(server, "PROTOCOL_VERSION", 999)
    assert "out of date" in refused(server.get_set_state())


def test_changes_ableton_does_not_undo_are_not_counted(live):
    ok(server.create_track("midi", name="Keys"))
    ok(server.get_set_state(new_request=True))
    ok(server.update_track("Keys", solo=True, volume_db=-3))  # one step; the solo part is not in it
    ok(server.set_song(metronome=True, key_root="A", key_scale="Minor"))
    live.calls.clear()
    result = ok(server.undo())
    assert result["undone"] == 1 and live.calls.count("undo") == 1
    assert result["left_as_is"] == ["metronome", "set_scale", "solo"]
    ok(server.get_set_state(new_request=True))
    ok(server.update_track("Keys", solo=False))
    assert "does not cover" in refused(server.undo())
