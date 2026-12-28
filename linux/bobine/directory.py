"""Radio Browser, annuaire libre, et la liste officielle de SomaFM."""
import http.client
import json
import os
import re
import urllib.request
from dataclasses import asdict, dataclass, fields
from urllib.parse import urlencode, urlsplit

from .radio import AGENT

PAGE = 24
# Un genre : son nom et ce qu'on demande, dans l'ordre, séparé par « | ».
# Un mot seul est une étiquette de l'annuaire ; « nom: » cherche dans les noms ; « soma: » prend la liste de SomaFM, entière ou quelques chaînes.
GENRES = [("SomaFM", "soma:"), ("Ambient", "ambient"),
          ("Dark ambient", "soma:darkzone,doomed,dronezone|nom:dark ambient|dark ambient|nom:ritual ambient|nom:drone ambient|nom:dark / doom"),
          ("Drone", "drone"), ("Industrial", "industrial"), ("Gothic", "gothic"), ("Rock", "rock"), ("Soul", "soul"), ("Électro", "electronic"), ("Reggae", "reggae"),
          ("Classique", "classical"), ("Voix", "talk"), ("Infos", "news"), ("Opéra", "opera"), ("Chants sacrés", "gregorian"), ("Jazz", "jazz"), ("Folk", "folk"),
          ("Expérimental", "experimental"), ("Techno", "techno"), ("Au hasard", "")]
COUNTRIES = [("Tous pays", ""), ("France", "FR"), ("Belgique", "BE"), ("Suisse", "CH"), ("Canada", "CA"), ("Allemagne", "DE"), ("Royaume-Uni", "GB"), ("Italie", "IT"), ("Espagne", "ES"),
             ("Portugal", "PT"), ("Norvège", "NO"), ("Islande", "IS"), ("Pologne", "PL"), ("Grèce", "GR"), ("Turquie", "TR"), ("Maroc", "MA"), ("Mali", "ML"), ("Sénégal", "SN"), ("Égypte", "EG"),
             ("Iran", "IR"), ("Inde", "IN"), ("Japon", "JP"), ("Corée du Sud", "KR"), ("Mongolie", "MN"), ("Indonésie", "ID"), ("Brésil", "BR"), ("Argentine", "AR"), ("États-Unis", "US"), ("Australie", "AU")]
HOSTS = ["de1.api.radio-browser.info", "fi1.api.radio-browser.info", "all.api.radio-browser.info"]


@dataclass
class Station:
    id: str
    name: str
    url: str
    place: str = ""
    tags: str = ""

    @property
    def short(self):
        """Le nom sans la liste de mots-clés que certaines stations y collent."""
        name = plain(self.name)
        if len(name) <= 36: return name
        for cut in (" - ", " | ", " – ", " || ", ",", " ("):
            k = name.find(cut)
            if k > 4: return name[:k]
        return name

    def dump(self): return asdict(self)

    @staticmethod
    def load(d):
        """Une station gardée ; rien si le fichier a été abîmé."""
        if not isinstance(d, dict): return None
        v = {f.name: d.get(f.name, "") for f in fields(Station)}
        return Station(**v) if all(isinstance(x, str) for x in v.values()) and v["id"] and v["url"] else None


def plain(s):
    """Sans la qualité entre parenthèses : « Groove Salad (128k MP3) » et « (256k MP3) » sont la même radio."""
    return re.sub(r"\s*\((?=[^)]*(\d+\s*k|mp3|aac))[^)]*\)\s*$", "", s, flags=re.I)


def merge(l):
    seen = {}
    for s in l: seen.setdefault(plain(s.name).lower(), s)
    return list(seen.values())


def _get(url):
    try:
        with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": AGENT}), timeout=12) as r: return r.read() if r.status == 200 else None
    except (OSError, ValueError, http.client.HTTPException): return None


def genre(query, country="", spare=None):
    """Toutes les stations d'un genre, sans doublons. Rien (None) seulement si aucune demande n'a abouti. Attend le réseau."""
    every, reached = [], False
    for q in query.split("|"):
        if q.startswith("soma:"):
            l = latest(_get("https://somafm.com/channels.json"), spare); only = [x for x in q[5:].split(",") if x]
            if l is not None and only: by = {s.id: s for s in l}; l = [by["soma:" + i] for i in only if "soma:" + i in by]
        elif q.startswith("nom:"): l = radios("", country, q[4:])
        else: l = radios(q, country, "")
        if l is not None: reached = True; every += l
    return merge(every) if reached else None


def latest(d, spare):
    """La liste SomaFM reçue si elle se lit (on la garde), sinon la dernière bonne."""
    l = parse_soma(d) if d else None
    if l:
        if spare:
            try:
                with open(spare + ".tmp", "wb") as f: f.write(d)
                os.replace(spare + ".tmp", spare)
            except OSError: pass
        return l
    try:
        with open(spare or "", "rb") as f: return parse_soma(f.read())
    except OSError: return None


def parse_soma(d):
    # Un titre de morceau contient parfois une tabulation ou un autre caractère de contrôle, interdit en JSON.
    try: a = json.loads(bytes(32 if b < 32 else b for b in d))["channels"]
    except (ValueError, KeyError, TypeError): return None
    if not isinstance(a, list): return None

    def ears(c):
        try: return int(c.get("listeners") or 0)
        except (ValueError, TypeError): return 0
    out = []
    for c in sorted((c for c in a if isinstance(c, dict)), key=ears, reverse=True):
        i, t = c.get("id"), c.get("title")
        if not isinstance(i, str) or not re.fullmatch(r"[A-Za-z0-9]+", i) or not isinstance(t, str): continue
        out.append(Station("soma:" + i, t if t.startswith("SomaFM") else "SomaFM " + t, f"https://ice1.somafm.com/{i}-128-mp3", "San Francisco", str(c.get("genre") or "")))
    return out


def radios(tag, country, text):
    q = [("limit", "120"), ("hidebroken", "true"), ("order", "clickcount" if tag or text else "random"), ("reverse", "true"), ("tag", tag), ("countrycode", country), ("name", text)]
    for host in HOSTS:
        d = _get(f"https://{host}/json/stations/search?" + urlencode([x for x in q if x[1]])); l = parse_radios(d) if d else None
        if l is not None: return merge(l)
    return None


def parse_radios(d):
    try: a = json.loads(d, strict=False)
    except ValueError: return None
    if not isinstance(a, list): return None
    out, seen = [], set()
    for s in a:
        if not isinstance(s, dict): continue
        url, name = str(s.get("url_resolved") or ""), " ".join(str(s.get("name") or "").split())
        try: u = urlsplit(url); good = u.scheme in ("http", "https") and u.hostname
        except ValueError: good = False
        if not good or str(s.get("codec") or "").upper() not in ("MP3", "AAC", "AAC+") or s.get("hls") or ".m3u" in url or ".pls" in url or not name or name.lower() in seen: continue
        seen.add(name.lower())
        out.append(Station(str(s.get("stationuuid") or url), name, url, str(s.get("country") or ""), ", ".join([t for t in str(s.get("tags") or "").split(",") if t][:3])))
    return out
