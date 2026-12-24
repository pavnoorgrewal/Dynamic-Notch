# Dynamic Notch

**A native macOS notch utility that brings media, Calendar, Drop Box, timers, and everyday tools to the top of your display.**

Built with SwiftUI, AppKit, and EventKit for macOS 14+ (Apple silicon & Intel). Supports native Liquid Glass on macOS 26+ and creates a virtual island on displays without a camera notch.

> Version **5.4.0** · See [RELEASE_NOTES.md](RELEASE_NOTES.md) for what changed.

---

## Highlights

- **Two focused pages** — switch cleanly between **Home** and **Drop Box** via the floating dock. **Settings** opens in its own native macOS window (`⌘,`).
- **Fluid, Dynamic Island-inspired motion** — synchronized AppKit frame springs and SwiftUI transitions that stay interruptible, reversible, and respectful of Reduce Motion.
- **Native glass material** — stays pure black around the camera housing and fades into a translucent surface below (or **Solid Black** if preferred).
- **Hardware-aware** — anchors to the physical notch on MacBooks and keeps compact live activities matched to the camera height.

---

## Features

| Feature | What it does |
| --- | --- |
| **Now Playing** | Automatically tracks supported desktop players and authorized browser tabs right on Home. Includes scrubbing, source navigation, and inline **Sound Output** switching with volume and mute. |
| **Unified Calendar** | Combines your agenda and monthly grid into one widget using real Apple Calendar colors (`EKCalendar.cgColor`). Click any date to browse, add events (timed or all-day), or filter calendars. |
| **Drop Box** | Drag files or links over the notch to stash references, preview with Quick Look, share, or drag them back out. Removing items never deletes the original files. |
| **Timer & Stay Awake** | Borderless minute ruler with instant digit updates, saved durations, repeat mode, named timers, and preset/indefinite Stay Awake controls. |
| **Customizable Home** | Choose **Compact**, **Productivity**, **Minimal**, or build your own layouts in the visual editor. Extra widgets live in **Settings → Widgets** (Weather, Notes, Reminders, Clipboard, Camera, System Monitor, Stay Awake). |
| **Compact Activities** | Shows album artwork with hover metadata preview, two-finger track swipes, active timer countdowns, upcoming meetings, and battery notices. |

---

## Build & Run

Requires **Xcode 26+** and matching command line tools.

```sh
git clone https://github.com/pavnoorgrewal/Dynamic-Notch.git
cd Dynamic-Notch
swift test
Scripts/build.sh --universal   # or Scripts/build.sh for current arch
```

Open `dist/Dynamic Notch.app` (or unzip `dist/Dynamic-Notch-macOS.zip` to `/Applications`). The bundle uses identifier `local.cove.notch` and requires no private macOS frameworks.

---

## Media Support

| Source | Status |
| --- | --- |
| **Apple Music, Spotify, VLC** | Automatic discovery via macOS Automation (when running). |
| **Chrome, Edge, Firefox** | YouTube & YouTube Music via the bundled extension. Set up in **Settings → Now Playing**. |
| **Safari** | Opt-in YouTube & YouTube Music support via *Allow JavaScript from Apple Events*. |

*Dynamic Notch intentionally avoids private MediaRemote frameworks and relies only on documented Automation and Web Media Session APIs.*

---

## Privacy & Permissions

Permissions (Automation, Calendar, Reminders, Camera, Microphone, Speech, Notifications) are requested **only when you use those features**.

- Clipboard history, notes, reminders, bookmarks, and Drop Box references stay **local to your Mac**.
- Concealed/transient clipboard entries and excluded apps are skipped automatically.
- Browser extension messages stay inside a user-owned local Unix socket and never save to Recent Tracks.
- **Weather** uses [Open-Meteo](https://open-meteo.com/) for personal, non-commercial use. Optional current-location lookup runs only when you click the location button.

---

## Project Layout

- `Sources/Dynamic-Notch/` — AppKit panel, springs, Home layouts, unified Calendar, media & Sound Output, Drop Box, widgets, and Settings.
- `BrowserExtension/` — Chromium, Firefox, and Safari media readers plus native messaging launcher.
- `Tests/Dynamic-NotchTests/` — Automated unit tests.
- `Scripts/` — Build script (`build.sh`), icon generator (`MakeIcon.swift`), and entitlements.
