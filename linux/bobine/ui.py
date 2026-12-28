"""La fenêtre : de vrais boutons GTK habillés en touches de magnéto, et des dessins vivants."""
import os
import signal
import sys

import cairo
import gi

gi.require_version("Gtk", "3.0")
gi.require_version("Gdk", "3.0")
from gi.repository import Gdk, Gio, GLib, Gtk  # noqa: E402

from . import APP_ID, draw  # noqa: E402
from .directory import COUNTRIES, GENRES  # noqa: E402
from .draw import minutes  # noqa: E402
from .lcd import LCD  # noqa: E402
from .store import Store  # noqa: E402

WIDTH, SHELF = 880, 356
MONTHS = "janv. févr. mars avr. mai juin juil. août sept. oct. nov. déc.".split()


def lit(w, on, name="lit"): (w.get_style_context().add_class if on else w.get_style_context().remove_class)(name)


def styled(w, *names):
    for n in names: w.get_style_context().add_class(n)
    return w


def words(s, *names, **p): return styled(Gtk.Label(label=s, **p), *names)


def size(n):
    for u in ("octets", "ko", "Mo"):
        if n < 1000: return f"{n:.0f} {u}"
        n /= 1000
    return f"{n:.2f} Go".replace(".", ",")


class Board(Gtk.DrawingArea):
    """Un dessin vivant : redessiné un battement sur `every` tant que la fenêtre se voit.
    Tous suivent la même horloge : la fenêtre n'est recomposée qu'une fois par battement."""
    FPS, _beat, _live = 18, 0, []

    @classmethod
    def _clock(cls):
        cls._beat += 1
        for b in list(cls._live):
            if cls._beat % b._every == 0: b._tick()
        return True

    def __init__(self, paint, w=-1, h=-1, every=0, mouse=None, radius=0, border=None, name=None, when=None, areas=None):
        super().__init__(); self.set_size_request(w, h); self._paint, self._mouse, self._radius, self._border, self._when, self._areas = paint, mouse, radius, border, when, areas
        self._every = every
        if every: Board._live.append(self)
        self.connect("draw", self._draw); self.connect("destroy", self._bye)
        if name: self.get_accessible().set_name(name)
        if mouse:
            self.add_events(Gdk.EventMask.BUTTON_PRESS_MASK | Gdk.EventMask.BUTTON_RELEASE_MASK | Gdk.EventMask.BUTTON1_MOTION_MASK)
            self.connect("button-press-event", self._press); self.connect("motion-notify-event", self._send, "drag"); self.connect("button-release-event", self._send, "up")

    def _bye(self, _):
        if self in Board._live: Board._live.remove(self)

    def _tick(self):
        if not self.get_mapped() or (self._when and not self._when()): return
        if not self._areas: self.queue_draw()
        else:
            for a in self._areas(self.get_allocated_width(), self.get_allocated_height()): self.queue_draw_area(*map(int, a))

    def _draw(self, _, c):
        w, h = self.get_allocated_width(), self.get_allocated_height(); c.save()
        if self._radius: draw.rounded(c, 0, 0, w, h, self._radius); c.clip()
        self._paint(c, w, h); c.restore()
        if self._border: color, t = self._border; draw.rounded(c, t / 2, t / 2, w - t, h - t, max(0.1, self._radius - t / 2)); c.set_source_rgba(*draw.rgba(color)); c.set_line_width(t); c.stroke()

    def _press(self, w, e):
        if e.type != Gdk.EventType.BUTTON_PRESS: return True
        return self._send(w, e, "down")

    def _send(self, _, e, phase):
        if phase != "drag" and e.button != 1: return False
        if phase == "down": self.get_toplevel().set_focus(None)
        self._mouse(phase, e.x, e.y, self.get_allocated_width(), self.get_allocated_height()); self.queue_draw(); return True


class Still:
    """Un dessin gardé tant que sa clé ne change pas."""
    def __init__(self): self._key = self._image = None

    def show(self, c, w, h, scale, key, paint):
        if (key, w, h, scale) != self._key:
            self._key = key, w, h, scale; self._image = cairo.ImageSurface(cairo.FORMAT_ARGB32, w * scale, h * scale); self._image.set_device_scale(scale, scale); paint(cairo.Context(self._image))
        c.set_source_surface(self._image, 0, 0); c.paint()


def key(title, act, kind="cap", width=-1, tip=None):
    b = styled(Gtk.Button(), kind); b.set_focus_on_click(False); b.set_valign(Gtk.Align.START); b.set_size_request(width, -1); b.set_tooltip_text(tip)
    b.add(title if isinstance(title, Gtk.Widget) else Gtk.Label(label=title)); b.connect("clicked", lambda _: act()); return b


def popkey(title, items, width=-1, tip=None):
    """Une touche qui ouvre une liste : items() rend [(nom, choisi, action)]."""
    b = key("", lambda: None, width=width, tip=tip)
    def name(s): b.get_child().set_markup(f"{GLib.markup_escape_text(s)} <span color='{'#0A0A0A' if b.get_style_context().has_class('lit') else '#F97316'}'>▾</span>")
    b.name = name; name(title)
    def opened(_):
        p = Gtk.Popover(relative_to=b); box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, margin_top=6, margin_bottom=6); chosen = None
        for text, on, act in items():
            i = Gtk.Button(); l = Gtk.Label(xalign=0); l.set_markup(f"<span color='#F97316'>{'●' if on else ' '}</span> {GLib.markup_escape_text(text)}"); i.add(l); box.add(i)
            i.connect("clicked", lambda _, act=act: (p.popdown(), act())); chosen = i if on else chosen
        s = Gtk.ScrolledWindow(hscrollbar_policy=Gtk.PolicyType.NEVER, propagate_natural_height=True, propagate_natural_width=True, max_content_height=420, min_content_width=200)
        s.add(box); p.add(s); s.show_all(); p.connect("closed", lambda _: GLib.idle_add(p.destroy)); p.popup()
        if chosen: chosen.grab_focus()
    b.connect("clicked", opened); return b


class Window(Gtk.ApplicationWindow):
    def __init__(self, app):
        super().__init__(application=app, title="Bobine", resizable=False, icon_name=APP_ID)
        self.store = s = Store(self._changed); self._pending = 0; self._boxes = {}; self._shelf_key = None; self._press = (0, 0); self._dragging = False; self._cookie = 0
        s.inhibit, s.ask_export = self._inhibit, self._ask_export
        self._plate, self._glass, self._lcd, self._lcd_state = Still(), Still(), LCD(), None
        bar = Gtk.HeaderBar(show_close_button=True, decoration_layout=":minimize,close"); bar.pack_start(words("BOBINE", "marque")); bar.set_custom_title(Gtk.Box())
        self._device = popkey("♪", self._outputs, tip="La carte son qui joue Bobine"); self._device.set_valign(Gtk.Align.CENTER); bar.pack_end(self._device); self.set_titlebar(bar)
        machine = styled(Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10, margin_start=14, margin_end=14, margin_top=4, margin_bottom=12), "machine"); machine.set_size_request(WIDTH - 28, -1)
        for w in (self._deck(), self._display(), self._keys(), self._dial()): machine.add(w)
        self._shelf = styled(Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10, margin_top=4, margin_bottom=12, margin_end=14), "etagere"); self._shelf.set_size_request(SHELF - 14, -1); self._build_shelf()
        row = Gtk.Box(); row.add(machine); row.add(self._shelf); self.add(row); row.show_all(); self._shelf.set_no_show_all(True)
        self.connect("key-press-event", self._key); self.connect("notify::is-active", lambda *_: self.is_active() and s.refresh())
        GLib.timeout_add(1000 // Board.FPS, Board._clock); s.start(); self._update(); self.show_all(); self.set_focus(None)

    # ── les morceaux de la façade ──

    def _deck(self):
        s = self.store
        def paint(c, w, h): self._plate.show(c, w, h, self.get_scale_factor(), 0, lambda k: draw.plate(k, w, h)); draw.deck(c, w, h, s)
        # Seules les bobines et la fenêtre de la bande bougent ; à l'arrêt, rien n'est redessiné.
        def areas(w, h): return (0, 0, 270, h - 80), (w - 270, 0, 270, h - 80), (0, h - 84, w, 84)
        def moved(now, seen=[None]):
            same, seen[0] = now == seen[0], now
            return not same
        def turned(): return moved((s.tape.position, s.back, s.recorder is None, s.playing and (s.playing.position, s.playing.reel.path in s.waves)))
        def mouse(_, x, y, w, h):
            if y <= h - 90: return
            if s.playing: bx, _, bw, _ = draw.strip(w, h); s.playing.seek(s.playing.reel.seconds * max(0, min(1, (x - bx) / bw)))
            elif not s.recorder: s.set_back(draw.seconds(x, w, h)); self._rec_text()
        o = Gtk.Overlay(); o.set_size_request(-1, 324)
        o.add(Board(paint, h=324, every=1, mouse=mouse, radius=6, border=(0x2E2E2E, 1.5), name="Magnétophone", when=turned, areas=areas))
        col = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=14, halign=Gtk.Align.CENTER, valign=Gtk.Align.START, margin_top=22); row = Gtk.Box(spacing=10); col.add(row)
        for k, n in enumerate(("GAUCHE", "DROITE")): row.add(Board(lambda c, w, h, k=k, n=n: draw.needle(c, w, h, s.output.peaks[k], n), 124, 66, 1, when=lambda k=k, seen=[0]: moved(round(s.output.peaks[k], 4), seen), radius=4, border=(0, 2), name="Niveau " + n.lower()))
        row = Gtk.Box(spacing=14, halign=Gtk.Align.CENTER); col.add(row); row.add(self._knob()); keys = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6); row.add(keys)
        self._hush = key("■ ARRÊTER LA RADIO", s.hush, width=150, tip="Coupe le flux. La bande garde ses 2 minutes."); self._star = key("☆ FAVORI", s.star, width=150, tip="Garde cette station")
        keys.add(self._hush); keys.add(self._star); o.add_overlay(col); return o

    def _knob(self):
        """Potard : glisser vers le haut ou le bas, ou tourner la molette ; ⇧ pour régler fin ; double-clic pour revenir."""
        s = self.store; value = words("", "valeur"); at = {}
        def turn(v): s.set_volume(v); value.set_text(f"{round(s.volume * 100)} %"); dial.queue_draw(); dial.get_accessible().set_name(f"Volume {round(s.volume * 100)} %")
        dial = Board(lambda c, w, h: draw.knob(c, w, h, s.volume), 57, 42); e = Gtk.EventBox(visible_window=False, tooltip_text="Volume d'écoute. L'enregistrement n'en dépend pas."); box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=1)
        for w in (dial, words("VOLUME", "potard"), value): box.add(w)
        e.add(box); e.add_events(Gdk.EventMask.BUTTON1_MOTION_MASK | Gdk.EventMask.SCROLL_MASK | Gdk.EventMask.SMOOTH_SCROLL_MASK)
        def press(_, v):
            if v.type == Gdk.EventType.DOUBLE_BUTTON_PRESS: turn(0.8)
            at["x"], at["y"] = v.x, v.y; return True
        def drag(_, v): turn(s.volume + ((v.x - at["x"]) - (v.y - at["y"])) / (900 if v.state & Gdk.ModifierType.SHIFT_MASK else 160)); at["x"], at["y"] = v.x, v.y; return True
        def scroll(_, v):
            d = {Gdk.ScrollDirection.UP: 1, Gdk.ScrollDirection.DOWN: -1}.get(v.direction, -v.delta_y if v.direction == Gdk.ScrollDirection.SMOOTH else 0); turn(s.volume + d * 0.03); return True
        e.connect("button-press-event", press); e.connect("motion-notify-event", drag); e.connect("scroll-event", scroll); turn(s.volume); return e

    def _display(self):
        def changed(): k = self._lcd.state(self.store); same, self._lcd_state = k == self._lcd_state, k; return not same
        def paint(c, w, h): self._lcd_state = self._lcd_state or self._lcd.state(self.store); LCD.paint(c, w, h, self._lcd_state)
        self._screen = Board(paint, h=114, every=2, radius=5, border=(0, 3), name="Afficheur", when=changed); return self._screen

    def _keys(self):
        s = self.store; row = Gtk.Box(spacing=10)
        def two(a, b): box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=3, valign=Gtk.Align.CENTER); box.add(a); box.add(b); return box
        self._big_a, self._big_b, self._rec_a, self._rec_b = words("", "gros"), words("", "petit"), words("", "rec"), words("", "petit")
        self._big = styled(key(two(self._big_a, self._big_b), s.big, "big", 390, "Coupe le son tout de suite. La bande continue de tourner."), "pale")
        self._rec = key(two(self._rec_a, self._rec_b), s.record, "big", 200, "Enregistre en remontant jusqu'à 2 minutes en arrière (R). WAV 24 bits dans Musique/Bobine.")
        self._tapes = key("BANDES", lambda: s.open_shelf(not s.shelf_open), "big", 82, "L'étagère : tes enregistrements, à réécouter, exporter ou effacer (B)")
        for w in (key("◀◀", lambda: s.move(-1), "big", 70, "Station d'avant (←)"), self._big, self._rec, key("▶▶", lambda: s.move(1), "big", 70, "Station d'après (→)"), self._tapes): row.add(w)
        GLib.timeout_add(500, self._rec_text); return row

    def _rec_text(self):
        r = self.store.recorder
        self._rec_a.set_markup(f"■ {minutes(r.seconds)}" if r else "<span color='#F97316'>●</span> REC"); self._rec_b.set_text("arrêter et garder" if r else f"part de −{minutes(min(self.store.back, self.store.tape.heard))}"); return True

    def _dial(self):
        s = self.store; col = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=7); row = Gtk.Box(spacing=6); col.add(row)
        self._genre = popkey("", lambda: [(g[0], k == s.genre, lambda k=k: s.choose_genre(k)) for k, g in enumerate(GENRES)], tip="Le genre")
        self._land = popkey("", lambda: [(g[0], k == s.country, lambda k=k: s.choose_country(k)) for k, g in enumerate(COUNTRIES)], tip="Le pays")
        self._stars = key("★ FAVORIS", s.show_stars); self._entry = Gtk.Entry(placeholder_text="nom d'une radio", hexpand=True, width_chars=8, valign=Gtk.Align.START)
        def typed(e):
            if e.get_text() != s.words: s.words = e.get_text(); self._changed()
        self._entry.connect("changed", typed); self._entry.connect("activate", lambda _: (s.find(), self.set_focus(None)))
        self._next = key("", lambda: s.turn(s.page + 1), tip="La suite des stations"); self._next.set_no_show_all(True); self._next.get_child().show()
        for w in (self._genre, self._land, self._stars, self._entry, self._next, key("↻", s.find, tip="Chercher de nouveau")): row.add(w)
        def paint(c, w, h):
            draw.lamp(c, w, h, s.needle, 0.45 + 0.55 * min(1, s.output.peaks[0]) ** 0.5 if s.on_air else 0.1); stars = {x.id for x in s.stars}
            self._glass.show(c, w, h, self.get_scale_factor(), (tuple((x.id, x.name, x.id in stars) for x in s.stations), s.current, s.note), lambda k: draw.glass(k, w, h, s.stations, s.current, s.note, stars))
        def glows(seen=[None]):
            if not self._dragging: s.needle += (s.needle_goal - s.needle) * 0.28
            now = round(s.needle, 4), s.on_air and round(s.output.peaks[0], 2), self._dragging, s.current, s.note, len(s.stars), [x.id for x in s.stations]
            same, seen[0] = now == seen[0], now
            return not same
        def mouse(phase, x, y, w, h):
            if phase == "down": self._press = x, y
            click = abs(x - self._press[0]) < 4; self._dragging = phase != "up" and not click
            if not click: s.needle = min(1, max(0, x / w))
            if phase == "up":
                i = draw.pick(x, y, len(s.stations), w, h, click)
                if i is not None: s.tune(i)
        b = Board(paint, h=122, every=2, when=glows, mouse=mouse, radius=4, border=(0x4A3F37, 1.5), name="Cadran des stations"); b.set_tooltip_text("Clique une station ou glisse l'aiguille"); col.add(b); return col

    # ── l'étagère ──

    def _build_shelf(self):
        s = self.store; top = Gtk.Box(spacing=8); self._count = words("", "discret"); self._shelf.add(top)
        top.add(words("BANDES", "titre")); top.add(self._count); top.pack_end(key("✕", lambda: s.open_shelf(False), tip="Refermer l'étagère (B)"), False, False, 0)
        top.pack_end(key("DOSSIER", self._reveal, tip="Ouvre Musique/Bobine dans le gestionnaire de fichiers"), False, False, 0)
        self._empty = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8, valign=Gtk.Align.CENTER, vexpand=True, margin_start=24, margin_end=24)
        self._empty.add(words("L'étagère est vide.", "gras")); self._empty.add(words("Appuie sur REC pendant une radio : la bande gardée viendra se ranger ici.", "discret", wrap=True, justify=Gtk.Justification.CENTER, max_width_chars=36))
        self._scroll = Gtk.ScrolledWindow(hscrollbar_policy=Gtk.PolicyType.NEVER, vexpand=True); self._list = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10, margin_bottom=6); self._scroll.add(self._list)
        self._shelf.add(self._empty); self._shelf.add(self._scroll)

    def _fill_shelf(self):
        s = self.store; active = s.playing.reel.path if s.playing else None
        self._count.set_text(f"{len(s.reels)} · {size(sum(r.bytes for r in s.reels))}"); self._empty.set_visible(not s.reels); self._scroll.set_visible(bool(s.reels))
        # Une boîte n'est refaite que si quelque chose y change ; les autres restent en place.
        want = {r.path: (r, r.path == active, r.path == active or r.path == s.fresh, r.path in s.waves) for r in s.reels}
        for p, (k, w) in list(self._boxes.items()):
            if want.get(p) != k: w.destroy(); del self._boxes[p]
        for i, (p, k) in enumerate(want.items()):
            if p not in self._boxes: w = self._box(*k[:3]); self._list.add(w); w.show_all(); self._boxes[p] = k, w
            self._list.reorder_child(self._boxes[p][1], i)

    def _box(self, r, on, active):
        s = self.store; box = styled(Gtk.Box(orientation=Gtk.Orientation.VERTICAL), "boite"); lit(box, active, "active"); e = Gtk.EventBox(); e.add(box)
        def at(): return s.playing.position if on and s.playing else 0
        head = Gtk.Box(spacing=10, margin_start=10, margin_end=10, margin_top=9, margin_bottom=5); box.add(head)
        disc = Board(lambda c, w, h: draw.small_reel(c, w, h, at()), 44, 44, 1 if on else 0); disc.set_valign(Gtk.Align.CENTER); head.add(disc); col = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=2, hexpand=True); head.add(col)
        cut = dict(xalign=0, ellipsize=3, max_width_chars=1, hexpand=True); col.add(words(r.station, "gras", **cut)); col.add(words(r.song or "sans titre", "morceau", *([] if r.song else ["sans"]), **cut))
        foot = Gtk.Box(); foot.add(words(f"{r.date.day} {MONTHS[r.date.month - 1]} {r.date:%Y · %H:%M}", "petit")); foot.pack_end(words(minutes(r.seconds), "petit"), False, False, 0); col.add(foot)
        def mouse(phase, x, y, w, h):
            if phase != "down": return
            if not on: s.play_reel(r)
            if s.playing: s.playing.seek(r.seconds * max(0, min(1, x / w)))
        wave = Board(lambda c, w, h: draw.wave(c, s.waves.get(r.path, ()), 0, 0, w, h, w * at() / max(0.1, r.seconds) if on else -1, draw.ORANGE, draw.BLACK), h=26, every=2 if on else 0, mouse=mouse, name="Onde de la bande")
        wave.set_margin_start(10); wave.set_margin_end(10); wave.set_margin_bottom(7); wave.set_tooltip_text("Clique pour écouter à partir de là"); box.add(wave)
        keys = styled(Gtk.Box(spacing=6), "touches"); box.add(keys); play = key("■ ARRÊTER" if on else "▶ ÉCOUTER", lambda: s.play_reel(r), width=96); lit(play, on); keys.add(play)
        keys.add(popkey("EXPORTER", lambda: [("WAV · copie exacte…", False, lambda: s.export(r, "wav")), ("M4A · plus léger…", False, lambda: s.export(r, "m4a"))], tip="Copier la bande où tu veux"))
        keys.pack_end(key("EFFACER", lambda: s.trash(r), tip="Met la bande à la corbeille : elle reste récupérable"), False, False, 0)
        # Clic droit : montrer le fichier. Glisser la boîte : le donner à une autre app.
        def menu(_, v):
            if v.type != Gdk.EventType.BUTTON_PRESS or v.button != 3: return False
            m = Gtk.Menu(attach_widget=e); i = Gtk.MenuItem(label="Montrer dans le dossier"); i.connect("activate", lambda _: self._reveal(r.path)); m.add(i); m.show_all(); m.popup_at_pointer(v); return True
        e.connect("button-press-event", menu); e.drag_source_set(Gdk.ModifierType.BUTTON1_MASK, [], Gdk.DragAction.COPY); e.drag_source_add_uri_targets()
        e.connect("drag-data-get", lambda _w, _c, data, _i, _t: data.set_uris([GLib.filename_to_uri(r.path, None)])); e.get_accessible().set_name(f"{r.station}, {r.song}, {minutes(r.seconds)}"); return e

    def _reveal(self, path=None):
        folder = self.store.music; os.makedirs(folder, exist_ok=True)
        try:
            bus = Gio.bus_get_sync(Gio.BusType.SESSION, None); f = "ShowItems" if path else "ShowFolders"
            bus.call_sync("org.freedesktop.FileManager1", "/org/freedesktop/FileManager1", "org.freedesktop.FileManager1", f, GLib.Variant("(ass)", ([GLib.filename_to_uri(path or folder, None)], "")), None, Gio.DBusCallFlags.NONE, 3000, None)
        except GLib.Error:
            try: Gio.AppInfo.launch_default_for_uri(GLib.filename_to_uri(folder, None), None)
            except GLib.Error as e: self.store.say(e.message)

    def _ask_export(self, kind, folder, name):
        d = Gtk.FileChooserNative.new("Exporter la bande", self, Gtk.FileChooserAction.SAVE, "Exporter", "Annuler"); d.set_do_overwrite_confirmation(True); d.set_current_folder(folder); d.set_current_name(name)
        f = Gtk.FileFilter(); f.set_name("WAV 24 bits, copie exacte" if kind == "wav" else "M4A, environ dix fois plus léger"); f.add_pattern("*." + kind); d.add_filter(f)
        ok = d.run() == Gtk.ResponseType.ACCEPT; p = d.get_filename(); d.destroy()
        return p if ok else None

    # ── vivre ──

    def _outputs(self):
        s = self.store; names = dict(s.devices); now = names.get(s.standard)
        return [("Sortie d'Ubuntu" + (f" ({now})" if now else ""), not s.wanted, lambda: s.choose_output(""))] + [(n, s.wanted == u, lambda u=u: s.choose_output(u)) for u, n in s.devices]

    def _inhibit(self, on):
        app = self.get_application()
        if self._cookie: app.uninhibit(self._cookie); self._cookie = 0
        if on: self._cookie = app.inhibit(self, Gtk.ApplicationInhibitFlags.SUSPEND, "Enregistrement")

    def _changed(self):
        """Plusieurs changements de suite ne redessinent la façade qu'une fois."""
        if not self._pending: self._pending = GLib.idle_add(self._update)

    def _update(self):
        s = self.store; self._pending = 0; live = s.on or s.playing is not None
        lit(self._device, not s.device); self._device.name("♪ " + (s.device or "aucune sortie")[:22]); self._hush.set_sensitive(s.on)
        self._star.set_sensitive(s.station is not None); lit(self._star, s.starred); self._star.get_child().set_text("★ FAVORI" if s.starred else "☆ FAVORI")
        lit(self._big, live and s.muted); self._big_a.set_text("▶  ÉCOUTER" if not live else "SON COUPÉ" if s.muted else "COUPER LE SON"); self._big_b.set_text("la bande tourne · espace pour rendre le son" if live and s.muted else "espace")
        lit(self._rec, s.recorder is not None); self._rec_text(); lit(self._tapes, s.shelf_open)
        lit(self._genre, not s.starry and not s.words); self._genre.name(GENRES[s.genre][0]); self._land.name(COUNTRIES[s.country][0]); self._land.set_sensitive(s.starry or bool(s.words) or GENRES[s.genre][1] != "soma:"); lit(self._stars, s.starry)
        if self._entry.get_text() != s.words: self._entry.set_text(s.words)
        self._next.set_visible(s.pages > 1); self._next.get_child().set_text(f"{s.page + 1}/{s.pages} ▸")
        if s.shelf_open: self._fill_shelf()
        self._shelf.set_visible(s.shelf_open); self._screen.get_accessible().set_description(", ".join(s.lines)); return False

    def _key(self, _, e):
        s, k = self.store, e.keyval; mods = e.state & (Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.MOD1_MASK | Gdk.ModifierType.SUPER_MASK)
        if mods == Gdk.ModifierType.CONTROL_MASK and k in (Gdk.KEY_q, Gdk.KEY_w): self.close(); return True
        if self._entry.has_focus() and k == Gdk.KEY_Escape: self.set_focus(None); return True
        if mods or isinstance(self.get_focus(), Gtk.Entry) or (self.get_focus() and self.get_focus().get_ancestor(Gtk.Popover)): return False
        act = {Gdk.KEY_space: s.big, Gdk.KEY_r: s.record, Gdk.KEY_R: s.record, Gdk.KEY_b: lambda: s.open_shelf(not s.shelf_open), Gdk.KEY_B: lambda: s.open_shelf(not s.shelf_open),
               Gdk.KEY_Left: lambda: s.move(-1), Gdk.KEY_Right: lambda: s.move(1), Gdk.KEY_Escape: s.stop_reel}.get(k)
        if not act: return False
        # Une touche gardée enfoncée ne compte qu'une fois.
        if self._held != k or k in (Gdk.KEY_Left, Gdk.KEY_Right): act()
        self._held = k; return True

    _held = None

    def do_key_release_event(self, e): self._held = None; return Gtk.ApplicationWindow.do_key_release_event(self, e)


class App(Gtk.Application):
    def __init__(self): super().__init__(application_id=None if "BOBINE_SUPPORT" in os.environ else APP_ID); self.window = None

    def do_startup(self):
        Gtk.Application.do_startup(self); Gtk.Settings.get_default().set_property("gtk-application-prefer-dark-theme", True)
        css = Gtk.CssProvider(); css.load_from_path(os.path.join(os.path.dirname(__file__), "style.css")); Gtk.StyleContext.add_provider_for_screen(Gdk.Screen.get_default(), css, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION)
        for sig in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP): GLib.unix_signal_add(GLib.PRIORITY_HIGH, sig, self._stop)

    def _stop(self): self.quit(); return False

    def do_activate(self):
        if not self.window: self.window = Window(self)
        self.window.present()

    def do_shutdown(self):
        if self.window: self.window.store.quit()             # un enregistrement en cours est gardé
        Gtk.Application.do_shutdown(self)


def run():
    GLib.set_prgname(APP_ID); GLib.set_application_name("Bobine")
    if not Gtk.init_check(sys.argv)[0]: print("Bobine a besoin d'un écran.", file=sys.stderr); return 1
    return App().run([])
