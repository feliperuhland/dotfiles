// $mod+i, or a click on the kernel version: a dropdown under it with one line
// per number the quiet bar leaves out (SystemStatus.stats). The line you are on
// is open and shows more about it. Two modes, like vim:
//   normal  j/k, gg, G move; Enter or l acts on the line (vol: sound mode,
//           claude: its panel, idle: keep awake, eth/wlan: nmtui, pkg: the
//           list); on vol, + - m change the output; q or Esc closes
//   sound   j/k, gg, G pick a device or program; h/l or - + volume, m mute,
//           Enter makes a device the default; Esc back, q closes
// Mouse: click a line to open it; in the mixer click a name to use it, the bar
// to set the volume, the number to mute, or scroll.
import QtQuick
import Quickshell
import Quickshell.I3
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Services.Pipewire

PanelWindow {
    id: statsPanel
    visible: false
    anchors {
        top: true
        left: true
    }
    margins {
        top: 4
        left: 4
    }
    // takes no space, but stays below the bar's
    exclusionMode: ExclusionMode.Normal
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
    WlrLayershell.namespace: "qs-stats"
    implicitWidth: 420
    implicitHeight: box.height
    color: "transparent"

    // the open line's key, "" for none; by key because lines come and go
    property string openKey: ""
    // stats-detail answers by key, kept so a line reopens without a gap
    property var answers: ({})
    readonly property var details: SystemStatus.scriptStats[openKey] ? answers[openKey] ?? [["loading", ""]] : SystemStatus.statDetail(openKey)

    // sound mode, and the device or program it is on
    property bool inSound: false
    property int soundAt: 0
    readonly property var soundRow: SystemStatus.sound[Math.min(soundAt, SystemStatus.sound.length - 1)] ?? null
    // volume, mute and names are only live for nodes something tracks
    PwObjectTracker {
        objects: statsPanel.visible ? SystemStatus.sound.map(r => r.node) : []
    }

    // what Enter does on a line, for the hint at the bottom
    readonly property var actions: ({
        vol: "mixer", idle: "keep awake", eth: "nmtui", wlan: "nmtui", net: "nmtui",
        pkg: "full list", claude: "sessions"
    })

    function act() {
        if (openKey === "vol") {
            soundAt = Math.max(0, SystemStatus.sound.findIndex(r => r.current));
            inSound = SystemStatus.sound.length > 0;
        } else if (openKey === "idle") {
            SystemStatus.toggleAwake();
        } else if (openKey === "claude") {
            openClaude();
        } else if (actions[openKey]) {
            visible = false;
            SystemStatus.run(["foot", "-e"].concat(openKey === "pkg" ? ["sh", "-c", "emerge -pvuDN @world | less"] : ["nmtui"]));
        }
    }

    // delta is Infinity for G, -Infinity for gg
    function move(delta) {
        if (inSound) {
            soundAt = Math.max(0, Math.min(SystemStatus.sound.length - 1, soundAt + delta));
            return;
        }
        const keys = SystemStatus.stats.map(s => s.key);
        const at = keys.indexOf(openKey);
        openKey = keys[at < 0 ? (delta === 1 || delta === -Infinity ? 0 : keys.length - 1) : Math.max(0, Math.min(keys.length - 1, at + delta))];
    }

    function openClaude() {
        const on = screen;
        visible = false;
        Panels.toggleClaude(on);
    }

    // one question at a time; if the line changed meanwhile, ask again after
    function ask() {
        const args = SystemStatus.scriptStats[openKey];
        if (!visible || !args || detail.running)
            return;
        detail.asked = openKey;
        // through sh, so a missing or failing script says so instead of
        // leaving the line loading
        detail.command = ["sh", "-c", `if [ ! -x "$0" ]; then printf '%s\\nstats-detail is not installed\\trun dotfiles\\n' "$1"; else "$0" "$@" || printf '%s\\nstats-detail failed\\t\\n' "$1"; fi`, SystemStatus.bin + "stats-detail", openKey].concat(args);
        detail.running = true;
    }
    onOpenKeyChanged: {
        inSound = false;
        ask();
    }

    Process {
        id: detail
        property string asked: ""
        stdout: StdioCollector {
            onStreamFinished: {
                const rows = text.trim().split("\n");
                const key = rows.shift();
                if (key)
                    statsPanel.answers = Object.assign({}, statsPanel.answers, { [key]: rows.map(r => r.split("\t")) });
            }
        }
        onExited: {
            if (asked !== statsPanel.openKey)
                Qt.callLater(statsPanel.ask);
        }
    }
    Timer {
        interval: 3000
        repeat: true
        running: statsPanel.visible
        onTriggered: statsPanel.ask()
    }

    // on the given screen (the clicked bar's), else the focused output
    function toggle(on) {
        if (visible) {
            visible = false;
            return;
        }
        const name = I3.focusedMonitor ? I3.focusedMonitor.name : "";
        screen = on ?? Quickshell.screens.find(s => s.name === name) ?? Quickshell.screens[0];
        openKey = "";
        inSound = false;
        visible = true;
        box.forceActiveFocus();
    }

    Connections {
        target: Panels
        function onToggleStats(on) {
            statsPanel.toggle(on);
        }
    }

    IpcHandler {
        target: "stats"

        function toggle(): void {
            statsPanel.toggle(null);
        }
    }

    Rectangle {
        id: box
        width: statsPanel.implicitWidth
        height: lines.implicitHeight + 16 + hint.height
        color: Settings.bg
        border.width: 1
        border.color: Settings.dim
        focus: true

        property bool afterG: false // a first g, waiting for the second
        Keys.onPressed: event => {
            const key = event.key;
            // the keys that also type something: by text, for any layout
            const text = event.text;
            const inSound = statsPanel.inSound;
            if (key === Qt.Key_Shift)
                return;
            const second = afterG;
            afterG = false;
            // what + - m act on: the picked row, or the output from the vol line
            const node = inSound ? statsPanel.soundRow?.node : statsPanel.openKey === "vol" ? SystemStatus.sink : null;

            if (text === "j" || key === Qt.Key_Down)
                statsPanel.move(1);
            else if (text === "k" || key === Qt.Key_Up)
                statsPanel.move(-1);
            else if (key === Qt.Key_G && (event.modifiers & Qt.ShiftModifier))
                statsPanel.move(Infinity);
            else if (text === "g" && second)
                statsPanel.move(-Infinity);
            else if (text === "g")
                afterG = true;
            else if (text === "q")
                statsPanel.visible = false;
            else if (key === Qt.Key_Escape && inSound)
                statsPanel.inSound = false;
            else if (key === Qt.Key_Escape)
                statsPanel.visible = false;
            else if (text === "m")
                SystemStatus.toggleNodeMute(node);
            else if (text === "+" || text === "=" || inSound && (text === "l" || key === Qt.Key_Right))
                SystemStatus.changeVolume(node, 0.05);
            else if (text === "-" || inSound && (text === "h" || key === Qt.Key_Left))
                SystemStatus.changeVolume(node, -0.05);
            else if ((key === Qt.Key_Return || key === Qt.Key_Enter) && inSound)
                SystemStatus.useDevice(node);
            else if (key === Qt.Key_Return || key === Qt.Key_Enter || text === "l" || key === Qt.Key_Right)
                statsPanel.act();
            else
                return;
            event.accepted = true;
        }

        // the mode and its keys, like vim's last line
        Text {
            id: hint
            x: 16
            anchors.bottom: parent.bottom
            width: parent.width - 32
            height: 26
            verticalAlignment: Text.AlignVCenter
            elide: Text.ElideRight
            text: {
                if (statsPanel.inSound)
                    return "SOUND  jk pick · hl volume · m mute · enter use · esc";
                const enter = statsPanel.actions[statsPanel.openKey];
                return "NORMAL  jk move" + (enter ? ` · enter ${enter}` : "") + (statsPanel.openKey === "vol" ? " · +- m" : "") + " · q close";
            }
            font.family: Settings.font
            font.pixelSize: 11
            color: Settings.muted
        }

        Column {
            id: lines
            x: 12
            y: 8
            width: parent.width - 24

            Repeater {
                model: SystemStatus.stats

                Column {
                    id: line
                    required property var modelData
                    readonly property bool expanded: modelData.key === statsPanel.openKey
                    width: lines.width

                    Rectangle {
                        width: parent.width
                        height: 22
                        color: line.expanded || lineMouse.containsMouse ? Settings.line : "transparent"

                        // opens and closes the line; the claude ones go to
                        // the claude panel, which has their details
                        MouseArea {
                            id: lineMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (line.modelData.open)
                                    statsPanel.openClaude();
                                else
                                    statsPanel.openKey = line.expanded ? "" : line.modelData.key;
                            }
                        }

                        Text {
                            id: name
                            x: 4
                            anchors.verticalCenter: parent.verticalCenter
                            text: (line.expanded ? "▾ " : "▸ ") + line.modelData.label
                            font.family: Settings.font
                            font.pixelSize: Settings.fontSize
                            color: line.expanded ? Settings.fg : Settings.muted
                        }
                        Text {
                            anchors.left: name.right
                            anchors.leftMargin: 12
                            anchors.right: parent.right
                            anchors.rightMargin: 4
                            anchors.verticalCenter: parent.verticalCenter
                            horizontalAlignment: Text.AlignRight
                            elide: Text.ElideRight
                            text: line.modelData.value
                            font.family: Settings.font
                            font.pixelSize: Settings.fontSize
                            font.bold: line.modelData.bad === true
                            color: line.modelData.bad ? Settings.criticalFg : Settings.fg
                        }
                    }

                    Repeater {
                        model: line.expanded ? statsPanel.details : []

                        Item {
                            id: more
                            required property var modelData
                            width: line.width
                            height: 18

                            Text {
                                id: moreName
                                x: 20
                                width: Math.min(implicitWidth, parent.width / 2)
                                anchors.verticalCenter: parent.verticalCenter
                                elide: Text.ElideRight
                                textFormat: Text.PlainText
                                text: more.modelData[0]
                                font.family: Settings.font
                                font.pixelSize: 11
                                color: Settings.muted
                            }
                            Text {
                                anchors.left: moreName.right
                                anchors.leftMargin: 12
                                anchors.right: parent.right
                                anchors.rightMargin: 4
                                anchors.verticalCenter: parent.verticalCenter
                                horizontalAlignment: Text.AlignRight
                                elide: Text.ElideRight
                                textFormat: Text.PlainText
                                text: more.modelData[1] ?? ""
                                font.family: Settings.font
                                font.pixelSize: 11
                                color: Settings.muted
                            }
                        }
                    }

                    // the mixer
                    Repeater {
                        model: line.expanded && line.modelData.key === "vol" ? SystemStatus.sound : []

                        Column {
                            id: channel
                            required property var modelData
                            required property int index
                            readonly property var audio: modelData.node.audio
                            readonly property bool picked: statsPanel.inSound && index === Math.min(statsPanel.soundAt, SystemStatus.sound.length - 1)
                            width: line.width

                            Text {
                                visible: channel.index === 0 || SystemStatus.sound[channel.index - 1]?.group !== channel.modelData.group
                                x: 20
                                topPadding: 6
                                bottomPadding: 2
                                text: channel.modelData.group
                                font.family: Settings.font
                                font.pixelSize: 11
                                color: Settings.dim
                            }

                            Rectangle {
                                width: parent.width
                                height: 34
                                color: channel.picked ? Settings.line : "transparent"

                                // the one the keys act on
                                Rectangle {
                                    visible: channel.picked
                                    width: 4
                                    height: parent.height
                                    color: Settings.fg
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    onClicked: {
                                        statsPanel.soundAt = channel.index;
                                        statsPanel.inSound = true;
                                        SystemStatus.useDevice(channel.modelData.node);
                                    }
                                    onWheel: wheel => SystemStatus.changeVolume(channel.modelData.node, wheel.angleDelta.y > 0 ? 0.05 : -0.05)
                                }

                                Text {
                                    x: 20
                                    y: 5
                                    width: parent.width - x - level.width - 20
                                    elide: Text.ElideRight
                                    textFormat: Text.PlainText
                                    text: (channel.picked ? "› " : "  ") + SystemStatus.soundName(channel.modelData.node) + (channel.modelData.current ? " (in use)" : "")
                                    font.family: Settings.font
                                    font.pixelSize: 11
                                    font.bold: channel.picked
                                    color: channel.modelData.current || channel.picked ? Settings.fg : Settings.muted
                                }
                                Text {
                                    id: level
                                    anchors.right: parent.right
                                    anchors.rightMargin: 8
                                    y: 5
                                    text: channel.audio.muted ? "muted" : `${Math.round(channel.audio.volume * 100)}%`
                                    font.family: Settings.font
                                    font.pixelSize: 11
                                    color: Settings.fg

                                    MouseArea {
                                        anchors.fill: parent
                                        anchors.margins: -4
                                        onClicked: SystemStatus.toggleNodeMute(channel.modelData.node)
                                    }
                                }
                                Rectangle {
                                    id: bar
                                    x: 20
                                    y: 24
                                    width: parent.width - 28
                                    height: 4
                                    color: channel.picked ? Settings.bg : Settings.line

                                    Rectangle {
                                        width: parent.width * Math.min(1, channel.audio.volume)
                                        height: parent.height
                                        color: channel.audio.muted ? Settings.dim : Settings.fg
                                    }
                                    MouseArea {
                                        anchors.fill: parent
                                        anchors.margins: -5
                                        onClicked: mouse => SystemStatus.setVolume(channel.modelData.node, (mouse.x - 5) / bar.width)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
