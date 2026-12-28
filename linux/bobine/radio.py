"""Écoute un flux, en retire les titres, et le fait décoder par ffmpeg vers la bande."""
import http.client
import re
import socket
import ssl
import subprocess
import threading
from urllib.parse import quote, urljoin, urlsplit

import numpy as np

AGENT = "radio-client/1.0"


class _Response(http.client.HTTPResponse):
    """Les vieux serveurs répondent « ICY 200 OK »."""
    def _read_status(self):
        line = self.fp.readline(65537).decode("iso-8859-1").strip()
        if not line: raise http.client.RemoteDisconnected("rien reçu")
        p = line.split(None, 2)
        try: return ("HTTP/1.0" if p[0] == "ICY" else p[0]), int(p[1]), p[2] if len(p) > 2 else ""
        except (IndexError, ValueError): raise http.client.BadStatusLine(line) from None


class IcySplitter:
    """Sépare le son des titres glissés dans le flux."""
    def __init__(self, every, title): self._every, self._title, self._to, self._left, self._meta = every, title, every, None, b""

    def split(self, d):
        if not self._every: return d
        sound, i = [], 0
        while i < len(d):
            if self._to:
                n = min(self._to, len(d) - i); sound.append(d[i:i + n]); self._to -= n; i += n; continue
            if self._left is None: self._left = d[i] * 16; self._meta = b""; i += 1
            else: n = min(self._left, len(d) - i); self._meta += d[i:i + n]; self._left -= n; i += n
            if self._left == 0: self._left, self._to = None, self._every; self._announce()
        return b"".join(sound)

    def _announce(self):
        if not self._meta: return
        try: s = self._meta.decode("utf-8")
        except UnicodeDecodeError: s = self._meta.decode("iso-8859-1")
        m = re.search(r"StreamTitle='(.*?)';", s, re.S)
        if m: self._title(m[1].strip())


class RadioStream:
    """`report` reçoit ("playing"|"ended"|"failed", raison), `title` un morceau ; tous deux depuis un autre fil."""
    def __init__(self, url, tape, report, title):
        self._tape, self._report, self._title = tape, report, title
        self._sock = self._proc = None
        self._got = self._decoded = 0; self._over = False
        self._stop, self._lock = threading.Event(), threading.Lock()
        tape.retune(self)
        self._go(self._listen, url); self._go(self._watch)

    @staticmethod
    def _go(f, *a): threading.Thread(target=f, args=a, name="bobine.radio", daemon=True).start()

    def stop(self):
        with self._lock:
            if self._stop.is_set(): return
            self._stop.set(); sock, proc = self._sock, self._proc
        if sock:
            try: socket.socket.shutdown(sock, socket.SHUT_RDWR)    # réveille le fil qui attend des données
            except OSError: pass
        if proc: proc.kill()

    def _fail(self, why):
        if not self._stop.is_set(): self._report("failed", why); self.stop()

    def _open(self, url):
        for _ in range(8):
            u = urlsplit(url)
            if u.scheme not in ("http", "https") or not u.hostname: raise ValueError("adresse non lisible")
            c = http.client.HTTPSConnection(u.hostname, u.port, timeout=20, context=ssl.create_default_context()) if u.scheme == "https" else http.client.HTTPConnection(u.hostname, u.port, timeout=20)
            c.response_class = _Response; c.connect()
            with self._lock:
                self._sock = c.sock
                if self._stop.is_set(): c.close(); return None
            path = quote(u.path or "/", safe="/%:@!$&'()*+,;=~-._") + ("?" + quote(u.query, safe="/%:@!$&'()*+,;=~-._?") if u.query else "")
            c.request("GET", path, headers={"Icy-MetaData": "1", "User-Agent": AGENT, "Accept": "*/*"})
            r = c.getresponse()
            if r.status not in (301, 302, 303, 307, 308): return r
            url = urljoin(url, r.getheader("Location") or ""); c.close()
        raise ValueError("trop de redirections")

    def _listen(self, url):
        r = None
        try:
            r = self._open(url)
            if r is None: return
            kind = (r.getheader("Content-Type") or "").lower().split(";")[0].strip()
            if not 200 <= r.status < 300: self._fail(f"la station répond {r.status}"); return
            if any(k in kind for k in ("mpegurl", "scpls", "html")): self._fail(f"format non lisible ({kind})"); return
            try: every = int(r.getheader("icy-metaint") or 0)
            except ValueError: every = 0
            split = IcySplitter(every, lambda t: None if self._stop.is_set() else self._title(t))
            # Le flux vient de n'importe où : ffmpeg ne peut ouvrir ni fichier, ni adresse, ni liste de lecture.
            p = subprocess.Popen(["ffmpeg", "-nostdin", "-hide_banner", "-loglevel", "quiet", "-protocol_whitelist", "pipe", "-format_whitelist", "mp3,aac,ogg,flac,mpegts",
                                  "-probesize", "65536", "-analyzeduration", "500000", "-i", "pipe:0", "-map", "0:a:0", "-ac", "2", "-ar", "48000", "-f", "f32le", "pipe:1"],
                                 stdin=subprocess.PIPE, stdout=subprocess.PIPE, bufsize=0)
            with self._lock:
                self._proc = p
                if self._stop.is_set(): p.kill()
            self._go(self._decode, p)
            while not self._stop.is_set():
                d = r.read1(16384)
                if not d: break
                self._got += len(d); p.stdin.write(split.split(d))
            p.stdin.close()
        except Exception as e:                               # réseau, TLS, ffmpeg tombé : une seule issue
            if self._stop.is_set(): return
            if isinstance(e, FileNotFoundError): self._fail("ffmpeg manque : sudo apt install ffmpeg")
            elif not self._got: self._fail("station injoignable" + (" (délai dépassé)" if isinstance(e, TimeoutError) else ""))
            elif self._proc:
                try: self._proc.stdin.close()
                except OSError: pass
        finally:
            if r: r.close()

    def _decode(self, p):
        rest = b""
        with p:
            while not self._stop.is_set():
                # Un fichier entier n'est pas avalé d'un coup : la bande garde au plus 20 s d'avance.
                if self._tape.ahead > 20: self._stop.wait(0.1); continue
                d = p.stdout.read(65536)
                if not d: break
                d = rest + d; n = len(d) // 8 * 8; rest = d[n:]
                if n: self._tape.write(np.frombuffer(d[:n], "<f4").reshape(-1, 2).T, self); self._decoded += n // 8
            if self._stop.is_set(): p.kill()
        self._over = True

    def _watch(self):
        told = False
        while not self._stop.wait(0.1):
            if not told and self._tape.running: told = True; self._report("playing", "")
            if self._over and told and self._tape.ahead < 0.1: self._report("ended", ""); self.stop()
            elif self._over and not told and self._tape.ahead < 1.2: self._fail("aucun son reçu")
            elif not told and self._got > 1_500_000 and not self._decoded: self._fail("format non reconnu")
