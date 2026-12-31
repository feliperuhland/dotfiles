// A month under the clock, opened by a click on it or the palette's
// "calendar". Weeks start on Monday and show their ISO number. h j k l move
// the day left, down, up and right, into the next or previous month past an
// edge; H/L a month, K/J a year, t today, q or Esc closes. With the mouse:
// click a day, the arrows or wheel for the month, the title for today.
import QtQuick
import Quickshell
import Quickshell.I3
import Quickshell.Io
import Quickshell.Wayland

PanelWindow {
    id: calendarPanel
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
    WlrLayershell.namespace: "qs-calendar"
    implicitWidth: 8 * 34 + 24
    implicitHeight: box.height
    color: "transparent"

    // the day the keys are on; its month is the one shown
    property date cursor: new Date()

    SystemClock {
        id: today
        precision: SystemClock.Hours
    }

    function iso(d) {
        return Qt.formatDate(d, "yyyy-MM-dd");
    }

    // ISO 8601: a week belongs to the year its Thursday is in
    function week(monday) {
        const thursday = new Date(monday.getFullYear(), monday.getMonth(), monday.getDate() + 3);
        const first = new Date(thursday.getFullYear(), 0, 1);
        return Math.floor(Math.round((thursday - first) / 86400000) / 7) + 1;
    }

    // the header, then six weeks: [{text, kind}], kind head, week, day, other
    // (another month's) or today; days also have their date
    readonly property var cells: {
        const year = cursor.getFullYear();
        const month = cursor.getMonth();
        const now = iso(today.date);
        const out = ["wk", "mo", "tu", "we", "th", "fr", "sa", "su"].map(t => ({ text: t, kind: "head" }));
        const lead = (new Date(year, month, 1).getDay() + 6) % 7;
        for (let i = 0; i < 42; i++) {
            const d = new Date(year, month, 1 - lead + i);
            if (i % 7 === 0)
                out.push({ text: String(week(d)), kind: "week" });
            out.push({ text: String(d.getDate()), date: d, kind: iso(d) === now ? "today" : d.getMonth() === month ? "day" : "other" });
        }
        return out;
    }

    function moveDays(days) {
        cursor = new Date(cursor.getFullYear(), cursor.getMonth(), cursor.getDate() + days);
    }

    // the same day there, or the month's last: 01-31 goes to 02-28
    function moveMonths(months) {
        const last = new Date(cursor.getFullYear(), cursor.getMonth() + months + 1, 0);
        cursor = new Date(last.getFullYear(), last.getMonth(), Math.min(cursor.getDate(), last.getDate()));
    }

    function showToday() {
        cursor = new Date(today.date.getFullYear(), today.date.getMonth(), today.date.getDate());
    }

    // on the given screen (the clicked bar's), else the focused output
    function toggle(on) {
        if (visible) {
            visible = false;
            return;
        }
        const name = I3.focusedMonitor ? I3.focusedMonitor.name : "";
        screen = on ?? Quickshell.screens.find(s => s.name === name) ?? Quickshell.screens[0];
        showToday();
        visible = true;
        box.forceActiveFocus();
    }

    Connections {
        target: Panels
        function onToggleCalendar(on) {
            calendarPanel.toggle(on);
        }
    }

    IpcHandler {
        target: "calendar"

        function toggle(): void {
            calendarPanel.toggle(null);
        }
    }

    Rectangle {
        id: box
        width: calendarPanel.implicitWidth
        height: body.implicitHeight + 24
        color: Settings.bg
        border.width: 1
        border.color: Settings.dim
        focus: true

        Keys.onPressed: event => {
            const far = event.modifiers & Qt.ShiftModifier;
            const go = (days, months) => far ? calendarPanel.moveMonths(months) : calendarPanel.moveDays(days);
            if (event.key === Qt.Key_H || event.key === Qt.Key_Left)
                go(-1, -1);
            else if (event.key === Qt.Key_L || event.key === Qt.Key_Right)
                go(1, 1);
            else if (event.key === Qt.Key_K || event.key === Qt.Key_Up)
                go(-7, -12);
            else if (event.key === Qt.Key_J || event.key === Qt.Key_Down)
                go(7, 12);
            else if (event.key === Qt.Key_T)
                calendarPanel.showToday();
            else if (event.key === Qt.Key_Q || event.key === Qt.Key_Escape)
                calendarPanel.visible = false;
            else
                return;
            event.accepted = true;
        }

        MouseArea {
            anchors.fill: parent
            onWheel: wheel => calendarPanel.moveMonths(wheel.angleDelta.y > 0 ? -1 : 1)
        }

        Column {
            id: body
            x: 12
            y: 12
            spacing: 8

            Row {
                Repeater {
                    model: [
                        { text: "‹", span: 1, run: () => calendarPanel.moveMonths(-1) },
                        { text: calendarPanel.iso(calendarPanel.cursor), span: 6, run: () => calendarPanel.showToday() },
                        { text: "›", span: 1, run: () => calendarPanel.moveMonths(1) }
                    ]

                    Rectangle {
                        id: button
                        required property var modelData
                        width: 34 * modelData.span
                        height: 24
                        color: buttonMouse.containsMouse ? Settings.line : "transparent"

                        Text {
                            anchors.centerIn: parent
                            text: button.modelData.text
                            font.family: Settings.font
                            font.pixelSize: 14
                            font.bold: true
                            color: Settings.fg
                        }
                        MouseArea {
                            id: buttonMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: button.modelData.run()
                        }
                    }
                }
            }

            Grid {
                columns: 8

                Repeater {
                    model: calendarPanel.cells

                    Rectangle {
                        id: cell
                        required property var modelData
                        width: 34
                        height: 24
                        readonly property bool picked: modelData.date !== undefined && calendarPanel.iso(modelData.date) === calendarPanel.iso(calendarPanel.cursor)
                        color: modelData.kind === "today" ? Settings.fg : picked || dayMouse.containsMouse ? Settings.line : "transparent"
                        border.width: picked ? 2 : 0
                        border.color: modelData.kind === "today" ? Settings.dim : Settings.fg

                        MouseArea {
                            id: dayMouse
                            anchors.fill: parent
                            enabled: cell.modelData.date !== undefined
                            hoverEnabled: enabled
                            onClicked: calendarPanel.cursor = cell.modelData.date
                        }

                        Text {
                            anchors.centerIn: parent
                            text: cell.modelData.text
                            font.family: Settings.font
                            font.pixelSize: cell.modelData.kind === "week" ? 10 : Settings.fontSize
                            font.bold: cell.modelData.kind === "today"
                            color: ({ today: Settings.bg, day: Settings.fg, head: Settings.muted })[cell.modelData.kind] ?? Settings.dim
                        }
                    }
                }
            }

            Text {
                text: "hjkl day · HL month · JK year · t today"
                font.family: Settings.font
                font.pixelSize: 11
                color: Settings.muted
            }
        }
    }
}
