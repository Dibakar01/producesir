"""Take listening on generated audio: a click at a known tempo, a scale in a known key, known notes."""

import numpy as np
import pytest
import soundfile as sf

from producesir_mcp import listen

SR = 44100


def _write(tmp_path, y, name="take.wav"):
    path = tmp_path / name
    sf.write(path, y.astype("float32"), SR, subtype="PCM_24")  # Live records 24-bit WAV by default
    return str(path)


def _tone(freq, seconds, level=0.5):
    t = np.arange(int(seconds * SR)) / SR
    fade = np.minimum(1, np.minimum(t, seconds - t) / 0.01)
    return level * np.sin(2 * np.pi * freq * t) * fade


def _clicks(bpm, beats):
    y = np.zeros(int(beats * 60 / bpm * SR) + SR)
    burst = np.random.default_rng(0).standard_normal(400) * np.exp(-np.arange(400) / 60)
    for b in range(beats):
        i = int(b * 60 / bpm * SR)
        y[i:i + 400] += burst
    return y


@pytest.mark.parametrize("bpm", [97, 72, 128])
def test_tempo_of_a_click_track(tmp_path, bpm):
    result = listen.analyze(_write(tmp_path, _clicks(bpm, 32)), prior=110)
    assert abs(result["bpm"] - bpm) <= 1.0
    assert result["bpm_half"] == round(result["bpm"] / 2, 1)


def test_slow_take_with_a_matching_prior(tmp_path):
    result = listen.analyze(_write(tmp_path, _clicks(60, 24)), prior=60)
    assert abs(result["bpm"] - 60) <= 1.0
    assert abs(result["bpm_double"] - 120) <= 2.0  # offered, so the user can pick it


def test_key_of_a_scale(tmp_path):
    c_major = [261.63, 293.66, 329.63, 349.23, 392.0, 440.0, 493.88, 523.25, 392.0, 329.63, 261.63, 261.63]
    result = listen.analyze(_write(tmp_path, np.concatenate([_tone(f, 0.5) for f in c_major])))
    assert (result["key_root"], result["key_scale"]) == ("C", "Major")
    a_minor = [220.0, 246.94, 261.63, 293.66, 329.63, 349.23, 392.0, 440.0, 329.63, 261.63, 220.0, 220.0]
    result = listen.analyze(_write(tmp_path, np.concatenate([_tone(f, 0.5) for f in a_minor])))
    assert (result["key_root"], result["key_scale"]) == ("A", "Minor")


def test_onsets_of_taps(tmp_path):
    hits = listen.onsets(_write(tmp_path, _clicks(100, 8)))
    assert len(hits) == 8
    assert abs(hits[1][0] - hits[0][0] - 0.6) < 0.02
    assert [beat for beat, _ in listen.to_grid(hits, 100)][:3] == [0.0, 1.0, 2.0]


def test_melody_of_single_notes(tmp_path):
    gap = np.zeros(int(0.1 * SR))
    y = np.concatenate([_tone(220.0, 0.5), gap, _tone(261.63, 0.5), gap, _tone(329.63, 0.5), gap])
    notes = listen.melody(_write(tmp_path, y))
    assert [pitch for _, _, pitch in notes] == [57, 60, 64]
    assert abs(notes[1][0] - 0.6) < 0.06


def test_silence_is_refused(tmp_path):
    with pytest.raises(ValueError, match="silent"):
        listen.analyze(_write(tmp_path, np.zeros(SR * 2)))
