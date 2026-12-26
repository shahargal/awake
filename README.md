# Awake

A small macOS menu-bar app that keeps the Mac awake, optionally with the lid closed.

The design and behavior follow [KeepingYouAwake](https://github.com/newmarcel/KeepingYouAwake) by Marcel Dierkes
(MIT). Awake is a Swift rewrite that builds with the Command Line Tools alone.

The look of the control panel is adapted from Burnrate by Tom Weiss (MIT, © 2026 Tom Weiss): its panel shell, its
capsule pickers and its keep-awake button.

## Install

Needs macOS 13 or later and the Command Line Tools (no Xcode).

```sh
make install   # builds, signs ad hoc and copies to /Applications/Awake.app
make test
```

Quit and reopen a running Awake to pick up a new build. It does not update itself.

## First launch

On first launch Awake opens a welcome window. To get it back, open Awake again (Finder, Spotlight, Raycast or
`open -a Awake`), or pick "Welcome…" in the control panel. It shows each item's status, updated while it is open:

| Item | What you can do |
| --- | --- |
| Menu-bar icon | When hidden: "Move Icon Right" (behind the notch only) and "Open Menu Bar Settings". |
| Lid-closed permission | When missing: the sudoers rule, a "Copy" button and `dots apply --with-sudo`. |
| Start at login | Switch. |
| Keep awake with lid closed | Switch, unavailable until the lid-closed permission is installed. |
| Battery threshold | Off, 10%, 20%, 30% or 50%. |

## Icon not showing?

Awake also opens the welcome window by itself when, a few seconds after launch, its icon is not on screen.

- **The menu bar is full and the cup is behind the notch.** macOS draws no icons left of the notch, even when there
  is free space there. Click "Move Icon Right", which pushes another icon off instead, or turn off other items in
  Menu Bar settings.
- **macOS is hiding the icon.** Click "Open Menu Bar Settings" and turn on Awake under Menu Bar › Allow in the Menu
  Bar (macOS 26).

If your menu bar hides itself, the cup shows when you move the pointer to the top of the screen.

To see what Awake found:

```sh
log show --last 10m --predicate 'process == "Awake" && subsystem == "com.ofirgall.awake"'
```

## Use

- Left-click the cup: start or stop, for the default duration.
- Right-click or Ctrl-click: the control panel under the cup. A click outside it, Escape or another click on the cup
  closes it.
- A full cup means Awake is active.

The panel shows the state and the time left, and has a Start/Stop button. Picking a duration makes it the default for
a left-click, and restarts a running activation with it. Below are the settings, "Welcome…" and "Quit". The panel is
violet while Awake is off and green while it is on. If the cup is behind the notch, the panel opens in the top-right
corner of the screen.

| Setting | Effect |
| --- | --- |
| Allow display sleep | The display may sleep, the system does not. |
| Keep awake with lid closed | See below. |
| Battery threshold | On battery at or below this charge, Awake stops and refuses to start. |
| Keep awake while agents work | Another program may renew. See "Command line". |
| Start at login | Registers Awake as a login item. |

Nothing lasts longer than 12 hours, and the battery threshold is 20% unless you change it.

## Command line

The app's own binary controls the running app, and opens it if needed:

```sh
awake=/Applications/Awake.app/Contents/MacOS/Awake
$awake on --for 4h     # or 90s, 30m; without --for: the default duration
$awake off             # also turns "agents" off
$awake toggle
$awake agents          # allow renewals
$awake renew           # keep awake 5 minutes more; never shortens an activation started by hand
$awake status --json
```

A refused command prints why and exits with 1. `renew` works only while "agents" is on and does not open Awake. The
renewing program runs it about once a minute while there is work: when the work ends or the program dies, the Mac may
sleep again within 5 minutes. After 12 hours of renewals without a pause, Awake refuses more until there is one.

Commands reach the app as a distributed notification, so programs of the same user can send them, web pages cannot.
The app writes its state to `~/Library/Application Support/Awake/state.json` for others to read. The file can outlive
a crash, so check that its `pid` runs.

To test the battery threshold: `open -a Awake --args --fake-battery 15`.

## Lid-closed mode

Idle-sleep prevention (`caffeinate`) does not stop a Mac from sleeping when the lid closes. With "keep awake with lid
closed" on, an activation also runs `pmset -a disablesleep 1`, and sets it back to `0` when the activation ends.

> **Warning:** a closed MacBook that stays awake, for example in a bag, can get very hot and drain its battery. Set a
> battery threshold, and stop Awake before you pack the Mac.

`pmset` needs root. Awake calls it with `sudo -n`, which works only with this rule in `/etc/sudoers.d/awake-pmset`
(replace `<user>` with your user name). It allows these two commands and nothing else:

```
<user> ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1
```

Edit it with `sudo visudo -f /etc/sudoers.d/awake-pmset`, which refuses a broken rule. Without the rule Awake shows an
error and keeps the Mac awake only while the lid is open.

Awake restores system sleep when an activation ends, when you quit it and on every launch. If it is killed with
`kill -9` or the Mac panics, sleep stays disabled until the next launch. To check and fix it by hand:

```sh
pmset -g | grep SleepDisabled    # no output or 0 is normal
sudo pmset -a disablesleep 0
```
