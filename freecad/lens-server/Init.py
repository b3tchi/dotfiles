# Point the Ondsel Lens addon (Mod/OndselLens) at our own Lens server - tdpr's
# lens-lite - instead of the defunct lens.ondsel.com. The addon reads these
# env vars once, when InitGui.py imports its Utils module; FreeCAD runs every
# Mod's Init.py before any InitGui.py. setdefault: a value exported before
# launching FreeCAD wins over these.
import os

os.environ.setdefault("ONDSEL_API_URL", "http://localhost:3030")  # <url>/<endpoint>
os.environ.setdefault("ONDSEL_LENS_URL", "http://localhost:3030/")  # <url>share/<id>

# Distro FreeCAD builds report the git revision as "Unknown"; the addon's
# int(FreeCAD.Version()[3][:5]) then raises and aborts the end of its
# InitGui.py. Revision 0 just means "not Ondsel ES" to its only caller (the
# lens:// URL-handler check). The env vars above are set before this import:
# Utils reads them at import time.
import sys
import FreeCAD

# FreeCAD adds each Mod to sys.path only as it reaches it, so put the addon's
# own dir there first.
_lens_mod = os.path.join(FreeCAD.getUserAppDataDir(), "Mod", "OndselLens")
if os.path.isdir(_lens_mod) and _lens_mod not in sys.path:
    sys.path.append(_lens_mod)
try:
    import Utils
except Exception as _lens_err:  # addon absent or broken: leave it to fail visibly
    FreeCAD.Console.PrintWarning(f"OndselLensServer: addon Utils not patched: {_lens_err}\n")
    Utils = None
if Utils is not None and hasattr(Utils, "get_current_revision_freecad"):
    # Original bound as a default: FreeCAD drops Init.py's globals afterwards.
    def _lens_revision_or_zero(_orig=Utils.get_current_revision_freecad):
        try:
            return _orig()
        except ValueError:
            return 0

    Utils.get_current_revision_freecad = _lens_revision_or_zero
