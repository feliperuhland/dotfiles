// Lets one panel open another (the palette's actions, the bar's kernel version)
// without IPC round trips.
pragma Singleton

import Quickshell

Singleton {
    signal toggleOverview
    signal toggleNotifications(var screen)
    signal actNotification(var notification)
    signal openFeed // the notification the bar's feed is showing
    signal toggleStats(var screen)
    signal toggleCalendar(var screen)
    signal toggleClaude(var screen)
    signal showClaude(string where)

    // a claude session's window or, when no window title names its container,
    // the claude panel on that session
    function goToClaude(where) {
        if (!SystemStatus.focusSession(where))
            showClaude(where);
    }
}
