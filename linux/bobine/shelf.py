"""L'étagère : les enregistrements gardés. Tout se lit dans le nom du fichier et le fichier lui-même."""
import os
import re
import shutil
import subprocess
import tempfile
import threading
import uuid
from dataclasses import dataclass
from datetime import datetime

import numpy as np

from .tape import SR, WavReader

BINS = 370
STAMP = "%Y-%m-%d %Hh%Mm%S"


def file_name(station, song, when):
    def safe(s):
        s = re.sub(r"[/:\\\x00-\x1f\x7f-\x9f\u2028\u2029]", "-", s)[:60].strip()
        return s.encode()[:100].decode("utf-8", "ignore")   # un nom Linux tient en 255 octets, pas en 255 lettres
    return f"{when.strftime(STAMP)} {' - '.join(safe(s) for s in (station, song) if s)}.wav"


def parse(stem):
    """« 2026-12-24 20h04m36 Station - Morceau » ; un fichier renommé garde simplement son nom."""
    try:
        if len(stem) <= 20: raise ValueError
        when = datetime.strptime(stem[:19], STAMP)
    except ValueError: return None, stem, ""
    a, _, b = stem[20:].partition(" - ")
    return when, a, b


@dataclass(frozen=True)
class Reel:
    path: str
    station: str
    song: str
    date: datetime
    seconds: float
    bytes: int


def reels(folder, but=None):
    out = []
    try: names = os.listdir(folder)
    except OSError: return out
    for n in names:
        p = os.path.join(folder, n)
        if n.startswith(".") or not n.lower().endswith(".wav") or p == but: continue
        try: f = WavReader(p); f.close(); st = os.stat(p)
        except (OSError, ValueError): continue
        if not f.frames: continue
        when, a, b = parse(n[:-4])
        out.append(Reel(p, a, b, when or datetime.fromtimestamp(st.st_mtime), f.seconds, st.st_size))
    return sorted(out, key=lambda r: r.date, reverse=True)


def wave_of(path):
    """L'onde en petit. Un long fichier est survolé, pas lu en entier."""
    try: f = WavReader(path)
    except (OSError, ValueError): return np.zeros(0, np.float32)
    step = max(1, f.frames // BINS); out = np.zeros(BINS, np.float32)
    for k in range(BINS):
        f.seek(min(f.frames - 1, k * step)); x = f.read(min(step, 6000))
        if x.size: out[k] = np.abs(x[0]).max()
    f.close(); return out


def export(src, dst, kind):
    """Copie le fichier, ou le convertit en AAC. Rien n'apparaît sous le nom choisi avant d'être complet."""
    tmp = os.path.join(os.path.dirname(dst), f".{uuid.uuid4()}.{kind}")
    try:
        if kind == "wav": shutil.copyfile(src, tmp)
        else:
            r = subprocess.run(["ffmpeg", "-nostdin", "-hide_banner", "-loglevel", "error", "-i", "file:" + src, "-map", "0:a:0", "-c:a", "aac", "-b:a", "256k", "-movflags", "+faststart", "-f", "ipod", "file:" + tmp], capture_output=True)
            if r.returncode: raise OSError((r.stderr.decode("utf-8", "replace").strip().splitlines() or ["ffmpeg a échoué"])[-1])
        os.replace(tmp, dst)
    finally:
        if os.path.exists(tmp): os.remove(tmp)


class Player:
    """Une bande gardée, remise sur le magnéto."""
    def __init__(self, reel):
        self.reel, self.ended = reel, lambda: None
        self._lock, self._done = threading.Lock(), False
        f = WavReader(reel.path)
        if f.rate != SR:                                     # un WAV venu d'ailleurs : ramené à 48 kHz
            f.close()
            with tempfile.TemporaryDirectory(prefix="bobine-") as d:
                t = os.path.join(d, "a.wav")
                if subprocess.run(["ffmpeg", "-nostdin", "-loglevel", "quiet", "-i", "file:" + reel.path, "-ar", str(SR), "-c:a", "pcm_s24le", t]).returncode: raise OSError("conversion impossible")
                f = WavReader(t)                             # reste ouvert, donc lisible après l'effacement
        self._f = f

    @property
    def position(self): return self._f.position / SR

    def seek(self, s):
        with self._lock: self._f.seek(min(self._f.frames - 1, int(s * SR))); self._done = False

    def read(self, n):
        with self._lock:
            try: x = self._f.read(n)
            except (OSError, ValueError): x = np.zeros((2, 0), np.float32)
            if x.shape[1] == n: return x
            over, self._done = not self._done, True
        if over: self.ended()
        return np.pad(x, ((0, 0), (0, n - x.shape[1])))
