# Changes

## 0.1.1 (26 December 2026)

Fixes from testing on a real Mac.

- **Recording shortcuts:** clicking a Shortcut field records the keys you press again (in 0.1.0 the click stopped it).
- **Settings:** a sidebar instead of tabs, so every page's name shows in full.
- **Add Action…:** the search box takes typing at once.
- **Shortcut options** (left and right keys, extra modifiers, other layouts) go one under another instead of being
  cut off.
- **Press Keys** skips empty key slots and says so when none are chosen; an empty "Run Whatever a Shortcut Does"
  says so too.
- **Schedules** are set again after the clock or time zone changes and after the Mac wakes.
- **Abbreviations** forget what was typed after a 5-second pause, so old letters can't complete one.
- **Install notes:** what a standard (non-admin) account needs an administrator for, and a way round it.

## 0.1.0 (24 December 2026)

The first release.

- **Hotkeys for anything:** shortcuts, sequences, taps, double taps, long presses, modifier-only keys, mouse buttons,
  trackpad and Magic Mouse gestures, typed abbreviations, and events such as an app opening or the Mac waking.
- **Hundreds of actions:** open apps, files and pages, press keys, type or paste text, choose menu items, run shell
  scripts, AppleScript, JavaScript and Shortcuts, control sound, brightness, media and windows.
- **Key remapping:** any key to any other, per keyboard, a Hyper key from Caps Lock, tap-hold, tap dance, one-shot
  modifiers, layers and keys pressed together.
- **Per-app and conditional hotkeys:** groups for apps, app lists, conditions, modes and layers.
- **Find your shortcuts:** a cheat sheet when you hold ⌘, palettes, Run by Name, a key viewer and presenter mode.
- **Windows:** snapping, layouts, moving between displays and desktops, keep on top.
- **Text expansion:** snippets with fill-ins, dates, clipboard and emoji.
- **Mouse and trackpad:** button and scroll changes, gestures, hot corners and pointer settings.
- **Switchers:** an app and window switcher, a launcher and hint letters.
- **Macros:** recorded and built step by step, with variables, conditions, loops, and triggers from schedules,
  devices, folders, a local web server and OSC.
- **Click without the mouse:** hint labels, scrolling with keys and search to click.
- **Profiles, backups and sync** through a file in iCloud Drive or Dropbox.
- **Scripting:** the `grabwell-hotkeys` command-line tool, AppleScript and `grabwell-hotkeys://` links.
- **Help built in:** a searchable guide, troubleshooting checks and fixes, safe import of shared hotkeys.
