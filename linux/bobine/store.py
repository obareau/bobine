"""L'état de la machine et tout ce qu'elle sait faire, sans rien dessiner. Tout se passe sur le fil principal."""
import json
import os
import threading
from datetime import datetime

from gi.repository import Gio, GLib

from . import directory, output, shelf
from .directory import COUNTRIES, GENRES, PAGE, Station
from .draw import spot
from .radio import RadioStream
from .tape import Recorder, Tape


def main(f, *a): GLib.idle_add(lambda: (f(*a), False)[1])


def away(work, then=None):
    """Un travail long sur un autre fil, puis la suite sur le fil principal."""
    def run():
        r = work()
        if then: main(then, r)
    threading.Thread(target=run, daemon=True).start()


class Store:
    def __init__(self, changed):
        demo = os.environ.get("BOBINE_SUPPORT")
        self._data = demo or os.path.join(GLib.get_user_data_dir(), "bobine")
        music = GLib.get_user_special_dir(GLib.UserDirectory.DIRECTORY_MUSIC) or os.path.expanduser("~/Music")
        self.music = os.path.join(demo, "Musique") if demo else os.path.join(music, "Bobine")
        os.makedirs(self._data, exist_ok=True)
        self.changed, self.inhibit, self.ask_export = changed, lambda on: None, None
        self.tape = Tape(); self.output = output.Output(self.tape)
        self._stream, self._ticket, self._search, self._retries, self._listing, self._quitting = None, 0, 0, 0, 0, False
        p = self._load("reglages.json"); self._prefs = p if isinstance(p, dict) else {}
        def number(k, d, lo, hi): v = self._prefs.get(k, d); return min(hi, max(lo, v)) if isinstance(v, (int, float)) else d
        l = self._load("favoris.json"); self.stars = [s for s in map(Station.load, l if isinstance(l, list) else []) if s]
        self.station = Station.load(self._load("station.json"))
        self.volume, self.back = number("volume", 0.8, 0, 1), number("recul", Tape.MEMORY, 5, Tape.MEMORY)
        kept = self._prefs.get("genre", "Ambient"); self.genre = next((i for i, g in enumerate(GENRES) if g[0] == kept), 0)
        self.country = int(number("pays", 0, 0, len(COUNTRIES) - 1)); self.shelf_open = bool(self._prefs.get("etagere"))
        self.wanted = str(self._prefs.get("sortie") or "")
        self.stations, self.current, self._pool, self.page, self.words, self.starry, self.note = [], None, [], 0, "", False, "recherche…"
        self.on = self.on_air = self.muted = self._was_muted = False
        self.recorder = self.playing = self.fresh = None
        self.reels, self.waves = [], {}
        self.air = self.song = self.message = ""; self._message = 0
        self.needle = self.needle_goal = 0.5
        self.devices, self.standard, self.sound = [], None, True

    def start(self):
        self.output.volume = self.volume; self.output.report = lambda ok: main(self._sound, ok)
        self.output.start(silent="BOBINE_MUTE" in os.environ)
        self._plug(); output.watch(lambda: main(self._plug))
        GLib.timeout_add_seconds(5, self._watch_recording); self.refresh(); self.find()

    # ── garder les réglages ──

    def _load(self, n):
        try:
            with open(os.path.join(self._data, n), encoding="utf-8") as f: return json.load(f)
        except (OSError, ValueError): return None

    def _save(self, v, n):
        p = os.path.join(self._data, n)
        try:
            with open(p + ".tmp", "w", encoding="utf-8") as f: json.dump(v, f, ensure_ascii=False)
            os.replace(p + ".tmp", p)
        except OSError: pass

    def _pref(self, k, v):
        if self._prefs.get(k) == v: return
        self._prefs[k] = v
        if not getattr(self, "_saving", None): self._saving = GLib.timeout_add(400, self._flush)

    def _flush(self): self._saving = None; self._save(self._prefs, "reglages.json"); return False

    def say(self, s):
        """Un mot passe sur l'afficheur, à la place du morceau."""
        self.message = s; self._message += 1; k = self._message
        def clear():
            if k == self._message: self.message = ""
            return False
        GLib.timeout_add_seconds(9, clear); self.changed()

    @property
    def lines(self):
        """Les deux lignes de l'afficheur."""
        if self.playing: r = self.playing.reel; return r.station, self.message or r.song or "lecture"
        s = self.station
        if not s: return "BOBINE", self.message or "choisis une station sur le cadran"
        return s.short, self.message or ("à l'arrêt" if not self.on else self.air if not self.on_air else self.song or s.place or "à l'antenne")

    # ── sortie ──

    @property
    def device(self):
        """Le nom de la carte son en service, ou rien."""
        if not self.sound: return None
        names = dict(self.devices); return names.get(self.wanted) or names.get(self.standard)

    def choose_output(self, name): self.wanted = name; self._pref("sortie", name); self._plug()

    def _plug(self): away(output.devices, self._plugged)

    def _plugged(self, r):
        self.devices, self.standard = r; self.output.use(self.wanted if self.wanted in dict(self.devices) else None); self.changed()

    def _sound(self, ok):
        self.sound = ok
        if not ok: self.say("aucune sortie audio")
        self.changed()

    def set_volume(self, v): self.volume = self.output.volume = min(1.0, max(0.0, v)); self._pref("volume", self.volume)
    def set_back(self, s): self.back = s; self._pref("recul", s)
    def _mute(self, on): self.muted = self.output.muted = on; self.changed()

    # ── radio ──

    def choose_genre(self, k): self.genre, self.words = k, ""; self._pref("genre", GENRES[k][0]); self.find()
    def choose_country(self, k): self.country = k; self._pref("pays", k); self.find()

    def find(self):
        self._search += 1; k, w = self._search, self.words.strip(); q, land = GENRES[self.genre][1], COUNTRIES[self.country][1]
        self.starry, self.note = False, "recherche des stations…"; self._show([])
        def then(l):
            if k != self._search: return
            self.note = "annuaire injoignable · vérifie la connexion" if l is None else "aucune station pour ce choix"; self._show(l or [])
        spare = os.path.join(self._data, "somafm.json")
        away(lambda: directory.genre(q, land, spare) if q and not w else directory.radios("", land, w), then)

    @property
    def pages(self): return max(1, -(-len(self._pool) // PAGE))

    def _here(self, l): return next((i for i, s in enumerate(l) if self.station and s.id == self.station.id), None)

    def _show(self, l):
        """Une longue liste se range en pages de 24 ; on ouvre celle de la station écoutée."""
        self._pool = l; self.turn((self._here(l) or 0) // PAGE)

    def turn(self, p):
        self.page = p % self.pages; self.stations = self._pool[self.page * PAGE:][:PAGE]; self.current = self._here(self.stations)
        if self.current is not None: self.needle_goal = spot(self.current, len(self.stations))
        self.changed()

    def show_stars(self): self._search += 1; self.starry, self.note = True, "aucun favori · ☆ garde la station écoutée"; self._show(list(self.stars))

    @property
    def starred(self): return self._here(self.stars) is not None

    def star(self):
        if not self.station: return
        if self.starred: self.stars = [s for s in self.stars if s.id != self.station.id]
        else: self.stars.insert(0, self.station)
        self._save([s.dump() for s in self.stars], "favoris.json")
        if self.starry: self.show_stars()
        self.changed()

    def tune(self, i):
        if not 0 <= i < len(self.stations): return
        self.stop_reel(); self.current, self.needle_goal, self.station = i, spot(i, len(self.stations)), self.stations[i]
        self._save(self.station.dump(), "station.json"); self.song, self._retries = "", 0; self.play()

    def play(self):
        if not self.station: self.tune(0); return
        self._ticket += 1; k = self._ticket
        if self._stream: self._stream.stop()
        self.on, self.on_air, self.air = True, False, "accord…"
        def report(state, why):
            if k != self._ticket: return
            if state == "playing": self.on_air, self._retries = True, 0; self.changed()
            else: self._again(why or "la station a coupé")
        def title(t):
            if k == self._ticket: self.song = t; self.changed()
        self._stream = RadioStream(self.station.url, self.tape, lambda *a: main(report, *a), lambda t: main(title, t)); self.changed()

    def _again(self, why):
        """Une radio qui lâche est rappelée quelques fois, de plus en plus tard."""
        self.on_air, self.air = False, why; self._retries += 1; k = self._ticket
        if self._retries > 5: self.hush(); self.say(why); return
        def later():
            if k == self._ticket: self.play()
            return False
        GLib.timeout_add_seconds(self._retries * 2, later); self.changed()

    def hush(self):
        """Arrête la radio ; la bande garde ses 2 minutes."""
        self._ticket += 1
        if self._stream: self._stream.stop(); self._stream = None
        self.tape.retune(); self.on = self.on_air = False; self.song = ""
        if self.recorder: self.record()
        self.changed()

    def move(self, d):
        if not self.stations: return
        i = (self.current if self.current is not None else -1 if d > 0 else len(self.stations)) + d
        if 0 <= i < len(self.stations): self.tune(i)
        else: self.turn(self.page + d); self.tune(0 if d > 0 else len(self.stations) - 1)

    def big(self):
        """La grosse touche : lance la radio, puis coupe et rend le son."""
        if self.on or self.playing: self._mute(not self.muted)
        else: self._mute(False); self._retries = 0; self.play()

    # ── enregistrer ──

    def record(self):
        if self.recorder:
            r, self.recorder = self.recorder, None; s, ok = int(r.seconds), r.stop(); self.fresh = r.path; self.inhibit(False); self.refresh()
            if ok and not self._quitting: self.open_shelf(True)
            self.say(f"gardé {s // 60}:{s % 60:02d} sur l'étagère" if ok else "l'enregistrement n'est pas complet : disque plein ?"); return
        if self.tape.heard <= 0.5: self.say("rien sur la bande : lance une station"); return
        try: self.recorder = Recorder(self.tape, self.back, os.path.join(self.music, shelf.file_name(self.station.short if self.station else "radio", self.song, datetime.now())))
        except OSError as e: self.say(f"impossible d'enregistrer : {e.strerror or e}"); return
        self.inhibit(True); self.message = ""
        if not self.on: self.record()                        # radio arrêtée : on garde seulement la mémoire
        self.changed()

    def _watch_recording(self):
        """Un WAV ne dépasse pas 4 Go : au bout de 3 heures, on ferme le fichier et on continue dans un autre."""
        if self.recorder and self.recorder.seconds > 3 * 3600: keep = self.back; self.record(); self.back = 5; self.record(); self.back = keep
        return True

    # ── étagère ──

    def open_shelf(self, on):
        self.shelf_open = on; self._pref("etagere", on)
        if on: self.refresh()
        self.changed()

    def refresh(self):
        self._listing += 1; k, busy, known = self._listing, self.recorder.path if self.recorder else None, set(self.waves)
        def listed(l):
            if k == self._listing and l != self.reels: self.reels = l; self.changed()
        def waved(p, w): self.waves[p] = w; self.changed()
        def work():
            l = shelf.reels(self.music, busy); main(listed, l)
            for r in l:
                if r.path not in known: main(waved, r.path, shelf.wave_of(r.path))
        away(work)

    def play_reel(self, r):
        if self.playing and self.playing.reel.path == r.path: self.stop_reel(); return
        try: p = shelf.Player(r)
        except (OSError, ValueError): self.say("cette bande ne se lit pas"); self.refresh(); return
        p.ended = lambda: main(lambda: self.stop_reel() if self.playing is p else None)
        if not self.playing: self._was_muted = self.muted
        self.playing = self.output.player = p; self.message = ""; self._mute(False)

    def stop_reel(self):
        """Rend la main à la radio, dans l'état où elle était."""
        if not self.playing: return
        self.playing = self.output.player = None; self._mute(self.on and (self._was_muted or self.muted))

    def trash(self, r):
        if self.playing and self.playing.reel.path == r.path: self.stop_reel()
        try: Gio.File.new_for_path(r.path).trash(None)
        except GLib.Error as e: self.say(f"impossible d'effacer : {e.message}"); self.refresh(); return
        self.reels = [x for x in self.reels if x.path != r.path]; self.waves.pop(r.path, None); self.say("mis à la corbeille")

    def export(self, r, kind):
        folder = self._prefs.get("dossierExport") or GLib.get_user_special_dir(GLib.UserDirectory.DIRECTORY_DESKTOP) or os.path.expanduser("~")
        to = self.ask_export(kind, folder, os.path.splitext(os.path.basename(r.path))[0] + "." + kind)
        if not to: return
        if os.path.realpath(to) == os.path.realpath(r.path): self.say("choisis un autre endroit que l'étagère"); return
        self._pref("dossierExport", os.path.dirname(to)); self.say("export en cours")
        def work():
            try: shelf.export(r.path, to, kind); return f"exporté : {os.path.basename(to)}"
            except OSError as e: return f"export impossible : {e.strerror or e}"
        away(work, lambda m: (self.say(m), self.refresh()))

    def quit(self):
        self._quitting = True
        if self.recorder: self.record()
        if self._stream: self._stream.stop()
        self.output.stop(); self._flush()
