// Takes over from mako: this shell is the notification server. New ones show
// as toasts top right (critical ones stay until dismissed); every one is kept
// in the $mod+n history until dismissed there. History keys: j/k move, Enter
// runs the notification's default action, d dismisses, D clears all, Esc
// closes; a click acts and a right click dismisses. Opening the history marks everything read.
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.I3
import Quickshell.Wayland
import Quickshell.Services.Notifications

Scope {
    id: root

    // ids seen in the history; the bar's dot counts the rest
    property var seen: ({})
    readonly property var all: server.trackedNotifications.values.slice().reverse()
    property var toasts: []

    function updateUnread() {
        SystemStatus.unreadNotifications = all.filter(n => !seen[n.id]).length;
    }
    onAllChanged: {
        SystemStatus.notifications = all;
        updateUnread();
    }

    function removeToast(n) {
        toasts = toasts.filter(t => t !== n);
    }

    function act(n) {
        // "WHERE is waiting for you", from SystemStatus
        if (n.appName === "claude") {
            history.visible = false;
            Panels.goToClaude(n.summary.replace(/ is waiting for you$/, ""));
            n.dismiss();
            return;
        }
        const action = n.actions.find(a => a.identifier === "default") ?? n.actions[0];
        if (action)
            action.invoke();
        else
            n.dismiss();
    }

    NotificationServer {
        id: server
        keepOnReload: true
        persistenceSupported: true
        bodySupported: true
        bodyMarkupSupported: false
        actionsSupported: true
        imageSupported: true

        onNotification: n => {
            n.tracked = true;
            root.toasts = [n].concat(root.toasts).slice(0, 3);
            n.closed.connect(() => root.removeToast(n));
        }
    }

    // toasts on the output you're on
    PanelWindow {
        id: toastWindow
        visible: root.toasts.length > 0 && !history.visible
        screen: {
            const name = I3.focusedMonitor ? I3.focusedMonitor.name : "";
            return Quickshell.screens.find(s => s.name === name) ?? Quickshell.screens[0];
        }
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
        WlrLayershell.namespace: "qs-toast"
        implicitWidth: 380
        implicitHeight: toastColumn.implicitHeight
        color: "transparent"

        Column {
            id: toastColumn
            width: parent.width
            spacing: 8

            Repeater {
                model: root.toasts

                Rectangle {
                    id: toast
                    required property var modelData
                    readonly property bool critical: modelData.urgency === NotificationUrgency.Critical
                    width: toastColumn.width
                    height: toastBody.implicitHeight + 24
                    color: Settings.bg
                    border.width: 1
                    border.color: critical ? Settings.criticalFg : modelData.appName === "claude" ? Settings.awakeBg : Settings.dim

                    NotificationCard {
                        id: toastBody
                        x: 12
                        y: 12
                        width: parent.width - 24
                        notification: toast.modelData
                    }

                    // expireTimeout is the sender's, in ms: -1 our default, 0 never
                    Timer {
                        running: !toast.critical && toast.modelData.expireTimeout !== 0
                        interval: toast.modelData.expireTimeout > 0 ? toast.modelData.expireTimeout : 6000
                        onTriggered: root.removeToast(toast.modelData)
                    }

                    MouseArea {
                        anchors.fill: parent
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        onClicked: mouse => {
                            if (mouse.button === Qt.LeftButton)
                                root.act(toast.modelData);
                            else
                                root.removeToast(toast.modelData);
                        }
                    }
                }
            }
        }
    }

    PanelWindow {
        id: history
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
        WlrLayershell.namespace: "qs-notifications"
        implicitWidth: 440
        implicitHeight: panel.height
        color: "transparent"

        property int selected: 0

        // on the given screen (the clicked bar's), else the focused output
        function toggle(on) {
            if (visible) {
                visible = false;
                return;
            }
            const name = I3.focusedMonitor ? I3.focusedMonitor.name : "";
            screen = on ?? Quickshell.screens.find(s => s.name === name) ?? Quickshell.screens[0];
            selected = 0;
            visible = true;
            const s = {};
            for (const n of root.all)
                s[n.id] = true;
            root.seen = s;
            root.updateUnread();
            panel.forceActiveFocus();
        }

        Rectangle {
            id: panel
            width: history.implicitWidth
            height: Math.min(list.contentHeight, 600) + head.height + foot.height + 2
            color: Settings.bg
            border.width: 1
            border.color: Settings.dim
            focus: true

            Keys.onPressed: event => {
                const n = root.all.length;
                if (event.key === Qt.Key_J || event.key === Qt.Key_Down) {
                    history.selected = Math.min(history.selected + 1, Math.max(0, n - 1));
                } else if (event.key === Qt.Key_K || event.key === Qt.Key_Up) {
                    history.selected = Math.max(history.selected - 1, 0);
                } else if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && n > 0) {
                    root.act(root.all[history.selected]);
                } else if (event.key === Qt.Key_D && (event.modifiers & Qt.ShiftModifier)) {
                    for (const x of root.all)
                        x.dismiss();
                } else if (event.key === Qt.Key_D && n > 0) {
                    root.all[history.selected].dismiss();
                    history.selected = Math.max(0, Math.min(history.selected, n - 2));
                } else if (event.key === Qt.Key_Escape) {
                    history.visible = false;
                } else {
                    return;
                }
                list.positionViewAtIndex(history.selected, ListView.Contain);
                event.accepted = true;
            }

            Row {
                id: head
                x: 14
                width: parent.width - 28
                height: 40

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - count.width
                    text: "notifications"
                    font.family: Settings.font
                    font.pixelSize: 14
                    font.bold: true
                    color: Settings.fg
                }
                Text {
                    id: count
                    anchors.verticalCenter: parent.verticalCenter
                    text: `${root.all.length}`
                    font.family: Settings.font
                    font.pixelSize: Settings.fontSize
                    color: Settings.muted
                }
            }

            ListView {
                id: list
                y: head.height
                x: 1
                width: parent.width - 2
                height: Math.min(contentHeight, 600)
                clip: true
                model: root.all

                delegate: Rectangle {
                    id: item
                    required property var modelData
                    required property int index
                    width: list.width
                    height: card.implicitHeight + 20
                    color: index === history.selected ? Settings.line : "transparent"

                    NotificationCard {
                        id: card
                        x: 14
                        y: 10
                        width: parent.width - 28
                        notification: item.modelData
                    }

                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        cursorShape: Qt.PointingHandCursor
                        onPositionChanged: history.selected = item.index
                        onClicked: mouse => {
                            if (mouse.button === Qt.LeftButton)
                                root.act(item.modelData);
                            else
                                item.modelData.dismiss();
                        }
                    }
                }
            }

            Text {
                visible: root.all.length === 0
                y: head.height
                x: 14
                text: "all clear"
                font.family: Settings.font
                font.pixelSize: Settings.fontSize
                color: Settings.muted
            }

            Text {
                id: foot
                y: head.height + Math.max(list.height, root.all.length === 0 ? 24 : 0)
                x: 14
                height: 36
                verticalAlignment: Text.AlignVCenter
                text: "j k move · enter act · d dismiss · D clear all · esc"
                font.family: Settings.font
                font.pixelSize: 11
                color: Settings.muted
            }
        }
    }

    IpcHandler {
        target: "notifications"

        function openFeed(): void {
            Panels.openFeed();
        }

        function toggle(): void {
            history.toggle();
        }
    }

    Connections {
        target: Panels
        function onActNotification(n) {
            root.act(n);
        }
        function onToggleNotifications(on) {
            history.toggle(on);
        }
    }
}
