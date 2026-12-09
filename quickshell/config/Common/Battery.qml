pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// Running on battery? For pollers that back off when unplugged (the agent
// census). The first power supply of type Battery (BAT0 on laptops,
// qcom-battmgr-bat on the phone) is found once; each discharging() is an
// in-process FileView read of its status, no fork. No battery (desktop,
// xrdp-only box) -> never discharging. "Not charging" (full, plugged in)
// counts as mains.
Singleton {
    id: battery

    property string statusPath: ""

    Process {
        running: true
        command: ["sh", "-c", "for d in /sys/class/power_supply/*; do " +
            "[ \"$(cat \"$d/type\" 2>/dev/null)\" = Battery ] && { echo \"$d/status\"; break; }; done"]
        stdout: SplitParser { onRead: data => battery.statusPath = data.trim() }
    }
    FileView {
        id: status
        path: battery.statusPath
        blockAllReads: true
        printErrors: false
    }

    function discharging() {
        if (battery.statusPath === "") return false
        status.reload()
        return status.text().trim() === "Discharging"
    }
}
