"""Listen to a recorded take: tempo, key, tapped rhythm and single-note melody. numpy + soundfile only.

Runs in the MCP server process, never inside Live. Everything works on the whole file after recording stops.
"""

import numpy as np
import soundfile as sf

N_FFT = 2048
HOP = 256
MAJOR = np.array([6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88])  # Krumhansl-Kessler
MINOR = np.array([6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17])
NOTE_NAMES = ("C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B")
MAX_SECONDS = 180  # ponytail: analyses the first 3 minutes only; chunk the file if longer takes ever matter


def load(path):
    """Mono float samples and the sample rate. Raises ValueError with a plain reason."""
    try:
        y, sr = sf.read(path, dtype="float32", always_2d=True)
    except Exception as e:  # soundfile raises its own error types
        raise ValueError(f"could not read the recording: {e}") from None
    y = y.mean(axis=1)[: MAX_SECONDS * sr]
    if len(y) < KEY_FFT * 2 or float(np.abs(y).max()) < 1e-4:
        raise ValueError("the recording is silent or too short to analyse")
    return y, sr


def _spectrum(y):
    frames = np.lib.stride_tricks.sliding_window_view(y, N_FFT)[::HOP] * np.hanning(N_FFT)
    return np.abs(np.fft.rfft(frames, axis=1))


def _flux(mag):
    """Onset strength per frame: how much the spectrum grew since the frame before."""
    log = np.log1p(100 * mag)
    return np.maximum(0, np.diff(log, axis=0)).sum(axis=1)


def tempo(flux, fps, prior=110.0):
    """BPM from the autocorrelation of the onset strength, preferring candidates near prior.
    Half and double tempo are the usual mistakes, so callers offer those too."""
    x = flux - flux.mean()
    spec = np.fft.rfft(x, 2 * len(x))
    ac = np.fft.irfft(spec * np.conj(spec))[: len(x)]
    lags = np.arange(len(ac))

    def strength(bpm):
        return np.interp(60 * fps / bpm, lags, ac)

    candidates = np.arange(40.0, 240.0, 0.25)
    score = strength(candidates) + 0.5 * strength(candidates / 2)  # reward the two-beat repeat too
    score = score * np.exp(-0.5 * np.log2(candidates / prior) ** 2)  # one-octave-wide preference
    bpm = float(candidates[score.argmax()])
    # Refine on a longer lag: four beats apart the same error in frames is a quarter of the error in BPM.
    for beats in (4, 2):
        lag = beats * 60 * fps / bpm
        lo, hi = int(lag * 0.97), int(lag * 1.03) + 1
        if hi < len(ac) and hi > lo:
            bpm = beats * 60 * fps / (lo + int(ac[lo:hi].argmax()))
            break
    return round(bpm, 1)


KEY_FFT = 8192  # long frames: at 2048 the bins near 200 Hz are wider than a semitone


def key(y, sr):
    """(root 0-11, "Major" or "Minor", confidence) by matching the pitch-class weights to key profiles."""
    frames = np.lib.stride_tricks.sliding_window_view(y, KEY_FFT)[:: KEY_FFT // 2] * np.hanning(KEY_FFT)
    mag = np.abs(np.fft.rfft(frames, axis=1))
    freqs = np.fft.rfftfreq(KEY_FFT, 1 / sr)
    use = (freqs > 60) & (freqs < 2000)
    pitch_class = np.round(12 * np.log2(freqs[use] / 440) + 9).astype(int) % 12  # 0 = C
    chroma = np.bincount(pitch_class, mag[:, use].sum(axis=0), 12)
    best = max(
        (float(np.corrcoef(chroma, np.roll(profile, root))[0, 1]), root, name)
        for profile, name in ((MAJOR, "Major"), (MINOR, "Minor")) for root in range(12)
    )
    return best[1], best[2], round(best[0], 2)


def analyze(path, prior=110.0):
    """Tempo and key of a recording."""
    y, sr = load(path)
    mag = _spectrum(y)
    bpm = tempo(_flux(mag), sr / HOP, prior)
    root, scale, confidence = key(y, sr)
    return {
        "bpm": bpm, "bpm_half": round(bpm / 2, 1), "bpm_double": round(bpm * 2, 1),
        "key_root": NOTE_NAMES[root], "key_root_note": root, "key_scale": scale, "key_confidence": confidence,
        "seconds": round(len(y) / sr, 2),
    }


def onsets(path):
    """[(seconds, strength 0..1)] for each hit in a tapped or beatboxed take."""
    y, sr = load(path)
    # Lead-in silence: a hit at the very start needs a quieter frame before it to register, and a hit shows up
    # in the flux as soon as it enters a frame, one frame length early, which the lead-in cancels out.
    flux = _flux(_spectrum(np.concatenate((np.zeros(N_FFT, dtype=y.dtype), y))))
    fps = sr / HOP
    gap = max(1, int(0.08 * fps))  # two hits closer than 80 ms count as one
    threshold = flux.mean() + 1.5 * flux.std()
    hits = []
    for i in range(len(flux)):
        if flux[i] >= threshold and flux[i] == flux[max(0, i - gap): i + gap + 1].max():
            if not hits or i - hits[-1][0] >= gap:
                hits.append((i, float(flux[i])))
    typical = float(np.median([s for _, s in hits])) if hits else 1.0  # median: one huge hit must not shrink the rest
    return [((i + 1) * HOP / sr, min(1.0, s / (1.5 * typical))) for i, s in hits]


def melody(path):
    """[(start seconds, duration seconds, MIDI pitch)] for a single-note line (hummed, sung, one string).
    YIN pitch tracking per frame, then runs of the same note merged. Chords are not handled."""
    y, sr = load(path)
    hop, lo, hi = 512, int(sr / 1000), int(sr / 70)  # search 70..1000 Hz
    frames = np.lib.stride_tricks.sliding_window_view(y, N_FFT)[::hop]
    loud = np.sqrt((frames ** 2).mean(axis=1))
    gate = max(0.01, 0.1 * float(loud.max()))
    pitches = []
    for frame, level in zip(frames, loud):
        if level < gate:
            pitches.append(None)
            continue
        spec = np.fft.rfft(frame, 2 * N_FFT)
        ac = np.fft.irfft(spec * np.conj(spec))[:hi + 1]
        energy = np.cumsum(frame ** 2)
        lags = np.arange(hi + 1)
        diff = energy[N_FFT - 1 - lags] + (energy[-1] - np.concatenate(([0.0], energy))[lags]) - 2 * ac  # YIN difference
        norm = diff[1:] * np.arange(1, hi + 1) / np.maximum(np.cumsum(diff[1:]), 1e-9)  # cumulative mean normalised
        window = norm[lo - 1:]
        below = np.nonzero(window < 0.15)[0]
        if len(below) == 0:
            pitches.append(None)
            continue
        i = below[0]
        while i + 1 < len(window) and window[i + 1] < window[i]:  # walk down to the dip's bottom
            i += 1
        pitches.append(int(round(69 + 12 * np.log2(sr / (i + lo) / 440))))
    notes, start = [], 0
    for i in range(1, len(pitches) + 1):
        if i == len(pitches) or pitches[i] != pitches[start]:
            seconds = (i - start) * hop / sr
            if pitches[start] is not None and seconds >= 0.08 and 0 <= pitches[start] <= 127:
                notes.append((start * hop / sr, seconds, pitches[start]))
            start = i
    return notes


def to_grid(events, bpm, offset_beats=0.0, grid=0.25):
    """Seconds -> beats at bpm, minus offset_beats, snapped to grid. Drops anything before beat 0."""
    out = []
    for event in events:
        beat = round((event[0] * bpm / 60 - offset_beats) / grid) * grid
        if beat >= 0:
            out.append((beat,) + tuple(event[1:]))
    return out
