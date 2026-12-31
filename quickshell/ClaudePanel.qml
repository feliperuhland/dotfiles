// Claude Code details: usage with reset times and a row per session, waiting
// ones first, with why each waits. Opens from the bar's "claude N waiting",
// the claude lines of the stats dropdown and the palette's "claude details".
// Click a session, or j/k and Enter, to focus its window; Esc closes.
import QtQuick
import Quickshell
import Quickshell.I3
import Quickshell.Io
import Quickshell.Wayland

PanelWindow {
    id: claudePanel
    visible: false
    anchors {
        top: true
        right: true
    }
    margins {
        top: 8
        right: 8
    }
    // takes no space, but stays below the bar's
    exclusionMode: ExclusionMode.Normal
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
    WlrLayershell.namespace: "qs-claude"
    implicitWidth: 440
    implicitHeight: box.height
    color: "transparent"

    property int selected: 0
    // tracks the selected session's identity, not just its index: if one
    // session ends and another starts in the same refresh (sessions.length
    // unchanged), clamping the index alone would leave `selected` pointing
    // at an unrelated session.
    property string selectedWhere: ""
    property string message: ""
    readonly property var sessions: SystemStatus.claude.sessions || []
    onSelectedChanged: selectedWhere = (sessions[selected] && sessions[selected].where) || ""
    onSessionsChanged: {
        const at = selectedWhere ? sessions.findIndex(s => s.where === selectedWhere) : -1;
        selected = at >= 0 ? at : Math.min(selected, Math.max(0, sessions.length - 1));
    }

    readonly property var windows: [
        { label: "5h", usage: SystemStatus.claude.five_hour },
        { label: "7d", usage: SystemStatus.claude.seven_day }
    ].filter(w => w.usage)

    // on the given screen (the clicked bar's), else the focused output
    function toggle(on) {
        if (visible) {
            visible = false;
            return;
        }
        const name = I3.focusedMonitor ? I3.focusedMonitor.name : "";
        screen = on ?? Quickshell.screens.find(s => s.name === name) ?? Quickshell.screens[0];
        selected = 0;
        message = "";
        visible = true;
        box.forceActiveFocus();
    }

    function go(index) {
        const s = sessions[index];
        if (!s)
            return;
        selected = index;
        if (SystemStatus.focusSession(s.where))
            visible = false;
        else
            message = `no window title mentions ${s.where}`;
    }

    Connections {
        target: Panels
        function onToggleClaude(on) {
            claudePanel.toggle(on);
        }
        function onShowClaude(where) {
            if (!claudePanel.visible)
                claudePanel.toggle(null);
            const at = claudePanel.sessions.findIndex(s => s.where === where);
            if (at >= 0) {
                claudePanel.selected = at;
                claudePanel.message = `no window title mentions ${where}`;
            }
        }
    }

    IpcHandler {
        target: "claude"

        function toggle(): void {
            claudePanel.toggle(null);
        }
    }

    Rectangle {
        id: box
        width: claudePanel.implicitWidth
        height: body.implicitHeight + 24
        color: Settings.bg
        border.width: 1
        border.color: Settings.dim
        focus: true

        Keys.onPressed: event => {
            if (event.key === Qt.Key_J || event.key === Qt.Key_Down)
                claudePanel.selected = Math.min(claudePanel.selected + 1, Math.max(0, claudePanel.sessions.length - 1));
            else if (event.key === Qt.Key_K || event.key === Qt.Key_Up)
                claudePanel.selected = Math.max(claudePanel.selected - 1, 0);
            else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
                claudePanel.go(claudePanel.selected);
            else if (event.key === Qt.Key_Escape)
                claudePanel.visible = false;
            else
                return;
            event.accepted = true;
        }

        Column {
            id: body
            x: 12
            y: 12
            width: parent.width - 24
            spacing: 8

            Item {
                width: body.width
                height: 18

                Text {
                    text: "claude"
                    font.family: Settings.font
                    font.pixelSize: 14
                    font.bold: true
                    color: Settings.fg
                }
                Text {
                    anchors.right: parent.right
                    text: `${SystemStatus.claude.agents} running · ${SystemStatus.claude.waiting} waiting`
                    font.family: Settings.font
                    font.pixelSize: Settings.fontSize
                    color: Settings.muted
                }
            }

            Repeater {
                model: claudePanel.windows

                Item {
                    id: usageRow
                    required property var modelData
                    readonly property int pct: SystemStatus.usagePct(modelData.usage)
                    width: body.width
                    height: 26

                    Text {
                        text: `${usageRow.modelData.label} ${usageRow.pct}%`
                        font.family: Settings.font
                        font.pixelSize: Settings.fontSize
                        color: Settings.fg
                    }
                    Text {
                        anchors.right: parent.right
                        text: "resets " + Qt.formatDateTime(new Date(usageRow.modelData.usage.resets_at * 1000), "yyyy-MM-dd hh:mm")
                        font.family: Settings.font
                        font.pixelSize: Settings.fontSize
                        color: Settings.muted
                    }
                    Rectangle {
                        anchors.bottom: parent.bottom
                        width: parent.width
                        height: 4
                        color: Settings.line

                        Rectangle {
                            width: parent.width * Math.min(100, usageRow.pct) / 100
                            height: parent.height
                            color: usageRow.pct >= Settings.claudeUsageHigh ? Settings.criticalFg : Settings.fg
                        }
                    }
                }
            }

            Column {
                id: rows
                width: body.width

                Repeater {
                    model: claudePanel.sessions

                    Rectangle {
                        id: session
                        required property var modelData
                        required property int index
                        readonly property bool waiting: modelData.state === "waiting"
                        width: rows.width
                        height: 44
                        color: index === claudePanel.selected ? Settings.line : "transparent"

                        Text {
                            id: place
                            x: 8
                            y: 6
                            width: parent.width - tag.width - 28
                            elide: Text.ElideRight
                            textFormat: Text.PlainText
                            text: session.modelData.where
                            font.family: Settings.font
                            font.pixelSize: 13
                            color: Settings.fg
                        }
                        Text {
                            x: 8
                            y: 24
                            width: place.width
                            elide: Text.ElideRight
                            textFormat: Text.PlainText
                            text: SystemStatus.sessionDetail(session.modelData)
                            font.family: Settings.font
                            font.pixelSize: 11
                            color: Settings.muted
                        }
                        Rectangle {
                            id: tag
                            anchors.right: parent.right
                            anchors.rightMargin: 8
                            anchors.verticalCenter: parent.verticalCenter
                            width: tagText.implicitWidth + 12
                            height: 18
                            color: session.waiting ? Settings.awakeBg : "transparent"

                            Text {
                                id: tagText
                                anchors.centerIn: parent
                                text: `${session.modelData.state} ${SystemStatus.since(session.modelData.since)}`
                                font.family: Settings.font
                                font.pixelSize: Settings.fontSize
                                font.bold: session.waiting
                                color: session.waiting ? Settings.fg : Settings.muted
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onPositionChanged: claudePanel.selected = session.index
                            onClicked: claudePanel.go(session.index)
                        }
                    }
                }
            }

            Text {
                visible: text !== ""
                width: body.width
                wrapMode: Text.Wrap
                textFormat: Text.PlainText
                text: claudePanel.message !== "" ? claudePanel.message : claudePanel.sessions.length === 0 ? "no sessions running" : ""
                font.family: Settings.font
                font.pixelSize: Settings.fontSize
                color: Settings.muted
            }
        }
    }
}
