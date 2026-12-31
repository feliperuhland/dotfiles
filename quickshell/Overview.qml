// $mod+tab: every sway workspace at once, on the focused output. A workspace
// an output is showing gets a live picture of that output behind its window
// boxes; the others show their layout as boxes (Quickshell 0.3.2 captures
// single windows on Hyprland only, so sway gets output capture). The picture
// is one still frame taken just before the overview appears, so it never
// shows the overview itself.
// Keys: h/l previous/next window, j/k next/previous workspace, 1..9 go to a
// workspace, shift+1..9 send the selected window there, Enter focuses it,
// / filters by title, Esc closes.
import QtQuick
import Quickshell
import Quickshell.I3
import Quickshell.Io
import Quickshell.Wayland

PanelWindow {
    id: overview
    visible: false
    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
    WlrLayershell.namespace: "qs-overview"
    color: "#e60f0f0f"

    // [{num, name, rect, output, windows: [{id, title, appId, rect, focused}]}]
    property var workspaces: []
    property int selected: 0
    property string filter: ""
    property bool filtering: false

    readonly property var windows: {
        const out = [];
        for (const ws of workspaces)
            for (const w of ws.windows)
                if (filter === "" || w.title.toLowerCase().includes(filter.toLowerCase()) || w.appId.toLowerCase().includes(filter.toLowerCase()))
                    out.push(Object.assign({ ws: ws.num }, w));
        return out;
    }
    readonly property var current: windows[selected] ?? null

    function open() {
        const name = I3.focusedMonitor ? I3.focusedMonitor.name : "";
        screen = Quickshell.screens.find(s => s.name === name) ?? Quickshell.screens[0];
        filter = "";
        filtering = false;
        tree.running = true;
    }

    function close() {
        visible = false;
        // drops the tiles and with them their captures
        workspaces = [];
    }

    function toggle() {
        if (visible)
            close();
        else
            open();
    }

    function load(json) {
        const out = [];
        const walk = (node, output, ws) => {
            if (node.type === "output")
                output = node.name;
            if (node.type === "workspace" && node.name !== "__i3_scratch") {
                ws = { num: node.num, name: node.name, rect: node.rect, output: output, windows: [] };
                out.push(ws);
            }
            const children = (node.nodes || []).concat(node.floating_nodes || []);
            if (ws && children.length === 0 && node.type !== "workspace")
                ws.windows.push({ id: node.id, title: node.name || "", appId: node.app_id || (node.window_properties ? node.window_properties.class : "") || "", rect: node.rect, focused: node.focused });
            for (const c of children)
                walk(c, output, ws);
        };
        walk(JSON.parse(json), "", null);
        out.sort((a, b) => a.num - b.num);
        workspaces = out;
        const focused = windows.findIndex(w => w.focused);
        selected = Math.max(0, focused);
        if (visible)
            return;
        // the tiles now ask for their outputs' frames; show once those are in
        show.restart();
    }

    Timer {
        id: show
        interval: 150
        onTriggered: {
            overview.visible = true;
            keys.forceActiveFocus();
        }
    }

    function refresh() {
        tree.running = true;
    }

    function moveWindow(delta) {
        if (windows.length > 0)
            selected = (selected + delta + windows.length) % windows.length;
    }

    function moveWorkspace(delta) {
        if (!current)
            return;
        const nums = [...new Set(windows.map(w => w.ws))];
        const i = nums.indexOf(current.ws);
        const target = nums[(i + delta + nums.length) % nums.length];
        selected = windows.findIndex(w => w.ws === target);
    }

    function focusSelected() {
        if (current)
            I3.dispatch(`[con_id=${current.id}] focus`);
        close();
    }

    // digit keys by position (xkb keycodes 10..18 are 1..9), so shift and
    // the us intl dead keys don't change which workspace you mean
    function digitOf(event) {
        if (event.nativeScanCode >= 10 && event.nativeScanCode <= 18)
            return event.nativeScanCode - 9;
        if (event.key >= Qt.Key_1 && event.key <= Qt.Key_9)
            return event.key - Qt.Key_0;
        return 0;
    }

    Process {
        id: tree
        command: ["swaymsg", "-r", "-t", "get_tree"]
        stdout: StdioCollector {
            onStreamFinished: overview.load(text)
        }
    }

    IpcHandler {
        target: "overview"

        function toggle(): void {
            overview.toggle();
        }
    }

    Connections {
        target: Panels
        function onToggleOverview() {
            overview.toggle();
        }
    }

    Item {
        id: keys
        anchors.fill: parent
        focus: true

        Keys.onPressed: event => {
            if (overview.filtering)
                return;
            const n = overview.digitOf(event);
            if (n > 0 && (event.modifiers & Qt.ShiftModifier)) {
                if (overview.current) {
                    I3.dispatch(`[con_id=${overview.current.id}] move container to workspace number ${n}`);
                    overview.refresh();
                }
            } else if (n > 0) {
                I3.dispatch(`workspace number ${n}`);
                overview.close();
            } else if (event.key === Qt.Key_H || event.key === Qt.Key_Left) {
                overview.moveWindow(-1);
            } else if (event.key === Qt.Key_L || event.key === Qt.Key_Right) {
                overview.moveWindow(1);
            } else if (event.key === Qt.Key_J || event.key === Qt.Key_Down) {
                overview.moveWorkspace(1);
            } else if (event.key === Qt.Key_K || event.key === Qt.Key_Up) {
                overview.moveWorkspace(-1);
            } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                overview.focusSelected();
            } else if (event.key === Qt.Key_Slash) {
                overview.filtering = true;
                filterInput.text = "";
                filterInput.forceActiveFocus();
            } else if (event.key === Qt.Key_Escape) {
                overview.close();
            } else {
                return;
            }
            event.accepted = true;
        }
    }

    Column {
        anchors.fill: parent
        anchors.margins: 48
        spacing: 20

        Row {
            spacing: 24
            height: 24

            Text {
                text: "overview"
                font.family: Settings.font
                font.pixelSize: 16
                font.bold: true
                color: Settings.fg
            }
            Text {
                text: "h l window · j k workspace · 1-9 go · shift+1-9 send · enter focus · / filter · esc"
                font.family: Settings.font
                font.pixelSize: Settings.fontSize
                color: Settings.muted
                anchors.verticalCenter: parent.verticalCenter
            }
            Row {
                visible: overview.filtering || overview.filter !== ""
                spacing: 6
                anchors.verticalCenter: parent.verticalCenter

                Text {
                    text: "/"
                    font.family: Settings.font
                    font.pixelSize: Settings.fontSize
                    color: Settings.fg
                }
                TextInput {
                    id: filterInput
                    width: 240
                    font.family: Settings.font
                    font.pixelSize: Settings.fontSize
                    color: Settings.fg
                    onTextChanged: {
                        overview.filter = text;
                        overview.selected = 0;
                    }
                    Keys.onPressed: event => {
                        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                            overview.focusSelected();
                        } else if (event.key === Qt.Key_Escape) {
                            overview.filtering = false;
                            keys.forceActiveFocus();
                        } else {
                            return;
                        }
                        event.accepted = true;
                    }
                }
            }
        }

        Grid {
            id: grid
            width: parent.width
            columns: overview.workspaces.length > 4 ? 3 : 2
            spacing: 20
            readonly property real tileWidth: (width - spacing * (columns - 1)) / columns
            readonly property int rowCount: Math.max(1, Math.ceil(overview.workspaces.length / columns))
            // tallest a tile's picture may be so every row fits on screen
            readonly property real maxAreaHeight: Math.max(60, (overview.height - 96 - 44 - spacing * (rowCount - 1)) / rowCount - 50)

            Repeater {
                model: overview.workspaces

                Rectangle {
                    id: tile
                    required property var modelData
                    readonly property var i3ws: I3.findWorkspaceByName(modelData.name)
                    readonly property bool shown: i3ws !== null && i3ws.active
                    readonly property bool hasSelection: overview.current !== null && overview.current.ws === modelData.num
                    width: grid.tileWidth
                    height: header.height + 12 + area.height + 12
                    color: Settings.bg
                    border.width: 1
                    border.color: hasSelection ? Settings.fg : Settings.line

                    Text {
                        id: header
                        x: 12
                        y: 10
                        text: `${tile.modelData.name} · ${tile.modelData.windows.length} window${tile.modelData.windows.length === 1 ? "" : "s"}${tile.shown ? " · on " + tile.modelData.output : ""}`
                        font.family: Settings.font
                        font.pixelSize: Settings.fontSize
                        font.bold: tile.hasSelection
                        color: tile.hasSelection ? Settings.fg : Settings.muted
                    }

                    Item {
                        id: area
                        x: 12
                        y: header.y + header.height + 8
                        width: tile.width - 24
                        height: Math.min(width * tile.modelData.rect.height / Math.max(1, tile.modelData.rect.width), grid.maxAreaHeight)
                        readonly property real scale: Math.min(width / Math.max(1, tile.modelData.rect.width), height / Math.max(1, tile.modelData.rect.height))

                        // live picture of the output while it shows this workspace
                        ScreencopyView {
                            width: tile.modelData.rect.width * area.scale
                            height: tile.modelData.rect.height * area.scale
                            visible: tile.shown && hasContent
                            captureSource: tile.shown ? Quickshell.screens.find(s => s.name === tile.modelData.output) ?? null : null
                            live: false
                        }

                        Repeater {
                            model: tile.modelData.windows

                            Rectangle {
                                id: box
                                required property var modelData
                                readonly property bool isSelected: overview.current !== null && overview.current.id === modelData.id
                                readonly property bool waiting: (SystemStatus.claude.sessions || []).some(s => s.state === "waiting" && modelData.title.toLowerCase().includes(s.where.toLowerCase()))
                                x: (modelData.rect.x - tile.modelData.rect.x) * area.scale
                                y: (modelData.rect.y - tile.modelData.rect.y) * area.scale
                                width: modelData.rect.width * area.scale
                                height: modelData.rect.height * area.scale
                                color: tile.shown ? "transparent" : "#141414"
                                opacity: overview.filter === "" || overview.windows.some(w => w.id === modelData.id) ? 1 : 0.3
                                border.width: isSelected ? 2 : 1
                                border.color: isSelected ? Settings.fg : waiting ? Settings.awakeBg : "#3a3a3a"

                                Rectangle {
                                    visible: !tile.shown || box.isSelected
                                    width: parent.width
                                    height: 18
                                    color: box.isSelected ? Settings.fg : "#1c1c1c"

                                    Text {
                                        anchors.fill: parent
                                        anchors.leftMargin: 6
                                        anchors.rightMargin: 6
                                        verticalAlignment: Text.AlignVCenter
                                        elide: Text.ElideRight
                                        text: box.modelData.title || box.modelData.appId
                                        font.family: Settings.font
                                        font.pixelSize: 11
                                        color: box.isSelected ? Settings.bg : Settings.muted
                                    }
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    onClicked: {
                                        overview.selected = overview.windows.findIndex(w => w.id === box.modelData.id);
                                        overview.focusSelected();
                                    }
                                }
                            }
                        }

                        Text {
                            visible: tile.modelData.windows.length === 0
                            anchors.centerIn: parent
                            text: "empty"
                            font.family: Settings.font
                            font.pixelSize: Settings.fontSize
                            color: Settings.dim
                        }
                    }
                }
            }
        }
    }
}
