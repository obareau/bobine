import sys

from . import VERSION

if "--version" in sys.argv: print("Bobine", VERSION); sys.exit()
if "--selftest" in sys.argv:
    from .selftest import run
elif "--selftest-reseau" in sys.argv:
    from .selftest import network as run
else:
    from .ui import run
sys.exit(run())
