# Grabwell Hotkeys

**Hotkeys, key remapping and automation for your Mac, in one free app.**

Press a key to open an app, type your address, tile a window or run a script. Turn Caps Lock into a Hyper key, give
the keys on a second keyboard their own jobs, click buttons without the mouse, and record the boring bits once.
Grabwell Hotkeys does it from the menu bar, with a clear editor and no config files to write.

Free and open source. Part of Grabwell Utilities.

## Features

### Hotkeys

- **Any trigger.** Shortcuts, key sequences (⌃K then M), a leader key, taps, double taps and long presses, a modifier
  pressed alone, mouse buttons and scrolling, trackpad and Magic Mouse gestures, typed abbreviations, and events: an
  app opening, the Mac waking, a device connecting, a time of day.
- **Hundreds of actions.** Open apps, files, folders and web pages; press keys; type or paste text; choose a menu item
  in any app; run a shell script, AppleScript, JavaScript or a Shortcut; control volume, brightness, media, Wi-Fi and
  dark mode; show a notice or speak.
- **Only where you want them.** Groups that work in one app or a list of apps, conditions (a display connected, on
  battery, a window title), and modes and layers you switch on and off.
- **Safe to try.** Conflicts are shown as you record, an emergency stop turns everything off, and holding ⇧ while the
  app opens starts it with hotkeys off.

### Keys

- **Remap any key**, for every keyboard or just one: Caps Lock to Escape, swap ⌘ and ⌥ on an external keyboard, turn
  off a key you keep hitting.
- **A Hyper key** from Caps Lock (⌃⌥⇧⌘ in one key), still Escape when tapped alone.
- **Advanced keys:** tap-hold (home-row modifiers, SpaceFN), tap dance, one-shot modifiers, keys pressed together,
  caps word, and virtual keys.

### Find and use them

- **Cheat sheet:** hold ⌘ to see your hotkeys and the app's own shortcuts.
- **Palettes, Run by Name** and a menu of the front app's shortcuts.
- **Key Viewer** and **presenter mode** (your shortcuts on screen while you record or present).

### Windows, text, mouse and more

- **Window management:** halves, thirds, quarters, a grid, snapping by dragging to an edge, saved layouts, moving
  between displays and desktops, keep a window on top.
- **Text expansion:** snippets with fill-in fields, dates, the clipboard, emoji, and import from other tools.
- **Mouse and trackpad:** button and scroll changes, smooth and reversed scrolling, mouse and trackpad gestures, hot
  corners, pointer speed.
- **App and window switcher** with previews, a launcher, and hint letters to jump to any window.
- **Click without the mouse:** letters on every button and link, scrolling with H J K L, and search to click.
- **Macros:** record what you do, or build it step by step with variables, conditions, loops, prompts and waits. Run
  them on a schedule, when a folder changes, when a device connects, from a local web address or from OSC.

### Your setup

- **Profiles** (Work, Gaming…), switched from the menu bar.
- **Backups** every day and before every update, with a Restore window.
- **Sync** your hotkeys between Macs through a file in iCloud Drive or Dropbox.
- **Share** hotkeys as a file; imported hotkeys arrive switched off, with a warning when they run scripts or use your
  keys.
- **Scripting:** the `grabwell-hotkeys` command-line tool, AppleScript, and `grabwell-hotkeys://` links for the
  Shortcuts app and other tools.

## Get started

1. **Install.** Download the dmg from [Releases](https://github.com/grabwell-apps/hotkeys/releases) and drag Grabwell
   Hotkeys to Applications. It isn't signed with an Apple Developer ID, so the first time macOS refuses to open it.
   Open it once, then go to System Settings › Privacy & Security and click **Open Anyway**.
2. **Allow Accessibility.** The welcome window opens the right page in System Settings; turn on Grabwell Hotkeys
   there. Without it the app can't see your shortcuts. On a standard (non-admin) account, macOS asks for an
   administrator's name and password here, and for Applications and Open Anyway (INSTALL.txt in the dmg has a route
   without one for the first two).
3. **Make your first hotkey.** Click +, press the keys in the Shortcut field, and pick what it does. It works at once.
   File › Examples adds ready-made hotkeys you can change.
4. **Explore** Settings for the Hyper key, window snapping, snippets, the cheat sheet and the rest.

Hotkeys stopped working after an update? Settings › Status › **Reset Permissions & Restart**, then allow the app
again. Help › Troubleshooting runs the checks.

## Command line and scripts

Settings › App & Updates › **Install Command-Line Tool** puts `grabwell-hotkeys` in `~/bin`:

```sh
grabwell-hotkeys run "Open Mail"          # run a hotkey by name
grabwell-hotkeys key cmd+shift+4          # press keys
grabwell-hotkeys type "Kind regards"      # type text
grabwell-hotkeys list --json              # every hotkey
grabwell-hotkeys profile Work             # switch profile
grabwell-hotkeys help                     # everything else
```

AppleScript: `tell application "Grabwell Hotkeys" to run hotkey "Open Mail"`. Links:
`open "grabwell-hotkeys://run?name=Open%20Mail"`. Each hotkey has **Run from Elsewhere** with these lines ready to
copy.

## Privacy

Grabwell Hotkeys watches keys, the mouse and the trackpad only to recognise your hotkeys. Nothing you type is stored
or sent anywhere. The app goes online only when you check for updates (automatic checks are off unless you turn them
on) or when one of your own hotkeys opens a page, runs a script or uses the network. The local web server is off
unless you turn it on, and then needs a secret.

## Requirements

macOS 14 or later.

## Build from source

```sh
scripts/build-app.sh             # build/Grabwell Hotkeys.app
scripts/selftest.sh              # unit tests and the app's self-test: simulated keys, nothing on your Mac is touched
```

## Licence

MIT: see [LICENSE](LICENSE). Changes are listed in [CHANGELOG.md](CHANGELOG.md).
