"""La bande : une boucle qui garde les 2 dernières minutes entendues, et l'enregistreur qui la suit."""
import os
import struct
import threading
import wave

import numpy as np

SR = 48000


class Tape:
    MEMORY, STEP, CAP = 120.0, 1024, 1 << 23                # ≈ 175 s

    def __init__(self):
        self._d = np.zeros((2, self.CAP), np.float32)
        self._w = self._rd = self._fade = 0
        self._running, self._owner = False, None
        self._last = np.zeros((2, 1), np.float32)
        self._peaks, self._cuts = np.zeros(8192, np.float32), []
        self._lock = threading.Lock()

    @property
    def ahead(self):
        with self._lock: return (self._w - self._rd) / SR

    @property
    def running(self): return self._running

    @property
    def position(self):
        """Position de lecture, en échantillons depuis le lancement."""
        return self._rd

    @property
    def heard(self): return min(self.MEMORY, self._rd / SR)

    def retune(self, owner=None):
        """Nouvelle station : ce qui n'a pas été entendu est jeté, le reste demeure sur la bande.
        Seul `owner` peut écrire ensuite : un ancien flux qui traîne ne salit pas la bande."""
        with self._lock:
            self._w, self._running, self._owner = self._rd, False, owner
            if self._rd > 0 and (not self._cuts or self._cuts[-1] != self._rd): self._cuts.append(self._rd)
            self._cuts = [c for c in self._cuts if self._rd - c <= self.MEMORY * SR]

    def _spans(self, at, n):
        """Les morceaux de la boucle qui couvrent n échantillons : (dans la boucle, dans le bloc)."""
        k = at & (self.CAP - 1); m = min(n, self.CAP - k)
        yield slice(k, k + m), slice(0, m)
        if m < n: yield slice(0, n - m), slice(m, n)

    def write(self, x, owner=None):
        n = x.shape[1]
        with self._lock:
            if owner is not self._owner or self._w - self._rd + n >= self.CAP - int((self.MEMORY + 5) * SR): return
            for ring, part in self._spans(self._w, n): self._d[:, ring] = x[:, part]
            self._w += n

    def pull(self, n):
        """Lit la suite. Sans son prêt, la dernière valeur s'éteint en douceur : pas de claquement."""
        with self._lock:
            have, at = self._w - self._rd, self._rd
            if not self._running and have > int(1.2 * SR): self._running, self._fade = True, 0
            if not self._running or have < n:
                self._running = False
                out = (self._last * 0.99 ** np.arange(1, n + 1)).astype(np.float32); self._last = out[:, -1:].copy()
                return out
            out = np.empty((2, n), np.float32)
            for ring, part in self._spans(at, n): out[:, part] = self._d[:, ring]
            if self._fade < 480:
                m = min(n, 480 - self._fade)
                out[:, :m] *= np.arange(self._fade, self._fade + m, dtype=np.float32) / 480; self._fade += m
                for ring, part in self._spans(at, n): self._d[:, ring] = out[:, part]
            i = 0
            while i < n:                                     # les crêtes, une case tous les 1024 échantillons
                into = (at + i) % self.STEP; m = min(n - i, self.STEP - into); s = ((at + i) // self.STEP) & 8191
                p = float(np.abs(out[:, i:i + m]).max()); self._peaks[s] = p if into == 0 else max(p, self._peaks[s]); i += m
            self._last = out[:, -1:].copy(); self._rd += n
            return out

    def copy(self, start, end, most):
        """Recopie ce qui a été entendu, par petits bouts pour ne pas retenir le son."""
        with self._lock:
            n = min(most, min(end, self._rd) - start)
            if n <= 0: return None
            out = np.empty((2, n), np.float32)
            for ring, part in self._spans(start, n): out[:, part] = self._d[:, ring]
            return out

    def trace(self):
        """Les crêtes, la plus récente en dernier, les changements de station en secondes avant maintenant, et les secondes tournées."""
        with self._lock:
            n, e = int(self.MEMORY * SR) // self.STEP, self._rd // self.STEP
            k = np.arange(e - n, e); p = np.where(k < 0, 0, self._peaks[k & 8191])
            cuts = [(self._rd - c) / SR for c in self._cuts]
            return p, [c for c in cuts if c < self.MEMORY], self._rd / SR


def to_pcm24(x):
    v = np.clip(np.rint(x.T.astype(np.float64) * 8388608), -8388608, 8388607).astype("<i4")
    return v.reshape(-1, 1).view(np.uint8)[:, :3].tobytes()


class WavFile:
    """Écrit un WAV 24 bits. L'en-tête suit chaque écriture : un arrêt brutal laisse un fichier lisible."""
    def __init__(self, path):
        os.makedirs(os.path.dirname(path), exist_ok=True)
        self._f = wave.open(path, "wb"); self._f.setnchannels(2); self._f.setsampwidth(3); self._f.setframerate(SR)

    def write(self, x): self._f.writeframes(to_pcm24(x))
    def close(self): self._f.close()


class WavReader:
    """Lit un WAV entier ou flottant, à n'importe quelle place."""
    def __init__(self, path):
        self._f = open(path, "rb")
        try: self._head()
        except BaseException: self._f.close(); raise

    def _head(self):
        f = self._f; size = os.fstat(f.fileno()).st_size; h = f.read(12); fmt = data = None
        if h[:4] != b"RIFF" or h[8:12] != b"WAVE": raise ValueError("ce n'est pas un WAV")
        while data is None:
            c = f.read(8)
            if len(c) < 8: raise ValueError("WAV incomplet")
            n = struct.unpack("<I", c[4:])[0]
            if c[:4] == b"fmt ": fmt = f.read(n + (n & 1))
            elif c[:4] == b"data": data = (f.tell(), min(n, size - f.tell()))
            else: f.seek(n + (n & 1), 1)
        if fmt is None or len(fmt) < 16: raise ValueError("WAV sans format")
        kind, self.channels, self.rate, _, _, self._bits = struct.unpack("<HHIIHH", fmt[:16])
        if kind == 0xFFFE and len(fmt) >= 26: kind = struct.unpack("<H", fmt[24:26])[0]
        if (kind, self._bits) not in ((1, 16), (1, 24), (1, 32), (3, 32)) or not self.channels or not self.rate: raise ValueError("WAV non lisible")
        self._float = kind == 3; self._at = data[0]; self._frame = self.channels * self._bits // 8
        self.frames, self.position = data[1] // self._frame, 0; self.seconds = self.frames / self.rate

    def seek(self, p): self.position = max(0, min(self.frames, int(p)))

    def read(self, n):
        n = max(0, min(n, self.frames - self.position))
        self._f.seek(self._at + self.position * self._frame); raw = self._f.read(n * self._frame)
        n = len(raw) // self._frame; raw = raw[:n * self._frame]; self.position += n
        if self._float: v = np.frombuffer(raw, "<f4")
        elif self._bits == 16: v = np.frombuffer(raw, "<i2") / np.float32(32768)
        elif self._bits == 32: v = (np.frombuffer(raw, "<i4") / 2147483648.0).astype(np.float32)
        else:
            b = np.zeros((n * self.channels, 4), np.uint8); b[:, 1:] = np.frombuffer(raw, np.uint8).reshape(-1, 3)
            v = (b.reshape(-1).view("<i4") >> 8) / np.float32(8388608)
        v = v.reshape(n, self.channels).T
        return np.ascontiguousarray(v[:2] if self.channels > 1 else np.repeat(v, 2, axis=0), np.float32)

    def close(self): self._f.close()


class Recorder:
    """L'enregistreur part d'un point déjà passé de la bande, puis suit la lecture sans trou."""
    def __init__(self, tape, back, path):
        now = tape.position
        self._tape, self.path = tape, path
        self.start = self._at = max(0, now - int(min(back, Tape.MEMORY) * SR))
        self._file, self.failed, self._end = WavFile(path), False, threading.Event()
        self._thread = threading.Thread(target=self._run, name="bobine.disque", daemon=True); self._thread.start()

    @property
    def seconds(self): return (self._tape.position - self.start) / SR

    def _drain(self, end):
        try:
            while not self.failed:
                x = self._tape.copy(self._at, end, 12000)
                if x is None: return
                self._file.write(x); self._at += x.shape[1]
        except OSError: self.failed = True

    def _run(self):
        while True:
            self._drain(1 << 62)
            if self._end.wait(0.2): return

    def stop(self):
        """Rend vrai si tout est bien sur le disque."""
        end = self._tape.position
        self._end.set(); self._thread.join(); self._drain(end)
        try: self._file.close()
        except OSError: self.failed = True
        return not self.failed and self._at > self.start
