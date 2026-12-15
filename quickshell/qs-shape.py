#!/usr/bin/env python3
"""qs-shape.py - cut a quickshell window's X bounding shape to rectangles.

    qs-shape.py TITLE

Run by a quickshell window (Process, stdinEnabled) on X11. Every stdin line
is the window's visible part, in window coordinates:

    x y w h[;x y w h...]

and becomes the window's BOUNDING shape; anything outside it is not part of
the window, so the desktop behind shows through. EOF on stdin ends it.

WHY: bare X11 without a compositor (WSL / xrdp sessions run none on purpose,
i3/config.d/wsl.conf) draws a transparent ARGB window as solid BLACK. A
full-screen dialog whose panel is drawn inside a transparent window (Cmdline:
output grows up, dropdown hangs down) is then a black screen with a panel on
it. Same technique as qs-region.py / qs-focus-border.py.

When a compositor owns _NET_WM_CM_S<screen> transparency works, so nothing is
cut there (checked on every line: a compositor may come or go).

X intersects the input region with the bounding one, so a press outside the
panel goes to the window behind and never to the dialog. Raw XI2 presses on
the root (no grab, the click is not taken from anybody) are watched instead:
each one outside the shape, while the window is viewable and cut, prints
`outside` on stdout for the dialog to act on. Wheel buttons do not count.

The window is the one titled TITLE whose _NET_WM_PID is this process's parent
(the quickshell that started it), so another session's dialog is never
touched. It may not exist yet (first show maps it after the first line), so a
pending shape is retried for a few seconds.
"""
import os
import select
import struct
import sys

from Xlib import X, Xatom, display, error
from Xlib.ext import shape, xinput

RETRY_S = 0.05       # poll while the window is not found yet
RETRY_FOR_S = 5.0    # give up on a pending shape after this long


def parse(line):
    """'x y w h;x y w h' -> [(x, y, w, h)], or None for a bad line."""
    rects = []
    for part in line.split(';'):
        part = part.strip()
        if not part:
            continue
        try:
            x, y, w, h = (int(round(float(v))) for v in part.split())
        except ValueError:
            return None
        if w > 0 and h > 0:
            rects.append((x, y, w, h))
    return rects


class Shaper:
    def __init__(self, title, pid):
        self.title = title
        self.pid = pid
        self.d = display.Display()
        self.ok = self.d.has_extension('SHAPE')
        scr = self.d.screen()
        self.root = scr.root
        self.cm = self.d.intern_atom('_NET_WM_CM_S%d' % self.d.get_default_screen())
        self.a_pid = self.d.intern_atom('_NET_WM_PID')
        self.a_name = self.d.intern_atom('_NET_WM_NAME')
        self.a_utf8 = self.d.intern_atom('UTF8_STRING')
        self.wid = None
        self.cut = None      # the rectangles the window is cut to, or None
        try:
            self.d.xinput_query_version()
            self.root.xinput_select_events(
                [(xinput.AllMasterDevices, xinput.RawButtonPressMask)])
            self.d.sync()
        except Exception as e:
            print('qs-shape: no XI2, outside clicks not seen: %s' % e, file=sys.stderr)

    def outside_presses(self):
        """Drain the X queue; True if a press landed outside the cut window."""
        hit = False
        while self.d.pending_events():
            ev = self.d.next_event()
            if getattr(ev, 'evtype', None) != xinput.RawButtonPress:
                continue
            # python-xlib leaves raw events undecoded: deviceid CARD16,
            # time CARD32, detail (the button) CARD32
            button = struct.unpack_from('=HII', ev.data)[2]
            if button not in (1, 2, 3) or self.cut is None or self.wid is None:
                continue
            try:
                if self.wid.get_attributes().map_state != X.IsViewable:
                    continue
                q = self.wid.query_pointer()
            except error.XError:
                continue
            if not any(x <= q.win_x < x + w and y <= q.win_y < y + h
                       for x, y, w, h in self.cut):
                hit = True
        return hit

    def composited(self):
        return self.d.get_selection_owner(self.cm) != X.NONE

    def _title_of(self, w):
        p = w.get_full_property(self.a_name, self.a_utf8)
        if p is not None:
            v = p.value
            return v.decode('utf-8', 'replace') if isinstance(v, bytes) else str(v)
        n = w.get_wm_name()
        return n.decode('latin-1') if isinstance(n, bytes) else n

    def _matches(self, w):
        try:
            if self._title_of(w) != self.title:
                return False
            p = w.get_full_property(self.a_pid, Xatom.CARDINAL)
            return p is not None and len(p.value) > 0 and int(p.value[0]) == self.pid
        except error.XError:
            return False

    def find(self):
        """Depth-first over the whole tree: a WM may reparent the client."""
        stack = [self.root]
        while stack:
            w = stack.pop()
            try:
                kids = w.query_tree().children
            except error.XError:
                continue
            for k in kids:
                if self._matches(k):
                    return k
                stack.append(k)
        return None

    def apply(self, rects):
        """True once the shape is set (or nothing needs setting)."""
        if not self.ok:
            return True
        if self.wid is not None and not self._matches(self.wid):
            self.wid = None
        if self.wid is None:
            self.wid = self.find()
            if self.wid is None:
                return False
        try:
            if self.composited() or rects == 'full':
                # back to the plain rectangle the window is
                self.wid.shape_mask(shape.SO.Set, shape.SK.Bounding, 0, 0, X.NONE)
                self.cut = None
            else:
                # >= 1 px must stay: an empty bounding shape makes the
                # window non-viewable (qs-region.py trap 3)
                rs = rects or [(0, 0, 1, 1)]
                self.wid.shape_rectangles(shape.SO.Set, shape.SK.Bounding,
                                          X.Unsorted, 0, 0, rs)
                self.cut = rs
            self.d.sync()
            return True
        except error.XError:
            self.wid = None
            return False


def main():
    if len(sys.argv) != 2:
        print('usage: qs-shape.py TITLE', file=sys.stderr)
        return 2
    try:
        s = Shaper(sys.argv[1], os.getppid())
    except Exception as e:  # no display: nothing to shape, stay quiet
        print('qs-shape: %s' % e, file=sys.stderr)
        for _ in sys.stdin:
            pass
        return 0

    pending, waited = None, 0.0
    fd = sys.stdin.fileno()
    buf = b''
    while True:
        timeout = RETRY_S if pending is not None else None
        # events already read into Xlib's queue do not wake select()
        if s.outside_presses():
            print('outside', flush=True)
        r, _, _ = select.select([fd, s.d.fileno()], [], [], timeout)
        if r and fd not in r:
            continue                                # X events: drained above
        if not r:                                   # retry a pending shape
            waited += RETRY_S
            if s.apply(pending) or waited >= RETRY_FOR_S:
                pending = None
            continue
        chunk = os.read(fd, 65536)
        if not chunk:
            return 0
        buf += chunk
        *lines, buf = buf.split(b'\n')
        for raw in lines:
            line = raw.decode('utf-8', 'replace').strip()
            if not line:
                continue
            rects = 'full' if line == 'full' else parse(line)
            if rects is None:
                print('qs-shape: bad line %r' % line, file=sys.stderr)
                continue
            pending, waited = rects, 0.0
            if s.apply(pending):
                pending = None


if __name__ == '__main__':
    sys.exit(main())
