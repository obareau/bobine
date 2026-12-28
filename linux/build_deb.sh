#!/bin/bash
# Bobine — construit le paquet Ubuntu, sans rien d'autre que dpkg-deb et Python.
#   bash linux/build_deb.sh            → build/bobine_<version>_all.deb
#   bash linux/build_deb.sh --install  → l'installe aussi (demande le mot de passe)
set -euo pipefail
umask 022

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD="$HERE/../build"
ID=io.github.obareau.Bobine
VERSION="$(sed -n 's/^VERSION = "\(.*\)"/\1/p' "$HERE/bobine/__init__.py")"
mkdir -p "$BUILD"
BUILD="$(cd "$BUILD" && pwd)"
DEB="$BUILD/bobine_${VERSION}_all.deb"
ROOT="$(mktemp -d)"
trap 'rm -rf "$ROOT"' EXIT

echo "▸ fichiers"
install -Dm644 -t "$ROOT/usr/share/bobine/bobine" "$HERE"/bobine/*.py "$HERE/bobine/style.css"
install -Dm644 -t "$ROOT/usr/share/applications" "$HERE/$ID.desktop"
install -Dm644 "$HERE/../LICENSE" "$ROOT/usr/share/doc/bobine/copyright"
install -d "$ROOT/usr/bin" "$ROOT/DEBIAN"
# Un petit fichier de départ plutôt que « python3 -m » : le dossier courant ne peut pas se glisser dans les imports.
printf 'import runpy\n\nrunpy.run_module("bobine", run_name="__main__")\n' > "$ROOT/usr/share/bobine/lance.py"
printf '#!/bin/sh\nexec /usr/bin/python3 -B /usr/share/bobine/lance.py "$@"\n' > "$ROOT/usr/bin/bobine"
chmod 755 "$ROOT/usr/bin/bobine" "$ROOT"

echo "▸ icône"
for s in 48 64 128 256 512; do
    d="$ROOT/usr/share/icons/hicolor/${s}x$s/apps"; install -d "$d"
    python3 "$HERE/scripts/make_icon.py" "$s" "$d/$ID.png"
done

echo "▸ paquet"
cat > "$ROOT/DEBIAN/control" <<CONTROL
Package: bobine
Version: $VERSION
Section: sound
Priority: optional
Architecture: all
Installed-Size: $(du -sk "$ROOT/usr" | cut -f1)
Depends: python3 (>= 3.10), python3-gi, python3-gi-cairo, gir1.2-gtk-3.0, python3-numpy, ffmpeg, libpulse0, pulseaudio-utils, ca-certificates, fonts-dejavu-mono | fonts-dejavu-core
Recommends: python3-icu, gvfs
Maintainer: obareau <obareau@users.noreply.github.com>
Homepage: https://github.com/obareau/bobine
Description: magnéto à bande qui joue les radios du monde
 Joue les radios de SomaFM et de Radio Browser, garde toujours les deux
 dernières minutes entendues, et enregistre en remontant avant l'appui.
CONTROL
dpkg-deb --root-owner-group --build "$ROOT" "$DEB" >/dev/null
echo "✓ $DEB"

if [[ "${1:-}" == "--install" ]]; then sudo apt install --reinstall -y "$DEB"; fi
