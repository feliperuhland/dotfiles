// One notification: its icon, then app, summary and body. Used by toasts and
// history.
import QtQuick

Item {
    id: card
    property var notification: null
    readonly property string app: notification ? notification.appName || "notification" : ""
    implicitHeight: Math.max(icon.height, texts.implicitHeight)

    NotificationIcon {
        id: icon
        y: 2
        width: 32
        height: 32
        notification: card.notification
    }

    Column {
        id: texts
        x: icon.width + 12
        width: card.width - x
        spacing: 4

        Text {
            width: texts.width
            elide: Text.ElideRight
            textFormat: Text.PlainText
            text: card.app
            font.family: Settings.font
            font.pixelSize: 11
            color: Settings.muted
        }
        Text {
            width: texts.width
            wrapMode: Text.Wrap
            maximumLineCount: 2
            elide: Text.ElideRight
            textFormat: Text.PlainText
            text: card.notification ? card.notification.summary : ""
            font.family: Settings.font
            font.pixelSize: 13
            font.bold: true
            color: Settings.fg
        }
        Text {
            visible: text !== ""
            width: texts.width
            wrapMode: Text.Wrap
            maximumLineCount: 4
            elide: Text.ElideRight
            textFormat: Text.PlainText
            text: card.notification ? card.notification.body : ""
            font.family: Settings.font
            font.pixelSize: 12
            color: Settings.fg
        }
    }
}
