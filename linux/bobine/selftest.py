"""Contrôles sans réseau ni carte son, puis (à part) sur le vrai réseau."""
import json
import os
import subprocess
import tempfile
import threading
import time
from datetime import datetime
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import numpy as np

from . import directory, shelf
from .directory import Station
from .lcd import MASKS, Roll, clean
from .output import Output
from .radio import IcySplitter, RadioStream
from .tape import SR, Recorder, Tape, WavReader


def run():
    bad = 0
    def check(s, ok):
        nonlocal bad
        print("✓" if ok else "✗", s); bad += not ok
    with tempfile.TemporaryDirectory(prefix="bobine-") as tmp:
        d = os.path.join(tmp, "bandes")
        # Une rampe unique : chaque échantillon dit sa place, donc un trou ou un doublon se voit.
        period, tape = 1 << 20, Tape(); out = Output(tape); written = 0
        def value(a, n): return (np.arange(a, a + n) % period / period).astype(np.float32)
        def feed(s):
            nonlocal written
            for _ in range(int(s * 10)): v = value(written, 4800); tape.write(np.stack([v, -v])); written += 4800
        def listen(s):
            x = None
            for _ in range(int(s * SR) // 512):
                if tape.ahead < 3: feed(2)
                x = out.step()
            return x
        def samples(p): f = WavReader(p); x = f.read(f.frames); f.close(); return x[0]
        def seamless(s, a): return len(s) > 0 and bool(np.all(np.abs(s - value(a, len(s))) < 2e-6))

        out.volume = 1; feed(3); listen(20); check("mémoire de 20 s après 20 s", abs(tape.heard - 20) < 0.1)
        listen(290); check("la mémoire s'arrête à 2 minutes", tape.heard == 120)
        a, p0 = os.path.join(d, "a.wav"), tape.position; rec = Recorder(tape, 120, a)
        for _ in range(15): listen(1); time.sleep(0.05)
        out.muted = True; x = listen(3); check("son coupé : la sortie est muette", np.abs(x).max() < 1e-3)
        p1, ok, s = tape.position, rec.stop(), samples(a)
        check(f"le fichier part 2 minutes avant l'appui ({len(s) / SR} s)", ok and len(s) == p1 - p0 + 120 * SR)
        check("aucun trou, aucun doublon, même son coupé", seamless(s, p0 - 120 * SR))
        b, q = os.path.join(d, "b.wav"), tape.position; Recorder(tape, 12, b).stop(); check("le repère à 12 s donne 12 s", seamless(samples(b), q - 12 * SR) and len(samples(b)) == 12 * SR)
        me = object(); tape.retune(me); tape.write(np.ones((2, 4800), np.float32)); check("un ancien flux ne salit pas la bande", tape.ahead == 0); tape.retune()
        listen(0.02); check("changer de station garde la bande", tape.heard == 120 and len(tape.trace()[1]) == 1)
        check("bande vide : rien de gardé", not Recorder(Tape(), 120, os.path.join(d, "c.wav")).stop())

        # Une bande gardée : lue, rejouée au même échantillon, exportée.
        kept = shelf.reels(d, b); check("l'étagère liste les bandes, sauf celle en cours et les vides", len(kept) == 1 and abs(kept[0].seconds - len(s) / SR) < 0.001)
        one = kept[0]; pl = shelf.Player(one); got = np.concatenate([pl.read(512)[0] for _ in range(100)]); pl.seek(60); y = pl.read(512)[0]
        check("relecture exacte, et saut à 1:00 exact", np.array_equal(got, s[:51200]) and np.array_equal(y, s[60 * SR:60 * SR + 512]) and abs(pl.position - 60.0107) < 0.001)
        before, out.muted, out.player = tape.position, False, pl; listen(1); check("pendant la lecture, la radio remplit toujours la mémoire", tape.position - before == SR // 512 * 512)
        ended = []; pl.ended = lambda: ended.append(1); pl.seek(one.seconds - 0.02); listen(0.5); check("la fin de la bande est annoncée, une fois", ended == [1]); out.player = None
        w2, m4 = os.path.join(tmp, "copie.wav"), os.path.join(tmp, "copie.m4a"); shelf.export(a, w2, "wav"); shelf.export(a, m4, "m4a")
        with open(a, "rb") as f, open(w2, "rb") as g: check("export WAV identique", f.read() == g.read())
        r = subprocess.run(["ffmpeg", "-loglevel", "quiet", "-i", m4, "-ac", "1", "-ar", "48000", "-f", "f32le", "pipe:1"], capture_output=True).stdout
        check(f"export M4A complet ({len(r) / 4 / SR:.2f} s)", abs(len(r) / 4 / SR - one.seconds) < 0.1); check("rien ne traîne après l'export", sorted(os.listdir(tmp)) == ["bandes", "copie.m4a", "copie.wav"])
        w = shelf.wave_of(a); check("onde lue", len(w) == shelf.BINS and w.max() > 0.5)
        odd = os.path.join(tmp, "x.wav"); subprocess.run(["ffmpeg", "-loglevel", "quiet", "-f", "lavfi", "-i", "sine=duration=2:sample_rate=44100", odd])
        pl = shelf.Player(shelf.Reel(odd, "", "", datetime.now(), 2, 0)); check("un WAV mono à 44,1 kHz se lit aussi", abs(pl._f.seconds - 2) < 0.01 and np.abs(pl.read(4800)).max() > 0.05)

        # Une station locale : titres mêlés au son, vieux serveur « ICY », redirection.
        mp3 = subprocess.run(["ffmpeg", "-loglevel", "quiet", "-f", "lavfi", "-i", "sine=440:duration=8", "-b:a", "128k", "-f", "mp3", "pipe:1"], capture_output=True).stdout
        class Radio(BaseHTTPRequestHandler):
            def log_message(self, *a): pass
            def do_GET(self):
                if self.path == "/": self.send_response(302); self.send_header("Location", "/flux"); self.end_headers(); return
                if self.path == "/non": self.send_response(404); self.end_headers(); return
                if self.path == "/liste": self.wfile.write(b"HTTP/1.0 200 OK\r\nContent-Type: audio/x-mpegurl\r\n\r\n#EXTM3U\n/etc/passwd\n"); return
                self.wfile.write(b"ICY 200 OK\r\nContent-Type: audio/mpeg\r\nicy-metaint: 8000\r\n\r\n"); m = "StreamTitle='Élan - L'été';".encode(); m += bytes(-len(m) % 16)
                for i in range(0, len(mp3), 8000): c = mp3[i:i + 8000]; self.wfile.write(c + (bytes([len(m) // 16]) + m if i == 0 else b"\0") if len(c) == 8000 else c)
        srv = ThreadingHTTPServer(("127.0.0.1", 0), Radio); threading.Thread(target=srv.serve_forever, daemon=True).start()
        def tune(path, wait):
            t, said, titles = Tape(), [], []; st = RadioStream(f"http://127.0.0.1:{srv.server_port}{path}", t, lambda *x: said.append(x), titles.append); end = time.time() + wait; loud = 0
            while time.time() < end and not (said and said[-1][0] != "playing"): loud = max(loud, float(np.abs(t.pull(512)).max())); time.sleep(0.001)
            st.stop(); return said, titles, t.heard, loud
        said, titles, heard, loud = tune("/", 20)
        check(f"flux décodé en entier ({heard:.2f} s), fin annoncée", [x[0] for x in said] == ["playing", "ended"] and 7.8 < heard < 8.2 and loud > 0.05); check("titre lu dans le flux", titles == ["Élan - L'été"])
        check("station absente : la raison est dite", tune("/non", 5)[0] == [("failed", "la station répond 404")]); check("liste de lecture refusée", tune("/liste", 5)[0] == [("failed", "format non lisible (audio/x-mpegurl)")]); srv.shutdown()
        heardt = []; sp = IcySplitter(5, heardt.append); m = b"StreamTitle='x';"; raw = b"abcde\x01" + m + b"fghij\x00klm"; check("titres retirés même en miettes", b"".join(sp.split(raw[i:i + 1]) for i in range(len(raw))) == b"abcdefghijklm" and heardt == ["x"])

        spare = os.path.join(tmp, "s.json"); o = b'{"channels":[{"id":"a","title":"Un","lastPlaying":"x\x01\ty"}]}'
        check("titre SomaFM mal formé : la liste se lit quand même", [x.name for x in directory.latest(o, spare)] == ["SomaFM Un"])
        check("liste SomaFM illisible ou absente : la dernière bonne sert", all(len(directory.latest(x, spare) or []) == 1 for x in ("{cassé".encode(), None)) and directory.latest(None, None) is None)
    pz, pn = shelf.parse("2026-12-24 20h04m36 Ambient Pill - Gimu - Weather"), shelf.parse("mon morceau")
    check("nom relu : station, morceau, date", pz == (datetime(2026, 12, 24, 20, 4, 36), "Ambient Pill", "Gimu - Weather") and pn == (None, "mon morceau", ""))
    twins = [Station(n, n, "") for n in ("Groove (128k MP3)", "Groove (256k AAC)", "FIP (Paris)", "FIP (Lyon)")]
    check("une radio en plusieurs qualités compte une fois", [x.name for x in directory.merge(twins)] == ["Groove (128k MP3)", "FIP (Paris)", "FIP (Lyon)"] and twins[0].short == "Groove")
    sj = json.dumps({"channels": [{"id": "a1", "title": "Un", "listeners": "3"}, {"id": "b", "title": "SomaFM Live", "listeners": "20"}, {"id": "../x", "title": "Non"}]}).encode()
    check("liste SomaFM lue et triée", [x.name for x in directory.parse_soma(sj)] == ["SomaFM Live", "SomaFM Un"])
    check("accents retirés", clean("Élan — Où ça ?") == "ELAN - OU CA ?"); check("autres écritures transcrites", clean("Радио Маяк").strip() != "" and len(clean("Радио")) == 5)
    m = [MASKS[c] for c in "ABCDEFGHIJKLMNOPQRSTUVWXYZ012346789"]; check("toutes les lettres et chiffres sont distincts", len(set(m)) == len(m))
    r = Roll(); check("un texte court ne défile pas", r.window("FIP", 18, 0) == "FIP" and r.window("FIP", 18, 50) == "FIP")
    long = "UN TITRE BIEN TROP LONG"; x = [r.window(long, 10, 100 + t) for t in (0, Roll.PAUSE + 3.5 * Roll.PACE, Roll.PAUSE + 28.5 * Roll.PACE)]; check("un texte long défile et revient", x == ["UN TITRE B", "TITRE BIEN", "UN TITRE B"])
    check("nom à rallonge raccourci", Station("", "IBIZA CHILLOUT LOUNGE - Ambient, Deep House, Balearic", "").short == "IBIZA CHILLOUT LOUNGE" and Station("", "FIP - Jazz", "").short == "FIP - Jazz")
    n = shelf.file_name("Radio 1/2: test", "AC/DC\nTitre", datetime(1970, 1, 1)); check(f"nom de fichier sûr : {n}", not set("/:\n") & set(n) and n.endswith(".wav"))
    check("un titre en japonais tient dans un nom de fichier Linux", len(shelf.file_name("雨" * 80, "声" * 80, datetime.now()).encode()) <= 255)
    print("Tout est bon." if not bad else f"{bad} échec(s)."); return int(bad > 0)


def network():
    """Chaque genre sur le vrai annuaire, puis quelques stations écoutées pour de bon."""
    bad = 0
    for name, q in directory.GENRES:
        if not q: continue
        l = directory.genre(q) or []; print("✓" if l else "✗", name, len(l)); bad += not l
        if name not in ("SomaFM", "Dark ambient", "Industrial", "Gothic"): continue
        for s in l[:8]:
            t, why = Tape(), []; st = RadioStream(s.url, t, lambda a, b, why=why: why.append(b) if a == "failed" else None, lambda _: None); end = time.time() + 12
            while t.heard < 0.5 and time.time() < end and not why: t.pull(512); time.sleep(0.005)
            st.stop(); print("   ", "♪" if t.heard >= 0.5 else "— " + (why or ["trop long"])[0], s.short)
    return int(bad > 0)
