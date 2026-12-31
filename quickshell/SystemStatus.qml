// Everything the bar, palette and lock screen show, in one place. Numbers
// come from the same sources waybar used: /proc, df, the dotfiles scripts
// (claude-usage --json, keep-awake, power-state, weather, euro,
// pending-updates), UPower and
// Pipewire. Not called Status: Quickshell.Services.SystemTray has a type with
// that name, and it wins in any file that imports it (the bar).
pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.I3
import Quickshell.Services.UPower
import Quickshell.Wayland
import Quickshell.Services.Pipewire

Singleton {
    id: root

    readonly property string bin: Quickshell.env("HOME") + "/.local/bin/"

    // claude-usage --json
    property var claude: ({ agents: 0, waiting: 0, sessions: [], five_hour: null, seven_day: null })
    property int cpu: 0
    property int ram: 0
    property int disk: 0
    property int temp: 0
    property string ethIp: ""
    property string wlanSsid: ""
    property bool online: ethIp !== "" || wlanSsid !== ""
    property string weather: ""
    property string euro: ""
    property var updateList: [] // "NAME OLD -> NEW"
    readonly property int updates: updateList.length
    property bool awake: false
    property string powerState: ""
    property string kernel: ""
    property string mode: ""
    property int unreadNotifications: 0
    property var notifications: [] // the ones not dismissed, newest first

    readonly property var battery: UPower.displayDevice
    readonly property bool hasBattery: battery !== null && battery.isLaptopBattery
    readonly property int batteryPct: hasBattery ? Math.round(battery.percentage * 100) : 0
    readonly property bool charging: !UPower.onBattery

    readonly property var sink: Pipewire.defaultAudioSink
    readonly property bool muted: sink !== null && sink.audio !== null && sink.audio.muted
    readonly property int volume: sink !== null && sink.audio !== null ? Math.round(sink.audio.volume * 100) : 0

    // "sleep in 60 min" or "no idle sleep", like keep-awake waybar
    readonly property string idleText: {
        if (awake)
            return "awake on";
        const mins = Settings.idleSleep[powerState];
        return mins === undefined ? "no idle sleep" : `sleep in ${mins} min`;
    }

    readonly property bool batteryLow: hasBattery && !charging && batteryPct < Settings.batteryCritical
    readonly property bool tempHigh: temp >= Settings.tempCritical
    readonly property bool diskFull: disk >= Settings.diskCritical

    // [{key, label, value, bad}]: the numbers the quiet bar leaves out, for the stats
    // dropdown (a line each) and the palette's status line
    readonly property var stats: {
        const s = [
            { key: "cpu", label: "cpu", value: `${cpu}%` },
            { key: "ram", label: "ram", value: `${ram}%` },
            { key: "disk", label: "disk", value: `${disk}%`, bad: diskFull },
            { key: "temp", label: "temp", value: `${temp}°C`, bad: tempHigh }
        ];
        if (hasBattery)
            s.push({ key: "bat", label: "bat", value: `${charging ? "+" : ""}${batteryPct}%`, bad: batteryLow });
        s.push({ key: "vol", label: "vol", value: muted ? "muted" : `${volume}%` });
        if (ethIp)
            s.push({ key: "eth", label: "eth", value: ethIp });
        if (wlanSsid)
            s.push({ key: "wlan", label: "wlan", value: wlanSsid });
        if (!online)
            s.push({ key: "net", label: "net", value: "offline", bad: true });
        // these two scripts print "LABEL VALUE"
        for (const [key, text] of [["weather", weather], ["euro", euro]])
            if (text)
                s.push({ key: key, label: text.split(" ")[0], value: text.split(" ").slice(1).join(" ") });
        if (updates > 0)
            s.push({ key: "pkg", label: "pkg", value: String(updates) });
        s.push({ key: "idle", label: "idle", value: idleText });
        // open: a click on the line opens the claude panel
        s.push({ key: "claude", label: "claude", value: `${claude.agents} running, ${claude.waiting} waiting`, open: true });
        return s;
    }

    // Every device and program with sound, [{group, node, current}]: current
    // marks the default device. For the stats dropdown's mixer.
    readonly property var sound: {
        const all = Pipewire.nodes.values.filter(n => n.audio !== null);
        const row = (group, current) => n => ({ group: group, node: n, current: n === current });
        return all.filter(n => n.isSink && !n.isStream).map(row("outputs", Pipewire.defaultAudioSink))
            .concat(all.filter(n => !n.isSink && !n.isStream).map(row("inputs", Pipewire.defaultAudioSource)))
            .concat(all.filter(n => n.isSink && n.isStream).map(row("programs", null)));
    }

    function soundName(node) {
        const p = node.properties || {};
        const program = p["application.name"] || node.description || node.name;
        if (!node.isStream)
            return node.description || node.nickname || node.name;
        return p["media.name"] && p["media.name"] !== program ? `${program}: ${p["media.name"]}` : program;
    }

    // 0 to 1; louder than 100% (the volume keys can) is only ever lowered
    function setVolume(node, volume) {
        if (node && node.ready && node.audio)
            node.audio.volume = Math.round(Math.max(0, Math.min(Math.max(1, node.audio.volume), volume)) * 100) / 100;
    }
    function changeVolume(node, delta) {
        if (node && node.audio && (delta < 0 || node.audio.volume < 1))
            setVolume(node, Math.min(node.audio.volume + delta, delta > 0 ? 1 : Infinity));
    }
    function toggleNodeMute(node) {
        if (node && node.ready && node.audio)
            node.audio.muted = !node.audio.muted;
    }
    function useDevice(node) {
        if (!node || node.isStream)
            return;
        if (node.isSink)
            Pipewire.preferredDefaultAudioSink = node;
        else
            Pipewire.preferredDefaultAudioSource = node;
    }

    // More about one stat, [[name, value]]. The ones scriptStats lists come
    // from scripts/stats-detail instead.
    readonly property var scriptStats: ({
        cpu: [], ram: [], disk: [], temp: [],
        eth: [Settings.ethInterface],
        wlan: [Settings.wlanInterface]
    })
    function statDetail(key) {
        const time = secs => since(Math.round(secs / 60));
        switch (key) {
        case "bat": {
            const d = [["power", charging ? "plugged in" : "on battery"]];
            if (!charging && battery.timeToEmpty > 0)
                d.push(["empty in", time(battery.timeToEmpty)]);
            if (charging && battery.timeToFull > 0)
                d.push(["full in", time(battery.timeToFull)]);
            if (battery.changeRate)
                d.push(["rate", `${Math.abs(battery.changeRate).toFixed(1)} W`]);
            return d;
        }
        case "net":
            return [["ethernet", "no address"], ["wifi", "not connected"]];
        case "weather":
            return [["source", "open-meteo.com"], ["refreshed", "every 15 min"]];
        case "euro":
            return [["source", "frankfurter.dev"], ["refreshed", "every 5 min"]];
        case "pkg":
            return updateList.slice(0, 10).map(l => [l.split(" ")[0], l.split(" ").pop()]).concat(updateList.length > 10 ? [["and more", String(updateList.length - 10)]] : []);
        case "idle":
            return [["keep awake", awake ? "on" : "off"], ["power state", powerState || "unknown"]];
        case "claude":
            return claudeUsage.map(u => [u.label, `${u.pct}%, resets ${Qt.formatDateTime(new Date(u.resets * 1000), "yyyy-MM-dd hh:mm")} (in ${time(Math.max(0, u.resets - Date.now() / 1000))})`])
                .concat((claude.sessions || []).map(s => [s.where, `${s.state} ${since(s.since)}`]));
        }
        return [];
    }

    // the usage windows there are numbers for, [{label, pct, resets}]
    readonly property var claudeUsage: [["5h", claude.five_hour], ["7d", claude.seven_day]]
        .filter(([, w]) => w).map(([label, w]) => ({ label: label, pct: usagePct(w), resets: w.resets_at }))

    function since(mins) {
        if (mins >= 1440)
            return `${Math.floor(mins / 1440)}d${Math.floor(mins % 1440 / 60)}h`;
        return mins >= 60 ? `${Math.floor(mins / 60)}h${String(mins % 60).padStart(2, "0")}m` : `${mins}m`;
    }

    // why a session waits (claude-hook's word for it) and its short id
    function sessionDetail(s) {
        const [why, tool] = (s.reason || "").split(":");
        const text = {
            permission: tool ? `needs permission for ${tool}` : "needs permission",
            question: "asked you a question",
            done: "finished its turn",
            failed: "stopped on an error",
            new: "new, no prompt yet"
        }[why];
        return (text ? text + " · " : "") + s.id.slice(0, 8);
    }

    // the first window whose title names the session's container
    function focusSession(where) {
        const w = where.toLowerCase();
        const t = ToplevelManager.toplevels.values.find(t => (t.title || "").toLowerCase().includes(w));
        if (t)
            t.activate();
        return !!t;
    }

    function usagePct(w) {
        return w ? Math.floor(w.used_percentage) : -1;
    }

    function run(args) {
        Quickshell.execDetached(args);
    }

    function toggleAwake() {
        awakeToggle.running = true;
    }

    function toggleMute() {
        if (sink !== null && sink.audio !== null)
            sink.audio.muted = !sink.audio.muted;
    }

    function lock() {
        run([bin + "qs-lock"]);
    }

    function refresh() {
        fast.running = true;
        claudeProc.running = true;
        awakeProc.running = true;
    }

    // binds the default sink so its volume and mute are live
    PwObjectTracker {
        objects: [root.sink]
    }

    // the sway mode ("resize", the system mode, ...), "" in default
    I3IpcListener {
        subscriptions: ["mode"]
        onIpcEvent: event => {
            // the reply to the subscription arrives here too, without a change
            const change = JSON.parse(event.data).change;
            if (change !== undefined)
                root.mode = change === "default" ? "" : change;
        }
    }

    // cpu from two /proc/stat samples, ram from meminfo, temp from coretemp
    property var lastCpu: null
    Process {
        id: fast
        command: ["sh", "-c", `head -1 /proc/stat; grep -E '^(MemTotal|MemAvailable):' /proc/meminfo; cat ${Settings.tempGlob} 2>/dev/null | head -1`]
        stdout: StdioCollector {
            onStreamFinished: {
                const lines = text.trim().split("\n");
                const t = lines[0].split(/\s+/).slice(1).map(Number);
                const idle = t[3] + t[4];
                const total = t.reduce((a, b) => a + b, 0);
                if (root.lastCpu !== null && total > root.lastCpu.total)
                    root.cpu = Math.round(100 * (1 - (idle - root.lastCpu.idle) / (total - root.lastCpu.total)));
                root.lastCpu = { idle: idle, total: total };
                const kb = name => Number((lines.find(l => l.startsWith(name)) || "0 0").split(/\s+/)[1]);
                const memTotal = kb("MemTotal:");
                if (memTotal > 0)
                    root.ram = Math.round(100 * (1 - kb("MemAvailable:") / memTotal));
                if (lines.length > 3)
                    root.temp = Math.round(Number(lines[3]) / 1000);
            }
        }
    }
    Timer {
        interval: 3000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: fast.running = true
    }

    Process {
        id: claudeProc
        command: [root.bin + "claude-usage", "--json"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    root.claude = JSON.parse(text);
                } catch (e) {}
            }
        }
    }
    Timer {
        interval: 5000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: claudeProc.running = true
    }

    // keep-awake status (exit code) and the power state, for idleText
    Process {
        id: awakeProc
        command: ["sh", "-c", `${root.bin}keep-awake status && echo on || echo off; ${root.bin}power-state`]
        stdout: StdioCollector {
            onStreamFinished: {
                const lines = text.trim().split("\n");
                root.awake = lines[0] === "on";
                root.powerState = lines[1] || "";
            }
        }
    }
    Timer {
        interval: 30000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: awakeProc.running = true
    }
    Process {
        id: awakeToggle
        command: [root.bin + "keep-awake", "toggle"]
        onExited: awakeProc.running = true
    }

    // the running kernel, which only a reboot changes
    Process {
        running: true
        command: ["uname", "-r"]
        stdout: StdioCollector {
            onStreamFinished: root.kernel = text.trim()
        }
    }

    Process {
        id: diskProc
        command: ["df", "--output=pcent", "/"]
        stdout: StdioCollector {
            onStreamFinished: root.disk = parseInt(text.trim().split("\n").pop()) || 0
        }
    }
    Timer {
        interval: 60000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: diskProc.running = true
    }

    // eth: its IPv4 address; wlan: the SSID nmcli reports as active
    Process {
        id: netProc
        command: ["sh", "-c", `printf 'eth=%s\\nwlan=%s\\n' "$(ip -o -4 addr show dev ${Settings.ethInterface} 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | head -1)" "$(nmcli -t -f active,ssid dev wifi 2>/dev/null | awk -F: '$1 == "yes" {print $2; exit}')"`]
        stdout: StdioCollector {
            onStreamFinished: {
                const value = key => ((text.split("\n").find(l => l.startsWith(key + "=")) || "").slice(key.length + 1)).trim();
                root.ethIp = value("eth");
                root.wlanSsid = value("wlan");
            }
        }
    }
    Timer {
        interval: 10000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: netProc.running = true
    }

    Process {
        id: weatherProc
        command: [root.bin + "weather"].concat(Settings.weather)
        stdout: StdioCollector {
            onStreamFinished: root.weather = text.trim()
        }
    }
    Timer {
        interval: 900000
        running: Settings.weather.length === 3
        repeat: true
        triggeredOnStart: true
        onTriggered: weatherProc.running = true
    }

    Process {
        id: euroProc
        command: [root.bin + "euro"]
        stdout: StdioCollector {
            onStreamFinished: root.euro = text.trim()
        }
    }
    Timer {
        interval: 300000
        running: Settings.euro
        repeat: true
        triggeredOnStart: true
        onTriggered: euroProc.running = true
    }

    Process {
        id: updatesProc
        command: ["sh", "-c", `${root.bin}pending-updates 2>/dev/null`]
        stdout: StdioCollector {
            onStreamFinished: root.updateList = text.trim().split("\n").filter(l => l !== "")
        }
    }
    Timer {
        interval: 1800000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: updatesProc.running = true
    }

    // A session that starts waiting posts a notification (to this shell's own
    // notification server), once per wait.
    property var notifiedWaiting: ({})
    onClaudeChanged: {
        const now = {};
        for (const s of claude.sessions || []) {
            if (s.state !== "waiting")
                continue;
            now[s.id] = true;
            if (!notifiedWaiting[s.id])
                run(["notify-send", "-a", "claude", `${s.where} is waiting for you`, "$mod+d, then c, to see every session"]);
        }
        notifiedWaiting = now;
    }

    IpcHandler {
        target: "status"

        // keep-awake calls this after a toggle, as it signalled waybar
        function refresh(): void {
            root.refresh();
        }
    }
}
