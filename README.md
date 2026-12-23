# Berth

**A fixed-layout overview of your windows and virtual desktops, for macOS and Windows.**

Mission Control and Task View rearrange everything each time you open them. Berth doesn't: every app has its own place, its *berth*, and its windows always appear there with live previews. You find a window by where it lives, not by searching for it.

Free and open source (GPL-3.0). [Türkçe](README.tr.md)

Especially handy if you work on a Windows PC from your Mac through Windows App, or use a Windows keyboard and mouse with your Mac: see [Working on a Windows PC from your Mac](#working-on-a-windows-pc-from-your-mac) and [External keyboards and mice](#external-keyboards-and-mice).

![Berth on macOS: every app in its own place with live previews, the desktop strip at the top (window contents replaced with placeholders for this screenshot)](docs/images/scene.jpg)

Demo, macOS and Windows (window contents replaced with placeholders):

https://github.com/user-attachments/assets/bf3a8d2c-c039-401e-9e49-c861f7b6bb7f

## Features

- **Fixed places.** Pin apps to cells (small, medium or large); the layout stays the same every time. Apps you haven't pinned sit in a row at the bottom. Drag a cell in the scene to reorder your pinned apps, and turn on a setting to scroll down to the windows of the other apps.
- **All desktops at once.** Windows from every virtual desktop and full-screen space, with a strip of desktops at the top.
- **Search.** Start typing to filter windows; matching apps appear in an icon grid under the search box, including apps that aren't running. Enter opens the best match.
- **Keyboard.** Arrow keys move between previews, Enter switches, ⌘1…9 / Ctrl+1…9 jumps to a desktop.
- **Window actions** right on the preview: snap left or right, fill the screen, minimize, close, and on macOS move to the next display.
- **Workspace layouts.** Save where every window is (desktop, position, size) and restore it later, with its own shortcut. Closed apps are launched for you.
- **Many ways to open.** Keyboard shortcut, a hot corner, the menu bar or tray icon, or a three- or four-finger swipe on a Mac trackpad. On Windows, Berth recognizes three-finger touchpad swipes itself, without waiting for Windows' own gestures.
- **One app's windows (Windows).** Swipe down with three fingers, or press Ctrl+Alt+Shift+↓, to see every window of the app in front in a large grid, like App Exposé on the Mac.
- **Dock and taskbar previews.** Hover an icon to see that app's windows on every desktop.
- **A Dock on every display (macOS, optional).** Each monitor gets its own Dock on the edge you choose, showing the apps with windows there. See [below](#a-dock-on-every-display).
- **One display at a time (macOS).** With several monitors, the scene, search and previews show only the windows on the display you're working on; turn it off to see them all.
- **Swap side-by-side windows (macOS).** One key swaps the left and right halves of the screen, stacked windows included; another cycles through the windows on one side.
- **Lid closed, still running (macOS, optional).** Keep a MacBook awake on battery with the lid closed, with or without a monitor, and put it to sleep from the menu bar when you're done.
- **Mac ↔ Windows bridge.** When you're connected to a Windows PC with Microsoft's Windows App (Remote Desktop), swiping up on the Mac trackpad opens Berth on that PC instead, and swiping down shows the windows of the app in front there. Several PCs can connect to one Mac.
- **A mouse without acceleration (macOS, optional).** macOS ties a mouse's speed to an acceleration curve. Berth turns the curve off and gives each external mouse a plain 1–20 speed, so the same hand movement always covers the same distance. Works with Bluetooth LE mice too, which ignore macOS's own settings.
- **Trackpad gestures in one table (macOS).** Choose what three- and four-finger swipes up and down do: the Berth scene, Mission Control, App Exposé or nothing. macOS's own setting is updated to match, including combinations System Settings can't show.
- **Windows-like modifier keys (macOS).** One switch for the built-in keyboard (Control → Globe, Command → Control, Globe → Command) and one per Windows keyboard (Ctrl → ⌘, Windows → ⌥, Alt → ⌃), written to macOS's own Modifier Keys setting. Optionally lifted while Windows App is in front, so Ctrl stays Ctrl on the remote PC.
- **Edge switching (macOS, optional).** Push the pointer against the left or right edge of the screen to move one desktop over, optionally only while holding a modifier key you choose.
- **Windows-like mouse wheel (macOS, optional).** Every notch scrolls a fixed number of lines (3 by default) with a short smooth glide instead of macOS's accelerated wheel, and a fast spin goes further; the trackpad is unchanged.
- **Windows App stays in charge in full screen (macOS).** The macOS Dock and menu bar no longer slide over a full-screen remote desktop, while the hot corner still opens Berth. See [below](#working-on-a-windows-pc-from-your-mac).
- **Private by design.** No account, no analytics, no network unless you turn on the Mac–Windows bridge. See [privacy](store/privacy.md).

<table><tr>
<td width="62%"><img src="docs/images/search.jpg" alt="Typing filters windows and shows matching apps in an icon grid, including apps that are not running"></td>
<td><img src="docs/images/dock-preview.png" alt="Hovering a Dock icon shows that app's windows on every desktop"></td>
</tr></table>

### Dock previews

Hover a Dock icon to see that app's windows on every desktop and full-screen space; click one to go there. The preview also has buttons to hide or quit the app and to remove it from the Dock, without the right-click menu. It works in full-screen apps too: push the pointer to the screen edge, the Dock slides in, and the previews come with it.

<table><tr>
<td><img src="docs/images/dock-desktop.png" alt="Hovering Chrome in the Dock shows its windows on the desktop and in a full-screen space"></td>
<td><img src="docs/images/dock-fullscreen.png" alt="Inside a full-screen app, the Dock slides in from the edge and the preview still appears"></td>
</tr><tr>
<td align="center">On the desktop</td>
<td align="center">Inside a full-screen app</td>
</tr></table>

### A Dock on every display

macOS has one Dock, it moves between displays, and it can't sit on an edge that touches another display. Berth can draw its own instead, one per monitor:

- **Pinned apps on the main display, open windows everywhere.** Other displays list only the apps that have a window there; the dot means there's one on this display.
- **Clicking stays on that display.** It brings forward that display's window and leaves the app's other windows alone; if there isn't one, it opens a new window there.
- **Windows stop above it.** Zoomed and snapped windows are shortened so nothing hides behind the Dock.
- **The rest of what you expect:** hover previews, notification badges, a right-click menu with the app's windows, drag to reorder, and drop an icon outside to remove it.

![Berth's Dock on two displays: pinned and open apps on the main one, only the apps with windows on the second, each previewing its own Chrome windows (window contents replaced with placeholders)](docs/images/berth-dock.png)

The macOS Dock is hidden while this is on and comes back when you quit Berth, or within seconds if Berth ever crashes. Turn it on in Settings > Dock & displays.

<details>
<summary>More screenshots: settings</summary>

| | |
|---|---|
| ![Opening: shortcut, trackpad gesture, hot corner](docs/images/settings-opening.png) | ![Dock & displays: a Dock on every display](docs/images/settings-dock.png) |
| ![Side-by-side windows](docs/images/settings-side-by-side.png) | ![Pinned apps](docs/images/settings-pinned.png) |
| ![Workspace layouts](docs/images/settings-layouts.png) | ![Windows connection](docs/images/settings-windows.png) |
| ![Trackpad gestures](docs/images/settings-trackpad.png) | ![Mouse & keyboard](docs/images/settings-mouse.png) |
| ![Lid & sleep](docs/images/settings-sleep.png) | ![General](docs/images/settings-general.png) |
| ![Permissions](docs/images/settings-permissions.png) |   |

</details>

### On Windows

The same scene on Windows 11, with live DWM thumbnails, the virtual desktop strip and an icon grid for installed apps.

> **Note:** the Windows version works, but it's heavier than the Mac version: opening the scene and searching can feel slow, especially with many windows open. The Mac version gets most of the attention for now; on Windows, Berth is most useful as the other end of the Mac bridge.

![Berth on Windows 11: pinned apps in fixed cells, apps that aren't running shown as empty places (window contents replaced with placeholders for this screenshot)](docs/images/windows-scene.jpg)

![Typing "note" highlights the Notepad window and lists matching installed apps](docs/images/windows-search.jpg)

<details>
<summary>More screenshots: Windows settings</summary>

| | |
|---|---|
| ![Opening](docs/images/windows-settings-opening.png) | ![Pinned apps](docs/images/windows-settings-pinned.png) |
| ![Workspace layouts](docs/images/windows-settings-layouts.png) | ![Mac connection](docs/images/windows-settings-mac.png) |
| ![General](docs/images/windows-settings-general.png) | |

</details>

## Working on a Windows PC from your Mac

If you spend your day in Microsoft's Windows App (Remote Desktop), the Mac tends to get in the way: the Dock and the menu bar slide over the remote desktop, shortcuts land on the wrong keys, and Mac gestures stop at the window. Berth smooths these out. Each one is optional and can be turned off in Settings.

- **The edges belong to Windows.** In full screen, the macOS Dock and menu bar no longer slide in when the pointer touches the bottom or top edge, and Berth's own Dock strip stays away too. The corners stay free, so your hot corner still works.
- **Berth opens over the remote desktop.** A hot corner or shortcut opens the Mac scene even while Windows App is in full screen and holds the keyboard. Berth borrows the keyboard and gives it back when you pick a window.
- **Gestures reach the PC.** With Berth running on the PC as well, swiping up on the Mac trackpad opens Berth there, and swiping down shows the windows of the app in front there. Several PCs can connect to one Mac.
- **Keys work as labeled on each side.** On the Mac, a Windows keyboard gets a Mac layout (Ctrl → ⌘, Windows → ⌥, Alt → ⌃), so Ctrl+C and Ctrl+V are where your fingers expect them. While Windows App is in front the mapping is lifted, and every key reaches Windows as labeled.
- **The mouse wheel is left alone** in Windows App, where Windows already scrolls with its own settings.

## External keyboards and mice

macOS is tuned for Apple's own trackpad and keyboards. Many other mice and keyboards feel slow or wrong out of the box, and several macOS settings don't reach Bluetooth LE devices at all. Berth fills the gaps:

- **One speed for each mouse, no acceleration.** A 1–20 slider like the one on Windows. macOS resets the value when a mouse reconnects or the Mac wakes; Berth puts it back within a second.
- **A wheel that keeps up.** Each notch scrolls a fixed distance with a short smooth glide, like on Windows, and a fast spin goes up to four times further, so you don't have to spin it again and again. The trackpad and Magic Mouse are unchanged.
- **Media keys without fn** on supported keyboards (Microsoft Designer Compact Keyboard for now): volume and play/pause work straight away on the Mac, while in Windows App the F keys stay F keys (F5 in SQL Server Management Studio, for example).
- **Windows keyboards with a Mac layout**, written to macOS's own Modifier Keys setting and applied to Bluetooth LE keyboards as well (tested with Microsoft Designer Compact Keyboard), where macOS only picks the setting up when the keyboard reconnects.
- **Edge switching.** Push the pointer against the left or right edge of the screen to move one desktop over, a stand-in for the swipe a mouse doesn't have.

## Requirements

| | macOS | Windows |
|---|---|---|
| Version | macOS 14 or later | Windows 11 |
| Permissions | Accessibility (switching and moving windows); Screen Recording is optional (live previews) | none |
| Interface | English and Turkish | English and Turkish |

## Install

Signed downloads will be on the [Releases](https://github.com/brkhsdmr/berth/releases) page, and Berth for Windows on the Microsoft Store. Until then, build from source.

### macOS

```bash
./Scripts/make-app.sh release    # builds, signs with your Apple Development identity, installs to /Applications
swift test                       # core layout tests
```

Open with ⌥⇧Space or the menu bar icon.

### Windows

Needs Visual Studio 2022 or later with the "Desktop development with C++" workload (Build Tools is enough).

```powershell
windows\scripts\build.ps1 Release
windows\scripts\install.ps1
```

Open with Alt+Shift+Space or the tray icon.

## How it works

Berth is native on both platforms: Swift and AppKit with Core Animation on macOS, C++ and Win32 with Direct2D and DWM thumbnails on Windows. The layout rules (cell placement, piles, search ranking, layout matching) live in a platform-independent core with unit tests on each side: `Sources/BerthCore` and `windows/src/core`.

Some of what Berth does has no public API, so it relies on undocumented system interfaces. These are isolated, looked up at run time, and fail softly:

- **macOS:** SkyLight for the list of spaces and which window is on which, MultitouchSupport to tell three fingers from four. If an update removes them, the desktop strip or finger detection stops working and the rest of the app keeps going. Settings > Permissions shows a compatibility check.
- **Windows:** the internal virtual desktop interface (`IVirtualDesktopManagerInternal`), whose identifiers change between Windows releases.

Engineering notes, with the measurements behind each decision, are in [docs/mac-notes.md](docs/mac-notes.md) and [docs/windows-notes.md](docs/windows-notes.md) (Turkish). Release steps are in [docs/distribution.md](docs/distribution.md).

## Project layout

```
Sources/BerthCore      layout rules, no AppKit, unit tested
Sources/Berth          macOS app
Tests/BerthCoreTests   core tests
windows/src/core       layout rules for Windows, unit tested
windows/src/app        Windows app
windows/packaging      installer and Store package
store                  Store listing and privacy policy
docs                   engineering notes and release steps
```

## About

Built by [Burak Hasdemir](https://github.com/brkhsdmr). Berth was designed and directed by me and written with [Claude](https://claude.com/claude-code), Anthropic's AI coding assistant, through a long back-and-forth of ideas, measurements and testing on real machines.

Issues and pull requests are welcome.

## License

[GPL-3.0](LICENSE). You're free to use, study, change and share Berth; if you distribute a modified version, its source must stay open under the same license.

"Mission Control" is a trademark of Apple Inc. Berth is not affiliated with Apple or Microsoft.
