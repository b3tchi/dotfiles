# Apply the dotfiles FreeCAD theme. Run with FreeCADCmd (installs.cmd does):
#   FreeCADCmd ~/.dotfiles/freecad/apply-theme.py
#
# 1. Writes "Manjaro i3.qss" into FreeCAD's user stylesheet dir: the bundled
#    FreeCAD.qss plus one rule for the system UI font (FreeCAD has no font
#    preference). Regenerated on every run, so it follows FreeCAD upgrades.
# 2. Copies every value of manjaro-i3.cfg (FreeCAD Dark pack + the quickshell
#    DialogTheme palette, StyleSheet = "Manjaro i3.qss") into user.cfg.
#    Value by value: user.cfg is FreeCAD's own file (versioned dir since 1.1,
#    rewritten on exit), so it cannot be a link.
#
# FreeCAD must not be running: it writes its in-memory settings back on exit.
import os
import xml.etree.ElementTree as ET

import FreeCAD as App

HERE = os.path.dirname(os.path.realpath(__file__))
CFG = os.path.join(HERE, "manjaro-i3.cfg")
QSS_NAME = "Manjaro i3.qss"
FONT_FAMILY = os.environ.get("FREECAD_UI_FONT", "Iosevka Nerd Font")
FONT_PX = int(os.environ.get("FREECAD_UI_FONT_PX", "16"))  # kwi3 grid / foot

src = os.path.join(App.getResourceDir(), "Gui", "Stylesheets", "FreeCAD.qss")
dst_dir = os.path.join(App.getUserAppDataDir(), "Gui", "Stylesheets")
os.makedirs(dst_dir, exist_ok=True)
with open(src) as f:
    qss = f.read()
qss += ('\n/* dotfiles freecad dot: system UI font (foot / quickshell) */\n'
        '* { font-family: "%s"; font-size: %dpx; }\n' % (FONT_FAMILY, FONT_PX))
with open(os.path.join(dst_dir, QSS_NAME), "w") as f:
    f.write(qss)

count = 0


def walk(node, path):
    global count
    for c in node:
        if c.tag == "FCParamGroup":
            walk(c, path + [c.get("Name")])
            continue
        g = App.ParamGet("User parameter:" + "/".join(path))
        k, v = c.get("Name"), c.get("Value")
        if c.tag == "FCText":
            g.SetString(k, c.text or "")
        elif c.tag == "FCUInt":
            g.SetUnsigned(k, int(v))
        elif c.tag == "FCInt":
            g.SetInt(k, int(v))
        elif c.tag == "FCBool":
            g.SetBool(k, v == "1")
        elif c.tag == "FCFloat":
            g.SetFloat(k, float(v))
        else:
            continue
        count += 1


walk(ET.parse(CFG).getroot().find("FCParamGroup"), [])  # skip the Root wrapper
App.saveParameter()
print("freecad theme: %d settings, stylesheet %s (%s %dpx)" % (
    count, os.path.join(dst_dir, QSS_NAME), FONT_FAMILY, FONT_PX))
