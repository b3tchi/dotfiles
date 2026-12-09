pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// Is the session's screen locked? For pollers that should stop behind the
// lock screen (the agent census). KWin's screen locker on the session bus:
// org.freedesktop.ScreenSaver, as kwi3-phone-session's lock-watch follows
// it. One GetActive call at start, then one long-running `gdbus monitor`
// whose ActiveChanged signals flip `locked` - event-driven, no polling.
// No locker on the bus (i3, sway, no gdbus) -> never locked.
Singleton {
    id: lock

    property bool locked: false

    readonly property var bus: ["--session", "--dest", "org.freedesktop.ScreenSaver",
                                "--object-path", "/ScreenSaver"]

    Process {
        id: query
        running: true
        command: ["gdbus", "call"].concat(lock.bus)
            .concat(["--method", "org.freedesktop.ScreenSaver.GetActive"])
        stdout: SplitParser { onRead: data => lock.locked = data.trim() === "(true,)" }
    }
    Process {
        id: monitor
        running: true
        command: ["gdbus", "monitor"].concat(lock.bus)
        stdout: SplitParser {
            onRead: data => {
                if (data.indexOf("ActiveChanged") < 0) return
                if (data.indexOf("true") >= 0) lock.locked = true
                else if (data.indexOf("false") >= 0) lock.locked = false
            }
        }
        // The bus went away (KWin restart) or gdbus is missing: try again
        // later, re-reading the state, rather than spinning.
        onExited: { lock.locked = false; retry.restart() }
    }
    Timer {
        id: retry
        interval: 30000
        onTriggered: { query.running = true; monitor.running = true }
    }
}
