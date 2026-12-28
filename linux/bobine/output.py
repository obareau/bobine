"""La sortie son : PulseAudio, ou PipeWire par sa porte PulseAudio."""
import ctypes
import json
import os
import subprocess
import threading
import time

import numpy as np

from .tape import SR

_C = dict(os.environ, LC_ALL="C.UTF-8")


class _Spec(ctypes.Structure):
    _fields_ = [("format", ctypes.c_int), ("rate", ctypes.c_uint32), ("channels", ctypes.c_uint8)]


class _Attr(ctypes.Structure):
    _fields_ = [(n, ctypes.c_uint32) for n in ("maxlength", "tlength", "prebuf", "minreq", "fragsize")]


class Pulse:
    """Un flux de lecture stéréo ; `write` attend que la carte ait de la place."""
    _lib = None

    def __init__(self, sink):
        if Pulse._lib is None:
            l = ctypes.CDLL("libpulse-simple.so.0"); l.pa_simple_new.restype = ctypes.c_void_p
            l.pa_simple_new.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_char_p, ctypes.POINTER(_Spec), ctypes.c_void_p, ctypes.POINTER(_Attr), ctypes.POINTER(ctypes.c_int)]
            l.pa_simple_write.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_size_t, ctypes.POINTER(ctypes.c_int)]; l.pa_simple_free.argtypes = [ctypes.c_void_p]; l.pa_simple_free.restype = None
            Pulse._lib = l
        e, no = ctypes.c_int(0), 0xFFFFFFFF
        self._s = self._lib.pa_simple_new(None, b"Bobine", 1, sink.encode() if sink else None, b"Radio", _Spec(5, SR, 2), None, _Attr(no, int(SR * 0.12) * 8, no, no, no), e)
        if not self._s: raise OSError(f"PulseAudio, erreur {e.value}")

    def write(self, data):
        e = ctypes.c_int(0)
        if self._lib.pa_simple_write(self._s, data, len(data), e) < 0: raise OSError(f"PulseAudio, erreur {e.value}")

    def close(self): self._lib.pa_simple_free(self._s); self._s = None


class Output:
    """Lit la bande un peu en avance sur son propre fil, puis applique volume et coupure.
    La bande et les aiguilles ignorent la coupure : rien ne se perd pendant le silence."""
    BLOCK = 512
    _DECAY = 0.998 ** np.arange(1, BLOCK + 1)

    def __init__(self, tape):
        self._tape = tape
        self.volume, self.muted, self.peaks = 0.8, False, (0.0, 0.0)
        self.player = None                                   # une bande gardée, ou la radio si rien
        self._active, self._gain, self._sink, self._alive = None, 0.0, None, True
        self.working = None                                  # None tant qu'on n'a pas essayé
        self.report = lambda ok: None

    def start(self, silent=False):
        self._silent = silent
        self._thread = threading.Thread(target=self._run, name="bobine.moteur", daemon=True); self._thread.start()

    def use(self, sink):
        """Branche la machine sur une carte son ; None suit la sortie choisie dans Ubuntu."""
        self._sink = sink

    def _tell(self, ok):
        if ok != self.working: self.working = ok; self.report(ok)

    def _run(self):
        pulse = sink = None; retry = 0.0; clock = time.monotonic()
        while self._alive:
            if pulse and sink != self._sink: pulse.close(); pulse = None; retry = 0.0
            if not pulse and not self._silent and time.monotonic() >= retry:
                try: sink = self._sink; pulse = Pulse(sink); self._tell(True)
                except OSError: retry = time.monotonic() + 1.5; self._tell(False)
                clock = time.monotonic()
            x = self.step()
            if pulse:
                try: pulse.write(x.T.tobytes()); continue
                except OSError: pulse.close(); pulse = None; retry = time.monotonic() + 0.5; clock = time.monotonic()
            # Sans carte son, la bande tourne quand même, à la bonne vitesse.
            clock += self.BLOCK / SR; wait = clock - time.monotonic()
            if wait > 0: time.sleep(wait)
            elif wait < -1: clock = time.monotonic()
        if pulse: pulse.close()

    def step(self):
        """Un bloc, comme il part vers la carte son."""
        x = self._tape.pull(self.BLOCK)
        # Un changement de source passe par un court silence : pas de claquement.
        want = self.player
        if want is not self._active and self._gain < 0.001: self._active = want
        if self._active: x = self._active.read(self.BLOCK)
        goal = 0.0 if self.muted or want is not self._active else self.volume * self.volume
        a, b = np.abs(x).max(axis=1); self.peaks = max(float(a), self.peaks[0] * 0.955), max(float(b), self.peaks[1] * 0.955)
        g = goal + (self._gain - goal) * self._DECAY; self._gain = float(g[-1])
        return (x * g).astype(np.float32)

    def stop(self):
        self._alive = False
        if hasattr(self, "_thread"): self._thread.join(1)


def names(sinks):
    """Le nom de chaque sortie. Quand une même carte en a plusieurs, seul ce qui les distingue sert : « Speaker », « HDMI 1 »."""
    cards = [s.get("properties", {}).get("device.description") for s in sinks]
    def name(s, card): p = s.get("properties", {}); return (p.get("node.nick") or p.get("device.profile.description")) if card and cards.count(card) > 1 else None
    return [(s["name"], name(s, k) or s.get("description") or s["name"]) for s, k in zip(sinks, cards)]


def devices():
    """Les sorties : [(identifiant, nom)], et l'identifiant de celle choisie dans le système."""
    def ask(*a): return subprocess.run(["pactl", *a], env=_C, capture_output=True, timeout=5, check=True).stdout.decode("utf-8", "replace")
    try:
        l = names(json.loads(ask("-f", "json", "list", "sinks")))
        return l, next((r.split(": ", 1)[1] for r in ask("info").splitlines() if r.startswith("Default Sink: ")), None)
    except (OSError, ValueError, KeyError, subprocess.SubprocessError): return [], None


def watch(change):
    """Prévient quand on branche, débranche, ou change la sortie."""
    def run():
        while True:
            try:
                with subprocess.Popen(["pactl", "subscribe"], env=_C, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True) as p:
                    for r in p.stdout:
                        if "on server" in r or (" on sink #" in r and "'change'" not in r): change()
            except OSError: return
            time.sleep(3); change()
    threading.Thread(target=run, name="bobine.cartes", daemon=True).start()
