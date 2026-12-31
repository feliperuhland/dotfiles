// The quiet bar: kernel, workspaces and the sway mode on the left; the feed of
// notifications not dismissed yet in the middle; on the right only what needs
// you (each rule in SystemStatus), unread notifications, the tray and the
// clock. The numbers live in the stats dropdown ($mod+i, or click the kernel)
// and the palette's status line ($mod+d).
import QtQuick
import Quickshell
import Quickshell.I3
import Quickshell.Services.Notifications
import Quickshell.Services.SystemTray
import Quickshell.Wayland
import Quickshell.Widgets

Variants {
    id: bars

    // an output is a connector name or, like in sway, "make model serial"
    model: Quickshell.screens.filter(s => Settings.outputs.some(o => o === s.name || (s.model !== "" && o.includes(s.model) && (s.serialNumber === "" || o.includes(s.serialNumber)))))

    PanelWindow {
        id: bar
        required property var modelData
        screen: modelData

        anchors {
            top: true
            left: true
            right: true
        }
        implicitHeight: 26
        color: Settings.bg

        // what needs you, in this order; each shows only while its rule holds
        readonly property var alerts: {
            const a = [];
            const warn = { bg: Settings.awakeBg, fg: Settings.fg };
            const bad = { bg: Settings.criticalBg, fg: Settings.criticalFg };
            if (SystemStatus.claude.waiting > 0)
                a.push(Object.assign({ text: `claude ${SystemStatus.claude.waiting} waiting`, open: true }, warn));
            if (SystemStatus.batteryLow)
                a.push(Object.assign({ text: `bat ${SystemStatus.batteryPct}%` }, bad));
            if (SystemStatus.tempHigh)
                a.push(Object.assign({ text: `temp ${SystemStatus.temp}°C` }, bad));
            if (SystemStatus.diskFull)
                a.push(Object.assign({ text: `disk ${SystemStatus.disk}%` }, bad));
            if (!SystemStatus.online)
                a.push(Object.assign({ text: "offline" }, bad));
            if (SystemStatus.awake)
                a.push(Object.assign({ text: "awake on" }, warn));
            if (SystemStatus.muted)
                a.push({ text: "muted", bg: Settings.line, fg: Settings.fg });
            return a;
        }

        // captures nothing: it only sets up screen capture buffers with a
        // window that is always shown, so the overview's first picture is
        // taken before the overview appears instead of after
        ScreencopyView {
            visible: false
            width: 1
            height: 1
            captureSource: null
        }

        SystemClock {
            id: clock
            precision: SystemClock.Seconds
        }

        Row {
            id: leftSide
            anchors.left: parent.left
            anchors.leftMargin: 4
            anchors.verticalCenter: parent.verticalCenter
            spacing: 0

            Text {
                anchors.verticalCenter: parent.verticalCenter
                leftPadding: 4
                rightPadding: 8
                textFormat: Text.StyledText
                text: `gentoo<font color="${Settings.dim}">|</font>${SystemStatus.kernel}`
                font.family: Settings.font
                font.pixelSize: Settings.fontSize
                color: Settings.fg

                MouseArea {
                    anchors.fill: parent
                    onClicked: Panels.toggleStats(bar.screen)
                }
            }

            Repeater {
                model: I3.workspaces.values.slice().sort((a, b) => a.number - b.number)

                Rectangle {
                    required property var modelData
                    width: label.implicitWidth + 12
                    height: 26
                    color: modelData.urgent ? Settings.criticalBg : "transparent"

                    Text {
                        id: label
                        anchors.centerIn: parent
                        text: parent.modelData.name
                        font.family: Settings.font
                        font.pixelSize: Settings.fontSize
                        font.bold: parent.modelData.urgent
                        color: parent.modelData.urgent ? Settings.criticalFg : parent.modelData.focused ? Settings.fg : Settings.dim
                    }

                    MouseArea {
                        anchors.fill: parent
                        onClicked: parent.modelData.activate()
                    }
                }
            }

            Rectangle {
                visible: SystemStatus.mode !== ""
                width: modeText.implicitWidth + 12
                height: 18
                anchors.verticalCenter: parent.verticalCenter
                color: Settings.fg

                Text {
                    id: modeText
                    anchors.centerIn: parent
                    // the system mode's name is its whole help line: show its first word
                    text: SystemStatus.mode.split(" ")[0]
                    font.family: Settings.font
                    font.pixelSize: Settings.fontSize
                    font.italic: true
                    color: Settings.bg
                }
            }
        }

        // the feed: notifications not dismissed yet, one at a time, newest
        // first. Click acts, right click dismisses, the wheel goes through
        // them, and it holds still under the mouse.
        Item {
            id: feed
            readonly property var items: SystemStatus.notifications
            readonly property var current: items[Math.min(at, items.length - 1)] ?? null
            readonly property bool critical: current !== null && current.urgency === NotificationUrgency.Critical
            property int at: 0
            property var newest: null

            anchors.left: leftSide.right
            anchors.right: rightSide.left
            anchors.leftMargin: 24
            anchors.rightMargin: 24
            height: parent.height
            visible: current !== null && width > 120

            onItemsChanged: {
                if (items.length > 0 && items[0] !== newest) {
                    at = 0;
                    turn.restart();
                }
                newest = items[0] ?? null;
                at = Math.max(0, Math.min(at, items.length - 1));
            }

            function step(by) {
                if (items.length > 0)
                    at = (at + by + items.length) % items.length;
                turn.restart();
            }

            // $mod+Shift+n: every bar has its own feed, so only the one on the
            // focused output answers, or the first when that has no bar
            Connections {
                target: Panels
                function onOpenFeed() {
                    const name = I3.focusedMonitor ? I3.focusedMonitor.name : "";
                    const chosen = bars.model.find(s => s.name === name) ?? bars.model[0];
                    if (chosen.name === bar.screen.name && feed.current !== null)
                        Panels.actNotification(feed.current);
                }
            }

            Timer {
                id: turn
                interval: 8000
                repeat: true
                running: feed.items.length > 1 && !feedMouse.containsMouse
                onTriggered: feed.at = (feed.at + 1) % feed.items.length
            }

            Row {
                id: feedRow
                anchors.centerIn: parent
                spacing: 8

                NotificationIcon {
                    id: feedIcon
                    anchors.verticalCenter: parent.verticalCenter
                    width: 16
                    height: 16
                    notification: feed.current
                }
                Text {
                    id: feedText
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.min(implicitWidth, feed.width - feedIcon.width - feedCount.width - 2 * feedRow.spacing)
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                    text: {
                        const n = feed.current;
                        if (n === null)
                            return "";
                        // one line, whatever the sender put in it
                        return [n.appName, n.summary, n.body].map(t => (t || "").replace(/\s+/g, " ").trim()).filter(t => t !== "").join(" · ");
                    }
                    font.family: Settings.font
                    font.pixelSize: Settings.fontSize
                    color: feed.critical ? Settings.criticalFg : feedMouse.containsMouse ? Settings.fg : Settings.muted
                }
                Text {
                    id: feedCount
                    anchors.verticalCenter: parent.verticalCenter
                    text: feed.items.length > 1 ? `${feed.at + 1}/${feed.items.length}` : ""
                    font.family: Settings.font
                    font.pixelSize: Settings.fontSize
                    color: Settings.dim
                }
            }

            MouseArea {
                id: feedMouse
                anchors.fill: feedRow
                anchors.margins: -4
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                onClicked: mouse => {
                    if (feed.current === null)
                        return;
                    if (mouse.button === Qt.LeftButton)
                        Panels.actNotification(feed.current);
                    else
                        feed.current.dismiss();
                }
                onWheel: wheel => feed.step(wheel.angleDelta.y > 0 ? -1 : 1)
            }
        }

        Row {
            id: rightSide
            anchors.right: parent.right
            anchors.rightMargin: 8
            anchors.verticalCenter: parent.verticalCenter
            spacing: 8

            Repeater {
                model: bar.alerts

                Rectangle {
                    required property var modelData
                    width: alertText.implicitWidth + 12
                    height: 18
                    anchors.verticalCenter: parent.verticalCenter
                    color: modelData.bg

                    Text {
                        id: alertText
                        anchors.centerIn: parent
                        text: parent.modelData.text
                        font.family: Settings.font
                        font.pixelSize: Settings.fontSize
                        font.bold: true
                        color: parent.modelData.fg
                    }

                    // the claude one opens the claude panel
                    MouseArea {
                        anchors.fill: parent
                        enabled: parent.modelData.open === true
                        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: Panels.toggleClaude(bar.screen)
                    }
                }
            }

            Text {
                visible: SystemStatus.unreadNotifications > 0
                anchors.verticalCenter: parent.verticalCenter
                text: `● ${SystemStatus.unreadNotifications}`
                font.family: Settings.font
                font.pixelSize: Settings.fontSize
                color: Settings.fg

                MouseArea {
                    anchors.fill: parent
                    anchors.margins: -4
                    cursorShape: Qt.PointingHandCursor
                    onClicked: Panels.toggleNotifications(bar.screen)
                }
            }

            Repeater {
                model: SystemTray.items

                IconImage {
                    id: trayIcon
                    required property var modelData
                    anchors.verticalCenter: parent.verticalCenter
                    implicitSize: 16
                    source: modelData.icon

                    MouseArea {
                        anchors.fill: parent
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        onClicked: mouse => {
                            const item = trayIcon.modelData;
                            if (mouse.button === Qt.RightButton || item.onlyMenu) {
                                if (item.hasMenu) {
                                    const p = bar.itemPosition(trayIcon);
                                    item.display(bar, p.x, p.y + trayIcon.height);
                                }
                            } else {
                                item.activate();
                            }
                        }
                    }
                }
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: Qt.formatDateTime(clock.date, "yyyy-MM-dd hh:mm:ss")
                font.family: Settings.font
                font.pixelSize: Settings.fontSize
                font.bold: true
                color: Settings.fg

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: Panels.toggleCalendar(bar.screen)
                }
            }
        }
    }
}
