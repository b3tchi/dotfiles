// The laptop session's lock screen: clock and password field.
//
// Stands in for plasma-workspace's module of the same name. KWin's lock screen
// (kscreenlocker_greet) imports it and crashes without it, which leaves a
// locked session that nothing can unlock. The greeter's own screen could not
// unlock either: it answers the PAM prompt from inside the prompt signal and the
// greeter drops that answer. So this item hides that screen and answers itself.
// Cut down from nothing-pmos's lockscreen/ (no PIN, no dial pad); its README has
// the details.
import QtQuick

Item {
    id: root
    // all the greeter asks of the real module
    readonly property bool canSwitchUser: false
    function switchUser() {}

    anchors.fill: parent
    z: 1000

    property bool promptLive: false
    property bool sent: false
    property string pending: ""
    property bool wrong: false

    function answer() {
        if (!promptLive || pending === "") return
        const secret = pending
        pending = ""
        promptLive = false
        sent = true
        authenticator.respond(secret)
    }

    function submit() {
        if (input.text === "" || sent) return
        pending = input.text
        input.text = ""
        wrong = false
        if (promptLive) answer()
        else authenticator.startAuthenticating()
    }

    Connections {
        target: authenticator
        // Never answer inside this signal: that is the drop described above.
        function onPromptForSecretChanged() {
            if (authenticator.promptForSecret === "") return
            root.promptLive = true
            Qt.callLater(root.answer)
        }
        // Failures with no answer outstanding are the fingerprint worker's.
        function onFailed() {
            if (!root.sent) return
            root.sent = false
            root.wrong = true
            Qt.callLater(authenticator.startAuthenticating)
        }
    }

    // Font and colours from quickshell/config/Common/DialogTheme.qml.
    readonly property string themeFont: "Iosevka Nerd Font"
    readonly property string fg: "#FDF6E3"
    readonly property string muted: "#707880"
    readonly property string urgent: "#CB4B16"

    Rectangle { anchors.fill: parent; color: "#000000" }

    Text {
        anchors.bottom: label.top
        anchors.bottomMargin: 40
        anchors.horizontalCenter: parent.horizontalCenter
        color: root.fg
        font.family: root.themeFont
        font.pixelSize: 32
        text: Qt.formatTime(clock.now, "hh:mm")
    }

    Text {
        id: label
        anchors.bottom: input.top
        anchors.bottomMargin: 20
        anchors.horizontalCenter: parent.horizontalCenter
        color: root.wrong ? root.urgent : root.muted
        font.family: root.themeFont
        font.pixelSize: 16
        text: root.sent ? "checking" : root.wrong ? "wrong password" : "password to unlock"
    }

    TextInput {
        id: input
        anchors.centerIn: parent
        width: parent.width * 0.8
        horizontalAlignment: TextInput.AlignHCenter
        color: root.fg
        font.family: root.themeFont
        font.pixelSize: 32
        echoMode: TextInput.Password
        inputMethodHints: Qt.ImhHiddenText | Qt.ImhSensitiveData | Qt.ImhNoAutoUppercase | Qt.ImhNoPredictiveText
        focus: true
        onAccepted: root.submit()
    }

    QtObject { id: clock; property date now: new Date() }
    Timer { interval: 1000; running: true; repeat: true; onTriggered: clock.now = new Date() }

    // The hidden built-in screen takes focus while it starts: keep asking until
    // the field has it, and take it back if it is ever lost.
    Timer {
        interval: 100
        repeat: true
        running: !input.activeFocus
        onTriggered: input.forceActiveFocus()
    }

    // The PAM worker may start after the screen, and a try asked for before that
    // is dropped: ask again until the typed password has a prompt to go to.
    Timer {
        interval: 500
        repeat: true
        running: root.pending !== "" && !root.promptLive && !root.sent
        onTriggered: authenticator.startAuthenticating()
    }

    Component.onCompleted: {
        for (const item of parent.children) {
            if (item !== root) item.visible = false
        }
        input.forceActiveFocus()
    }
}
