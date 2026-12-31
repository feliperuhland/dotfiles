// $mod+d: one search over claude sessions, open windows, apps and actions.
// Prefixes: "c " claude only, "w " windows only, ">" actions only,
// "=" calculator (Enter copies the result). Arrows or ctrl+j/k move, Enter
// runs, Esc closes. The line under the input carries the numbers the quiet
// bar leaves out.
import QtQuick
import Quickshell
import Quickshell.I3
import Quickshell.Io
import Quickshell.Wayland

PanelWindow {
    id: launcher // not palette: inside the list rows that is Item.palette
    visible: false
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
    WlrLayershell.namespace: "qs-palette"
    // no anchors: the compositor centers it
    implicitWidth: 720
    implicitHeight: box.height
    color: "transparent"

    property string query: ""
    property int selected: 0

    function focusedScreen() {
        const name = I3.focusedMonitor ? I3.focusedMonitor.name : "";
        return Quickshell.screens.find(s => s.name === name) ?? Quickshell.screens[0];
    }

    function open() {
        screen = focusedScreen();
        input.text = "";
        selected = 0;
        visible = true;
        input.forceActiveFocus();
    }

    function close() {
        visible = false;
    }

    function toggle() {
        if (visible)
            close();
        else
            open();
    }

    function inTerminal(args) {
        Quickshell.execDetached(["foot", "-e"].concat(args));
    }

    readonly property var actions: [
        { label: "keep awake", meta: SystemStatus.awake ? "on" : "off", run: () => SystemStatus.toggleAwake() },
        { label: SystemStatus.muted ? "unmute" : "mute", meta: `vol ${SystemStatus.volume}%`, run: () => SystemStatus.toggleMute() },
        { label: "network", meta: "nmtui", run: () => inTerminal(["nmtui"]) },
        { label: "updates", meta: `pkg ${SystemStatus.updates}`, run: () => inTerminal(["sh", "-c", "emerge -pvuDN @world; echo; echo press enter; read -r _"]) },
        { label: "notifications", meta: "$mod+n", run: () => Panels.toggleNotifications(null) },
        { label: "claude details", meta: "usage, sessions", run: () => Panels.toggleClaude(null) },
        { label: "info", meta: "stats  $mod+i", run: () => Panels.toggleStats(null) },
        { label: "calendar", meta: "", run: () => Panels.toggleCalendar(null) },
        { label: "overview", meta: "$mod+tab", run: () => Panels.toggleOverview() },
        { label: "lock", meta: "", run: () => SystemStatus.lock() },
        { label: "suspend", meta: "power-sleep", run: () => Quickshell.execDetached([SystemStatus.bin + "power-sleep"]) },
        { label: "hibernate", meta: "power-sleep", run: () => Quickshell.execDetached([SystemStatus.bin + "power-sleep", "hibernate"]) },
        { label: "reload shell", meta: "quickshell", run: () => Quickshell.reload(false) }
    ]

    // [{group, label, meta, tag, hot, run}]; run returns false to stay open
    readonly property var results: {
        let q = query.toLowerCase();
        let only = "";
        for (const [prefix, kind] of [["c ", "claude"], ["w ", "windows"], [">", "actions"]]) {
            if (q.startsWith(prefix)) {
                only = kind;
                q = q.slice(prefix.length);
                break;
            }
        }
        q = q.trim();

        if (query.startsWith("=")) {
            const expr = query.slice(1);
            let value = "";
            if (/^[0-9+\-*/%(). ]+$/.test(expr)) {
                try {
                    const v = Function(`"use strict"; return (${expr});`)();
                    if (typeof v === "number" && isFinite(v))
                        value = String(v);
                } catch (e) {}
            }
            return [{ group: "calculator", label: value || "…", meta: expr, tag: "", hot: false, run: () => {
                if (value)
                    Quickshell.clipboardText = value;
            } }];
        }

        const match = fields => q === "" || fields.some(f => (f || "").toLowerCase().includes(q));
        const out = [];

        if (only === "" || only === "claude")
            for (const s of SystemStatus.claude.sessions || [])
                if (match([s.where, s.id, s.state]))
                    out.push({ group: "claude", label: s.where, meta: SystemStatus.sessionDetail(s), tag: s.state === "waiting" ? `waiting ${SystemStatus.since(s.since)}` : "working", hot: s.state === "waiting", run: () => Panels.goToClaude(s.where) });

        if (only === "" || only === "windows")
            for (const t of ToplevelManager.toplevels.values)
                if (match([t.title, t.appId]))
                    out.push({ group: "windows", label: t.title || t.appId, meta: t.appId, tag: t.activated ? "focused" : "", hot: false, run: () => t.activate() });

        // apps only once you type: the whole list would bury everything else
        if (only === "" && q !== "") {
            const apps = DesktopEntries.applications.values.filter(e => !e.noDisplay && match([e.name, e.genericName, e.keywords.join(" ")]));
            for (const e of apps.slice(0, 30))
                out.push({ group: "apps", label: e.name, meta: e.genericName, tag: "", hot: false, run: () => {
                    if (e.runInTerminal)
                        inTerminal(e.command);
                    else
                        e.execute();
                } });
        }

        if (only === "" || only === "actions")
            for (const a of actions)
                if (match([a.label, a.meta]))
                    out.push({ group: "actions", label: a.label, meta: a.meta, tag: "", hot: false, run: a.run });

        // an action's full name goes first, so Enter runs it and not an app
        const exact = out.findIndex(r => r.group === "actions" && r.label === q);
        if (exact > 0)
            out.unshift(out.splice(exact, 1)[0]);

        return out;
    }

    onResultsChanged: selected = Math.min(selected, Math.max(0, results.length - 1))

    function runSelected() {
        const r = results[selected];
        if (!r)
            return;
        if (r.run() !== false)
            close();
    }

    function move(delta) {
        if (results.length === 0)
            return;
        selected = (selected + delta + results.length) % results.length;
        list.positionViewAtIndex(selected, ListView.Contain);
    }

    IpcHandler {
        target: "palette"

        function toggle(): void {
            launcher.toggle();
        }
    }

    Rectangle {
        id: box
        width: launcher.implicitWidth
        height: column.implicitHeight + 2
        color: Settings.bg
        border.color: Settings.dim
        border.width: 1

        Column {
            id: column
            x: 1
            y: 1
            width: parent.width - 2

            Row {
                width: parent.width
                height: 52
                leftPadding: 16

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "›  "
                    font.family: Settings.font
                    font.pixelSize: 16
                    color: Settings.muted
                }

                TextInput {
                    id: input
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - 60
                    font.family: Settings.font
                    font.pixelSize: 16
                    color: Settings.fg
                    selectionColor: Settings.dim
                    clip: true
                    onTextChanged: {
                        launcher.query = text;
                    }

                    Text {
                        visible: input.text === ""
                        text: "search claude, windows, apps, actions · c  w  >  ="
                        font: input.font
                        color: Settings.dim
                    }

                    Keys.onPressed: event => {
                        const ctrl = event.modifiers & Qt.ControlModifier;
                        if (event.key === Qt.Key_Down || (ctrl && event.key === Qt.Key_J)) {
                            launcher.move(1);
                        } else if (event.key === Qt.Key_Up || (ctrl && event.key === Qt.Key_K)) {
                            launcher.move(-1);
                        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                            launcher.runSelected();
                        } else if (event.key === Qt.Key_Escape) {
                            launcher.close();
                        } else {
                            return;
                        }
                        event.accepted = true;
                    }
                }
            }

            // the numbers the quiet bar leaves out
            Rectangle {
                width: parent.width
                height: 1
                color: Settings.line
            }
            Text {
                width: parent.width
                leftPadding: 16
                rightPadding: 16
                topPadding: 8
                bottomPadding: 8
                wrapMode: Text.Wrap
                font.family: Settings.font
                font.pixelSize: Settings.fontSize
                color: Settings.muted
                text: SystemStatus.stats.map(s => `${s.label} ${s.value}`).concat(SystemStatus.claudeUsage.map(u => `${u.label} ${u.pct}%`)).join("  ·  ")
            }
            Rectangle {
                width: parent.width
                height: 1
                color: Settings.line
            }

            ListView {
                id: list
                width: parent.width
                height: Math.min(contentHeight, 440)
                clip: true
                model: launcher.results
                interactive: true

                delegate: Column {
                    id: row
                    required property var modelData
                    required property int index
                    width: list.width

                    Text {
                        visible: row.index === 0 || launcher.results[row.index - 1].group !== row.modelData.group
                        leftPadding: 16
                        topPadding: 10
                        bottomPadding: 4
                        text: row.modelData.group.toUpperCase()
                        font.family: Settings.font
                        font.pixelSize: 11
                        font.letterSpacing: 1
                        color: Settings.muted
                    }

                    Rectangle {
                        width: parent.width
                        height: 36
                        color: row.index === launcher.selected ? Settings.line : "transparent"

                        Text {
                            anchors.left: parent.left
                            anchors.leftMargin: 16
                            anchors.right: meta.left
                            anchors.rightMargin: 12
                            anchors.verticalCenter: parent.verticalCenter
                            elide: Text.ElideRight
                            text: (row.index === launcher.selected ? "› " : "  ") + row.modelData.label
                            font.family: Settings.font
                            font.pixelSize: 13
                            color: Settings.fg
                        }

                        Row {
                            id: meta
                            anchors.right: parent.right
                            anchors.rightMargin: 16
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 10

                            Text {
                                text: row.modelData.meta || ""
                                font.family: Settings.font
                                font.pixelSize: 12
                                color: Settings.muted
                            }

                            Rectangle {
                                visible: row.modelData.tag !== ""
                                width: tagText.implicitWidth + 12
                                height: 18
                                color: row.modelData.hot ? Settings.awakeBg : "transparent"

                                Text {
                                    id: tagText
                                    anchors.centerIn: parent
                                    text: row.modelData.tag
                                    font.family: Settings.font
                                    font.pixelSize: 12
                                    font.bold: row.modelData.hot
                                    color: Settings.fg
                                }
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                            onClicked: {
                                launcher.selected = row.index;
                                launcher.runSelected();
                            }
                        }
                    }
                }
            }

            Text {
                visible: launcher.results.length === 0
                leftPadding: 16
                topPadding: 12
                bottomPadding: 12
                text: "nothing matches"
                font.family: Settings.font
                font.pixelSize: 13
                color: Settings.muted
            }
        }
    }
}
