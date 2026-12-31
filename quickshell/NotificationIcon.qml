// A notification's icon, the first of these that loads: the picture it came
// with, the app's icon, the icon of the installed app with that name; else a
// tile with the app's first letter.
import QtQuick
import Quickshell

Rectangle {
    id: icon
    property var notification: null
    readonly property string app: notification ? notification.appName || "notification" : ""
    property int at: 0 // which source is being tried
    readonly property bool loaded: picture.status === Image.Ready
    color: loaded ? "transparent" : app === "claude" ? Settings.awakeBg : Settings.line

    // Local pictures and theme icons only: a notification must not make this
    // machine fetch an address.
    function local(source) {
        // Quickshell wraps names and paths like this without checking them, and
        // would draw its missing-image pattern
        if (source.startsWith("image://icon/"))
            source = source.slice("image://icon/".length).split("?")[0];
        if (!source)
            return "";
        if (source.startsWith("/"))
            return "file://" + source;
        if (/^(file|image):/.test(source))
            return source;
        return source.includes(":") ? "" : Quickshell.iconPath(source, true);
    }

    readonly property var sources: {
        if (!notification)
            return [];
        // claude has no icon of its own, and a guess could find another app
        const entry = app === "claude" ? null : DesktopEntries.heuristicLookup(app);
        return [notification.image, notification.appIcon, entry ? entry.icon : ""].map(local).filter(s => s !== "");
    }
    onSourcesChanged: at = 0

    Text {
        visible: !icon.loaded
        anchors.centerIn: parent
        textFormat: Text.PlainText
        text: icon.app.charAt(0).toUpperCase()
        font.family: Settings.font
        font.pixelSize: icon.height / 2
        font.bold: true
        color: Settings.fg
    }
    Image {
        id: picture
        anchors.fill: parent
        source: icon.sources[icon.at] ?? ""
        sourceSize.width: 64
        sourceSize.height: 64
        fillMode: Image.PreserveAspectFit
        onStatusChanged: {
            if (status === Image.Error && icon.at < icon.sources.length)
                Qt.callLater(() => icon.at++);
        }
    }
}
