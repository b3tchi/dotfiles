pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// Is an output's screen on? For pollers that should stop while it is dark:
// the bar's polling fallback and daemon probe (per bar: on(screenName)) and
// the agent census (one per instance: anyOn()).
//
// Screen state is the DRM connector's dpms attribute for the output
// (DSI-1 -> /sys/class/drm/card0-DSI-1/dpms), as spacewar-powerkey reads it.
// Reads are in-process FileView reads, no fork. An output with no such
// connector (xrdp, X11 output names, nested sessions) always counts as on -
// a local panel going dark must not pause an RDP viewer's bar.
Singleton {
    id: power

    readonly property var names: {
        var s = Quickshell.screens, out = []
        for (var i = 0; i < s.length; i++) out.push(s[i].name)
        return out
    }
    // output name -> dpms path, only for outputs that are a DRM connector
    property var paths: ({})
    property var found: ({})
    onNamesChanged: find.running = true

    Process {
        id: find
        running: true
        command: ["sh", "-c", "for n; do for d in /sys/class/drm/card*-\"$n\"; do " +
            "[ -r \"$d/dpms\" ] && { echo \"$n $d/dpms\"; break; }; done; done",
            "sh"].concat(power.names)
        onStarted: power.found = {}
        stdout: SplitParser {
            onRead: data => {
                var i = data.indexOf(" ")
                if (i > 0) power.found[data.slice(0, i)] = data.slice(i + 1).trim()
            }
        }
        onExited: power.paths = power.found
    }

    Variants {
        id: files
        model: Object.keys(power.paths)
        FileView {
            required property string modelData
            path: power.paths[modelData] || ""
            blockAllReads: true
            printErrors: false
        }
    }

    function on(name) {
        if (!power.paths[name]) return true
        var f = files.instances
        for (var i = 0; i < f.length; i++) {
            if (f[i].modelData !== name) continue
            f[i].reload()
            return f[i].text().trim() !== "Off"
        }
        return true
    }
    function anyOn() {
        var n = power.names
        if (n.length === 0) return true
        for (var i = 0; i < n.length; i++) if (on(n[i])) return true
        return false
    }
}
