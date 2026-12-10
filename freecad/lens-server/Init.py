# Point the Ondsel Lens addon (Mod/OndselLens) at our own Lens server - tdpr's
# lens-lite - instead of the defunct lens.ondsel.com. The addon reads these
# env vars once, when InitGui.py imports its Utils module; FreeCAD runs every
# Mod's Init.py before any InitGui.py. setdefault: a value exported before
# launching FreeCAD wins over these.
import os

os.environ.setdefault("ONDSEL_API_URL", "http://localhost:3030")  # <url>/<endpoint>
os.environ.setdefault("ONDSEL_LENS_URL", "http://localhost:3030/")  # <url>share/<id>
