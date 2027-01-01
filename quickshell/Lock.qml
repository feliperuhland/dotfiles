// Replaces swaylock: ext-session-lock through WlSessionLock, the password
// checked by PAM with swaylock's own stack (/etc/pam.d/swaylock). It shows a
// clock, the date and counts only (never session names or notification
// text). Lock with `qs ipc call lock lock`; scripts/qs-lock does that, waits
// for `isSecure`, and falls back to swaylock when this shell can't lock.
//
// If Quickshell dies while locked, sway keeps the screen locked and blank:
// switch to a tty (ctrl+alt+F2), log in and run `swaymsg -s
// /run/user/$(id -u)/sway-ipc.*.sock exec quickshell`, then unlock here (or
// `pkill -x quickshell; swaylock` from the tty to use swaylock instead).
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Services.Pam

Scope {
    id: root

    property string password: ""
    property string status: ""
    property bool busy: false

    // The surface below is a component, created once per output while locked:
    // its ids (input) don't exist out here, and using one throws. Each
    // surface empties its own input on this signal.
    signal inputCleared

    function clearInput() {
        password = "";
        inputCleared();
    }

    function lock() {
        if (sessionLock.locked)
            return;
        clearInput();
        status = "";
        busy = false;
        sessionLock.locked = true;
    }

    function submit() {
        if (busy || password === "")
            return;
        busy = true;
        status = "";
        if (!pam.active)
            pam.start();
    }

    PamContext {
        id: pam
        config: "swaylock"

        // pam asks; answer with what was typed (password prompts only)
        onResponseRequiredChanged: {
            if (!responseRequired)
                return;
            respond(root.password);
        }

        onCompleted: result => {
            root.busy = false;
            root.clearInput();
            if (result === PamResult.Success) {
                sessionLock.locked = false;
                SystemStatus.refresh();
            } else {
                root.status = result === PamResult.MaxTries ? "too many tries, wait" : "wrong password";
            }
        }

        onError: err => {
            root.busy = false;
            root.clearInput();
            root.status = "pam error, see journalctl";
        }
    }

    WlSessionLock {
        id: sessionLock

        WlSessionLockSurface {
            id: surface
            color: Settings.bg

            SystemClock {
                id: clock
                precision: SystemClock.Seconds
            }

            Column {
                anchors.centerIn: parent
                spacing: 18

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: Qt.formatDateTime(clock.date, "hh:mm")
                    font.family: Settings.font
                    font.pixelSize: 120
                    font.bold: true
                    color: Settings.fg
                }

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: Qt.formatDateTime(clock.date, "yyyy-MM-dd · dddd").toLowerCase()
                    font.family: Settings.font
                    font.pixelSize: 18
                    color: Settings.muted
                }

                Item {
                    width: 1
                    height: 30
                }

                Rectangle {
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: 360
                    height: 44
                    color: "transparent"
                    border.width: 1
                    border.color: root.status !== "" ? Settings.criticalFg : root.busy ? Settings.muted : Settings.dim

                    TextInput {
                        id: input
                        anchors.fill: parent
                        anchors.leftMargin: 14
                        anchors.rightMargin: 14
                        verticalAlignment: TextInput.AlignVCenter
                        echoMode: TextInput.Password
                        passwordCharacter: "•"
                        font.family: Settings.font
                        font.pixelSize: 16
                        color: Settings.fg
                        focus: true
                        enabled: !root.busy
                        // one-way: input.text -> root.password. A `text:
                        // root.password` binding here would be severed by
                        // this handler's own assignment on the first
                        // keystroke (QML drops a property's binding when
                        // something assigns to it imperatively), so
                        // clearing root.password elsewhere wouldn't clear
                        // what's shown; root.clearInput() does both.
                        onTextChanged: {
                            root.password = text;
                            if (text !== "")
                                root.status = "";
                        }
                        onAccepted: root.submit()
                        Keys.onEscapePressed: input.text = ""

                        Connections {
                            target: root
                            function onInputCleared() {
                                input.text = "";
                            }
                        }

                        Text {
                            visible: input.text === ""
                            anchors.verticalCenter: parent.verticalCenter
                            text: root.busy ? "checking…" : "password"
                            font: input.font
                            color: Settings.dim
                        }
                    }
                }

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: root.status
                    visible: text !== ""
                    font.family: Settings.font
                    font.pixelSize: Settings.fontSize
                    color: Settings.criticalFg
                }

                Item {
                    width: 1
                    height: 20
                }

                // counts only: nothing on the lock screen names what is running
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: {
                        const parts = [];
                        if (SystemStatus.claude.agents > 0)
                            parts.push(`claude ${SystemStatus.claude.agents} running${SystemStatus.claude.waiting > 0 ? ", " + SystemStatus.claude.waiting + " waiting" : ""}`);
                        if (SystemStatus.unreadNotifications > 0)
                            parts.push(`${SystemStatus.unreadNotifications} unread`);
                        if (SystemStatus.hasBattery)
                            parts.push(`bat ${SystemStatus.charging ? "+" : ""}${SystemStatus.batteryPct}%`);
                        if (SystemStatus.awake)
                            parts.push("awake on");
                        return parts.join("  ·  ");
                    }
                    font.family: Settings.font
                    font.pixelSize: Settings.fontSize
                    color: Settings.muted
                }
            }
        }
    }

    IpcHandler {
        target: "lock"

        function lock(): void {
            root.lock();
        }

        // true once sway confirms every output is covered
        function isSecure(): bool {
            return sessionLock.secure;
        }

        function isLocked(): bool {
            return sessionLock.locked;
        }
    }
}
