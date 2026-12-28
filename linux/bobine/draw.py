"""Les dessins : charte Robōtariis (#0A0A0A, #F2F2F2, un seul accent #F97316), le magnétophone, les aiguilles et le cadran."""
import functools
import math

import cairo
import gi
import numpy as np

gi.require_version("Pango", "1.0")
gi.require_version("PangoCairo", "1.0")
from gi.repository import Pango, PangoCairo  # noqa: E402

from .tape import Tape  # noqa: E402

FONT = "Menlo, DejaVu Sans Mono, monospace"
BLACK, PAPER, ORANGE, DARK, GREY = 0x0A0A0A, 0xE8E4DC, 0xF97316, 0x161412, 0x9A9590


def minutes(s): return f"{int(s) // 60}:{int(s) % 60:02d}"


def rgba(h, a=1.0): return (h >> 16 & 255) / 255, (h >> 8 & 255) / 255, (h & 255) / 255, a


def fill(c, color, x, y, w, h, a=1.0): c.set_source_rgba(*rgba(color, a)); c.rectangle(x, y, w, h); c.fill()


def line(c, color, x0, y0, x1, y1, w=1.0, a=1.0): c.set_source_rgba(*rgba(color, a)); c.set_line_width(w); c.move_to(x0, y0); c.line_to(x1, y1); c.stroke()


def disc(c, x, y, r, color, a=1.0): c.set_source_rgba(*rgba(color, a)); c.arc(x, y, r, 0, 2 * math.pi); c.fill()


def gradient(x0, y0, x1, y1, a, b):
    g = cairo.LinearGradient(x0, y0, x1, y1); g.add_color_stop_rgba(0, *rgba(a)); g.add_color_stop_rgba(1, *rgba(b)); return g


def rounded(c, x, y, w, h, r):
    c.new_sub_path()
    for cx, cy, a in ((x + w - r, y + r, -90), (x + w - r, y + h - r, 0), (x + r, y + h - r, 90), (x + r, y + r, 180)): c.arc(cx, cy, r, math.radians(a), math.radians(a + 90))
    c.close_path()


def text(c, s, size, bold=False):
    """Un texte mis en page : (à montrer, largeur, hauteur)."""
    l = PangoCairo.create_layout(c); f = Pango.FontDescription(FONT); f.set_absolute_size(size * Pango.SCALE)
    if bold: f.set_weight(Pango.Weight.BOLD)
    l.set_font_description(f); l.set_text(s, -1); return l, *l.get_pixel_size()


def put(c, l, x, y, color, a=1.0): c.set_source_rgba(*rgba(color, a)); c.move_to(x, y); PangoCairo.show_layout(c, l)


def label(c, s, size, x, y, color, a=1.0, bold=False, anchor=0.0):
    l, w, _ = text(c, s, size, bold); put(c, l, x - w * anchor, y, color, a); return w


# ── Les aiguilles et le potard ──

def needle(c, w, h, level, name):
    db = 20 * math.log10(max(1e-4, level))
    def place(d): return max(0.0, min(1.0, (d + 60) / 60)) ** 1.6
    fill(c, PAPER, 0, 0, w, h); cx, cy, R = w / 2, h * 1.2, h * 0.98
    def at(x, r): a = (x * 2 - 1) * 0.72; return cx + r * math.sin(a), cy - r * math.cos(a)
    for d in (-60, -30, -20, -12, -6, -3, 0): line(c, ORANGE if d >= -3 else BLACK, *at(place(d), R), *at(place(d), R + 5), 2.5 if d >= -3 else 1.2)
    line(c, BLACK, cx, cy, *at(place(db), R), 1.6)
    fill(c, BLACK, 0, h - 12, w, 12); label(c, name, 8, 5, h - 11, PAPER, bold=True)
    label(c, "-∞" if db <= -59 else f"{round(db)} dB", 8, w - 5, h - 11, ORANGE if db > -3 else GREY, anchor=1)


def knob(c, w, h, value):
    x, y = w / 2, h / 2
    for k in range(17):
        f = k / 16; a = math.radians(-225 + 270 * f); r = 19.5 if k % 4 else 20.5; on = value > 0.004 and f <= value + 0.001
        line(c, ORANGE if on else 0x484848, x + 17 * math.cos(a), y + 17 * math.sin(a), x + r * math.cos(a), y + r * math.sin(a), 1.5)
    disc(c, x, y + 2, 14.5, 0); c.set_source(gradient(0, y - 14, 0, y + 14, 0x4A4643, 0x1D1B1A)); c.arc(x, y, 14, 0, 2 * math.pi); c.fill()
    c.set_source_rgba(1, 1, 1, 0.18); c.set_line_width(1); c.arc(x, y, 13.5, 0, 2 * math.pi); c.stroke()
    a = math.radians(-225 + 270 * value); c.set_line_cap(cairo.LINE_CAP_ROUND)
    line(c, PAPER, x + 3.7 * math.cos(a), y + 3.7 * math.sin(a), x + 11.3 * math.cos(a), y + 11.3 * math.sin(a), 2.5); c.set_line_cap(cairo.LINE_CAP_BUTT)


# ── Le cadran ──

@functools.lru_cache(2)
def _halo(r, h):
    """La lueur, calculée une fois puis posée où il faut."""
    s = cairo.ImageSurface(cairo.FORMAT_ARGB32, 2 * r, h); g = cairo.RadialGradient(r, h, 0, r, h, r); g.add_color_stop_rgba(0, *rgba(ORANGE)); g.add_color_stop_rgba(1, *rgba(ORANGE, 0))
    c = cairo.Context(s); c.set_source(g); c.paint(); return s


def lamp(c, w, h, at, glow):
    """Le fond du cadran, qui bouge : lueur de la lampe et aiguille."""
    fill(c, 0x140C06, 0, 0, w, h); x = w * at; c.set_source_surface(_halo(int(w / 2), int(h)), round(x - w / 2), 0); c.paint_with_alpha(0.06 + 0.30 * glow)
    fill(c, ORANGE, x - 3, 0, 6, h, 0.25); fill(c, ORANGE, x - 1, 0, 2, h)


def glass(c, w, h, stations, current, note, stars):
    """Le verre : graduations et noms, dessinés seulement quand la liste change."""
    for k in range(121): big = k % 10 == 0; line(c, PAPER, w * k / 120, 0, w * k / 120, 9 if big else 5, 1, 0.7 if big else 0.28)
    if not stations: label(c, note, 11, w / 2, h / 2 - 7, PAPER, 0.8, anchor=0.5); return
    # Sur une page entière de SomaFM, le préfixe ne sert à rien.
    soma = all(s.name.startswith("SomaFM ") for s in stations)
    for i, s in enumerate(stations):
        x, y, bw, bh = cell(i, len(stations), w, h); on = i == current; ink, a = (ORANGE, 1) if on else (PAPER, 0.88)
        line(c, ORANGE if on else PAPER, x, 9, x, y + bh - 4, 1, 1 if on else 0.22)
        name = ("★" if s.id in stars else "") + (s.name[7:] if soma else s.name); l, tw, _ = text(c, name, 10, on)
        while tw > bw - 9 and len(name) > 1: name = name[:max(1, min(len(name) - 1, int(len(name) * (bw - 9) / tw) + 1))]; l, tw, _ = text(c, name, 10, on)
        put(c, l, x + 4, y + 2, ink, a)


def spot(i, n):
    """La place d'une station sur le verre."""
    return 0.008 + 0.90 * i / max(1, n - 1)


def cell(i, n, w, h):
    """La case de son nom, sur quatre rangées."""
    x, k = w * spot(i, n), (h - 12) / 4
    return x, 11 + i % 4 * k, (w * spot(i + 4, n) if i + 4 < n else w) - x, k


def pick(x, y, n, w, h, click):
    """Un clic sur un nom choisit ce nom ; ailleurs, ou en glissant, la station la plus proche de l'aiguille."""
    if click:
        for i in range(n):
            a, b, cw, ch = cell(i, n, w, h)
            if a <= x < a + cw and b <= y < b + ch: return i
    return min(range(n), key=lambda i: abs(spot(i, n) - x / w), default=None)


# ── Le magnétophone ──

R = 116


def strip(w, h): return 58, h - 66, w - 116, 46


def seconds(x, w, h): bx, _, bw, _ = strip(w, h); return min(Tape.MEMORY, max(5.0, (bx + bw - x) / bw * Tape.MEMORY))


def wave(c, v, x, y, w, h, until, before, after, a=1.0):
    if not len(v): return
    n = int(w / 2)
    for color, alpha, part in ((before, 1.0, True), (after, a, False)):
        c.set_source_rgba(*rgba(color, alpha))
        for k in range(n):
            px = x + k * 2
            if (px <= until) == part: t = max(1.0, min(1.0, float(v[k * len(v) // n])) ** 0.7 * (h - 4)); c.rectangle(px, y + h / 2 - t / 2, 1.3, t)
        c.fill()


def reel(c, x, y, pack, angle):
    disc(c, x, y + 5, R + 2, 0, 0.55); disc(c, x, y, R, 0x0C0B0A)
    # La bande enroulée et ses spires.
    c.set_antialias(cairo.ANTIALIAS_FAST); disc(c, x, y, pack, 0x4A2510); c.set_source_rgba(*rgba(ORANGE, 0.13)); c.set_line_width(1); k = R * 0.40
    while k < pack: c.new_sub_path(); c.arc(x, y, k, 0, 2 * math.pi); k += 4
    c.stroke()
    # La joue : un disque crème percé de trois fenêtres.
    c.save(); c.set_fill_rule(cairo.FILL_RULE_EVEN_ODD); c.new_path(); c.arc(x, y, R, 0, 2 * math.pi); half = math.radians(43)
    for k in range(3):
        m = angle + k * 2 * math.pi / 3
        c.new_sub_path(); c.arc(x, y, R * 0.89, m - half, m + half); c.arc_negative(x, y, R * 0.40, m + half * 0.72, m - half * 0.72); c.close_path()
    dx, dy = R * math.cos(math.radians(70)), R * math.sin(math.radians(70)); c.set_source(gradient(x - dx, y - dy, x + dx, y + dy, 0xF4F0E8, 0xB9B4AA)); c.fill_preserve()
    c.set_source_rgba(0, 0, 0, 0.5); c.set_line_width(1); c.stroke(); c.restore()
    # Le moyeu.
    disc(c, x, y, R * 0.24, 0x1B1918); disc(c, x, y, R * 0.20, 0x3A3735)
    for k in range(3): a = angle + k * 2.0944 + 1.0472; line(c, PAPER, x + R * 0.06 * math.cos(a), y + R * 0.06 * math.sin(a), x + R * 0.17 * math.cos(a), y + R * 0.17 * math.sin(a), 5)
    disc(c, x, y, R * 0.045, ORANGE); c.set_antialias(cairo.ANTIALIAS_DEFAULT)


def plate(c, w, h):
    """La façade, qui ne bouge pas."""
    fill(c, DARK, 0, 0, w, h); c.set_source_rgba(1, 1, 1, 0.012)
    for y in range(1, int(h), 3): c.rectangle(0, y, w, 1)
    c.fill()
    for x, y in ((13, 13), (w - 13, 13), (13, h - 13), (w - 13, h - 13)): disc(c, x, y, 5, 0x4A4643); line(c, BLACK, x - 3, y - 2, x + 3, y + 2, 1.5)


def deck(c, w, h, s):
    play, rec = s.playing, s.recorder; peaks, cuts, turned = s.tape.trace(); bx, by, bw, bh = strip(w, h); right = bx + bw
    along = min(1.0, play.position / max(0.1, play.reel.seconds)) if play else None
    full = along if play else s.tape.heard / Tape.MEMORY
    if play: turned = play.position
    lx, rx, ry = R + 26, w - R - 26, R + 12; pl, pr = R * (0.86 - 0.36 * full), R * (0.50 + 0.36 * full)
    # Le trajet de la bande, d'une bobine à l'autre en passant par la fenêtre.
    g1, g2, gy = bx - 22, right + 22, by + bh / 2; brown = 0x8A4A20
    line(c, brown, lx - pl, ry, g1 - 9, gy, 2.5); line(c, brown, g2 + 9, gy, rx + pr, ry, 2.5); fill(c, brown, g1, gy + 8, g2 - g1, 2.5)
    reel(c, lx, ry, pl, turned * 1.5); reel(c, rx, ry, pr, turned * 1.5)
    for g in (g1, g2): disc(c, g, gy, 10, 0x4A4643); disc(c, g, gy, 7, PAPER); disc(c, g, gy, 2.5, BLACK)

    def tick(f, name):
        x = bx + bw * f; fill(c, GREY, min(x, right - 1), by + bh + 3, 1, 3); label(c, name, 8, x, by + bh + 6, GREY, bold=True, anchor=0.5)
    # La fenêtre : l'onde des 2 minutes, maintenant à droite.
    fill(c, 0, bx - 3, by - 3, bw + 6, bh + 6); fill(c, 0x241710, bx, by, bw, bh)
    if play:
        # Une bande gardée : son onde entière, la tête de lecture, et sa durée.
        x = bx + bw * along; fill(c, ORANGE, bx, by, x - bx, bh, 0.16); wave(c, s.waves.get(play.reel.path, ()), bx, by, bw, bh, x, ORANGE, PAPER, 0.75)
        fill(c, PAPER, x - 1, by - 5, 2, bh + 10)
        for k in range(5): tick(k / 4, minutes(play.reel.seconds * k / 4))
        return
    gx = right - bw * min(Tape.MEMORY, rec.seconds if rec else s.back) / Tape.MEMORY
    fill(c, ORANGE, gx, by, right - gx, bh, 0.30 if rec else 0.12)
    n = int(bw / 2); v = np.minimum(1, np.maximum.reduceat(peaks, np.arange(n) * len(peaks) // n)) ** 0.7 * (bh - 6)
    for inside in (False, True):
        c.set_source_rgba(*(rgba(ORANGE if rec else PAPER) if inside else rgba(PAPER, 0.35)))
        for k, t in enumerate(v.tolist()):
            x = bx + k * 2
            if (x >= gx) == inside: t = max(1.0, t); c.rectangle(x, by + bh / 2 - t / 2, 1.3, t)
        c.fill()
    for q in cuts:
        x = right - bw * q / Tape.MEMORY
        for y in range(0, bh, 6): fill(c, PAPER, x, by + y, 1, 3)
    for sec, name in ((120, "−2:00"), (90, "−1:30"), (60, "−1:00"), (30, "−0:30"), (0, "0")): tick(1 - sec / Tape.MEMORY, name)
    # Le repère : d'où partira l'enregistrement.
    if not rec:
        fill(c, ORANGE, gx - 1, by - 5, 2, bh + 8)
        for k, (x, y) in enumerate(((-7, -14), (7, -14), (7, -8), (0, 0), (-7, -8))): (c.line_to if k else c.move_to)(gx + x, by + y)
        c.close_path(); c.fill()


def small_reel(c, w, h, t):
    x, y, r = w / 2, h / 2, w / 2 - 1
    disc(c, x, y, r, BLACK); disc(c, x, y, r * 0.86, 0x6A3412); disc(c, x, y, r * 0.42, PAPER); disc(c, x, y, r * 0.14, ORANGE)
    for k in range(3): a = t * 1.5 + k * 2.0944; line(c, PAPER, x + r * 0.3 * math.cos(a), y + r * 0.3 * math.sin(a), x + r * 0.92 * math.cos(a), y + r * 0.92 * math.sin(a), 5)
