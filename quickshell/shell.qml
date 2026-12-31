// Quickshell config for sway, from the dotfiles repo (Draft 2). Started by
// sway (`exec_always quickshell -n`) when local_config.yaml sets
// `shell: quickshell`. Keys go through `qs ipc call TARGET FUNCTION`:
//   palette toggle        $mod+d
//   overview toggle       $mod+tab
//   notifications toggle  $mod+n
//   notifications openFeed  $mod+Shift+n
//   stats toggle          $mod+i
//   calendar toggle       no key: the bar's clock or palette
//   claude toggle         no key: bar, stats dropdown or palette
//   lock lock             qs-lock (swayidle, system mode l)
//   status refresh        keep-awake after a toggle
// See README.md for the pieces and how to get back to waybar.
//@ pragma UseQApplication
import QtQuick
import Quickshell

ShellRoot {
    Bar {}
    CommandPalette {} // not Palette: QtQuick has a type with that name, and it wins
    Overview {}
    StatsPanel {}
    ClaudePanel {}
    CalendarPanel {}
    Notifications {}
    Lock {}
}
