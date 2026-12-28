"""L'afficheur : quatorze segments par caractère, comme les vieux afficheurs alphanumériques."""
import math
import time
import unicodedata

from . import draw

try:
    import icu
    _LATIN = icu.Transliterator.createInstance("Any-Latin; Latin-ASCII")
except Exception:                                            # sans python3-icu, seuls le cyrillique et le grec sont transcrits
    _LATIN = None

# a haut, b c droite, d bas, e f gauche, g h milieu, i j k diagonales et montant du haut, l m n celles du bas, p point, q deux-points.
_CODES = {
    "A": "abcefgh", "B": "abcdhjm", "C": "adef", "D": "abcdjm", "E": "adefgh", "F": "aefgh", "G": "acdefh", "H": "bcefgh", "I": "adjm", "J": "bcde", "K": "efgkn", "L": "def", "M": "bcefik",
    "N": "bcefin", "O": "abcdef", "P": "abefgh", "Q": "abcdefn", "R": "abefghn", "S": "acdfgh", "T": "ajm", "U": "bcdef", "V": "efkl", "W": "bcefln", "X": "ikln", "Y": "ikm", "Z": "adkl",
    "0": "abcdefkl", "1": "bck", "2": "abdegh", "3": "abcdh", "4": "bcfgh", "5": "acdfgh", "6": "acdefgh", "7": "abc", "8": "abcdefgh", "9": "abcdfgh",
    "-": "gh", "+": "ghjm", "*": "ghijklmn", "/": "kl", "\\": "in", "'": "k", '"': "fj", "(": "kn", ")": "il", "[": "adef", "]": "abcd", "_": "d", "=": "dgh", "&": "adegikn", "!": "bp", "?": "abhm",
    "|": "jm", "#": "bcdghjm", "$": "acdfghjm", "%": "cfkl", "@": "abdefhj", "<": "kn", ">": "il", ".": "p", ",": "l", ":": "q", ";": "ql", " ": ""}
MASKS = {k: sum(1 << ord(x) - 97 for x in v) for k, v in _CODES.items()}
ALL = (1 << 14) - 1
_SWAP = str.maketrans({"’": "'", "‘": "'", "“": '"', "”": '"', "«": '"', "»": '"', "–": "-", "—": "-", "·": "-", "…": "...", "œ": "oe", "Œ": "OE", "ß": "ss", "ø": "o", "Ø": "O", "æ": "ae", "Æ": "AE", "ł": "l", "Ł": "L"})
_LETTERS = str.maketrans({**dict(zip("абвгдезиклмнопрстуфыэ", "abvgdeziklmnoprstufye")), "ж": "zh", "й": "j", "х": "h", "ц": "c", "ч": "ch", "ш": "sh", "щ": "shch", "ъ": "", "ь": "", "ю": "yu", "я": "ya", "ё": "e", "і": "i", "ї": "i", "є": "e",
                          **dict(zip("αβγδεζηικλμνοπρστυφωσς", "abgdeziiklmnoprstyfoss")), "θ": "th", "ξ": "x", "χ": "ch", "ψ": "ps"})


def clean(s):
    """Majuscules sans accents ; les autres écritures sont transcrites."""
    s = s.translate(_SWAP); s = _LATIN.transliterate(s) if _LATIN else unicodedata.normalize("NFC", s).lower().translate(_LETTERS)
    s = "".join(x for x in unicodedata.normalize("NFKD", s) if not unicodedata.combining(x)).upper(); out = []
    for x in s:
        x = x if x in MASKS else " "
        if x != " " or not out or out[-1] != " ": out.append(x)
    return "".join(out)


class Roll:
    """Une ligne qui défile : une pause, puis un pas tous les 0,26 s, en boucle."""
    PAUSE, PACE = 2.2, 0.26

    def __init__(self): self._raw, self._text, self._since = None, "", 0.0

    def window(self, s, n, now):
        if s != self._raw: self._raw, self._text, self._since = s, clean(s), now
        t = self._text
        if len(t) <= n: return t
        t += "  *  "; k = int(max(0, now - self._since - self.PAUSE) / self.PACE) % len(t)
        return "".join(t[(k + i) % len(t)] for i in range(n))


def _segments(c, mask, ox, oy, w, h):
    t = h * 0.10; g, s, k = t * 0.16, t, t / 2; m, x = h / 2, w / 2
    def pt(a, b): return ox + a + (h - b) * 0.09, oy + b
    bars = ((0, 0, w, 0), (w, 0, w, m), (w, m, w, h), (0, h, w, h), (0, m, 0, h), (0, 0, 0, m), (0, m, x, m), (x, m, w, m),
            (s, s, x - s * 0.55, m - s * 0.7), (x, 0, x, m), (w - s, s, x + s * 0.55, m - s * 0.7), (s, h - s, x - s * 0.55, m + s * 0.7), (x, m, x, h), (w - s, h - s, x + s * 0.55, m + s * 0.7))
    for i, (x0, y0, x1, y1) in enumerate(bars):
        if not mask >> i & 1: continue
        L = math.hypot(x1 - x0, y1 - y0); dx, dy = (x1 - x0) / L, (y1 - y0) / L; ax, ay, bx, by = x0 + dx * g, y0 + dy * g, x1 - dx * g, y1 - dy * g; u, v = dx * k, dy * k
        c.move_to(*pt(ax, ay))
        for p in ((ax + u - v, ay + v + u), (bx - u - v, by - v + u), (bx, by), (bx - u + v, by - v - u), (ax + u + v, ay + v - u)): c.line_to(*pt(*p))
        c.close_path()
    def dot(a, b): a, b = pt(a, b); c.rectangle(a - t * 0.6, b - t * 0.6, t * 1.2, t * 1.2)
    if mask >> 15 & 1: dot(x if mask == 1 << 15 else w, h)
    if mask >> 16 & 1: dot(x, h * 0.28); dot(x, h * 0.72)


INK, TOP, BOTTOM = 0x1A0D04, 18, 30


def _row(c, s, n, x, y, w, h, pitch):
    for ghost in (True, False):
        for i in range(n):
            m = MASKS[s[i]] if i < len(s) else 0
            _segments(c, ALL & ~m if ghost else m, x + i * pitch, y, w, h)
        c.set_source_rgba(*draw.rgba(INK, 0.055 if ghost else 0.92)); c.fill()


class LCD:
    """Le nom de la station, le morceau, et un compteur."""
    def __init__(self): self._top, self._bottom = Roll(), Roll()

    def state(self, s):
        """Tout ce qui se voit : tant que rien n'y change, inutile de redessiner."""
        now, play, rec = time.monotonic(), s.playing, s.recorder; a, b = s.lines
        t = int(play.position if play else rec.seconds if rec else s.tape.heard)
        return (self._top.window(a, TOP, now), self._bottom.window(b, BOTTOM, now), f"{t // 3600}:{t // 60 % 60:02d}:{t % 60:02d}" if t >= 3600 else f"{t // 60:2d}:{t % 60:02d}",
                s.on or play is not None, play is not None, rec is not None, rec is not None and now % 1 < 0.7, s.muted, s.on_air)

    @staticmethod
    def paint(c, W, H, state):
        top, bottom, digits, lit, play, rec, blink, muted, air = state; glow = 0xF9A24E if lit else 0x8F8A7C
        c.set_source(draw.gradient(0, 0, 0, H, glow, 0xEB7D22 if lit else 0x7B7669)); c.paint(); draw.fill(c, 0, 0, 0, W, 3, 0.22); draw.fill(c, 0, 0, 3, W, 3, 0.10)
        side, left = 176, 20; w = W - side - left - 14; p, q = w / TOP, w / BOTTOM
        _row(c, top, TOP, left, 15, p * 0.70, 44, p); _row(c, bottom, BOTTOM, left, 77, q * 0.68, 25, q)
        x = W - side + 12; draw.fill(c, INK, x - 14, 14, 1, H - 28, 0.25); long = len(digits) > 5
        _row(c, digits, len(digits), x, 36, 14 if long else 19, 38, 21 if long else 29)
        def tag(t, x, y, on):
            l, tw, _ = draw.text(c, t, 9, True)
            if on: draw.fill(c, INK, x, y, tw + 8, 14, 0.92)
            draw.put(c, l, x + 4, y + 1.5, glow if on else INK, 1 if on else 0.14)
        tag("LECTURE" if play else "MÉMOIRE", x, 13, play or not rec); tag("● ENREG.", x + 66, 13, blink); tag("SON COUPÉ", x, 87, muted); tag("ANTENNE", x + 78, 87, air)
