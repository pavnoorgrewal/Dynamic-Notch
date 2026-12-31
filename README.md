<p align="center">
  <img src="Assets/Dynamic%20Notch%20Icon.png" width="108" height="108" alt="Dynamic Notch app icon">
</p>

<h1 align="center">Dynamic Notch</h1>

<p align="center"><strong>A Dynamic Island–inspired workspace for the Mac.</strong></p>

<p align="center">See what’s playing, check your calendar, start a timer, or drop a file into reach. Everything opens from the space around your camera.</p>

<p align="center">
  <strong>v5.5.0</strong> · macOS 14+ · Apple silicon and Intel<br>
  <a href="#features">Explore features</a> · <a href="#build-and-run">Build the app</a> · <a href="RELEASE_NOTES.md">Release notes</a>
</p>

## From camera notch to workspace

| State | What you can do |
| --- | --- |
| **Compact** | Glance at album artwork, a playback indicator, a running timer, or an upcoming meeting. On a notched Mac, the compact surface matches the camera housing’s height. A virtual island is available on other displays. |
| **Hover** | Move onto the notch for a small expansion. Hover over album artwork to reveal the track and artist while keeping the wider silhouette. |
| **Home** | Click to open your widget layout. Choose Compact, Productivity, or Minimal, or arrange and resize widgets in the Home editor. Automatic hover opening is also configurable. |
| **Widget detail** | Open Calendar, Camera, Sound Output, or another widget from Home. The same panel changes size to fit the content. Back and Escape return through the current context. |
| **Drop Box** | Choose the tray icon in the dock or bring a file over the notch. Stash it, preview it, or drag it back out when you need it. |

Home and Drop Box are the dock’s two destinations. The gear opens a separate native Settings window, where you can adjust startup behavior, display placement, animations, live activities, and widget settings.

## Features

### Now Playing and Sound Output

See artwork, title, and artist with playback controls, a seek bar, and elapsed time for supported sources. Click the artwork to return to the source app or browser tab. Click the title or artist to open Now Playing inside the notch. Use the speaker button on Home or the expanded player's options menu to open Sound Output. Two-finger swipes over the compact notch can move between tracks on supported players.

| Source | Setup |
| --- | --- |
| **Apple Music, Spotify, VLC** | Open the desktop player. Allow macOS Automation access when prompted. |
| **Chrome, Edge, Firefox** | In **Settings → Now Playing**, choose your browser’s setup action to register its local host. Install or update the add-on through the browser’s signed distribution channel and allow website access to YouTube or YouTube Music. Existing authorized add-ons retain their identifiers. |
| **Safari** | A signed build with the Safari App Group enables **Read YouTube playback in Safari** in **Settings → Now Playing**. Enable **Dynamic Notch Browser Media** in Safari’s Extensions settings and allow the YouTube sites you want to use. Safari’s **Allow JavaScript from Apple Events** can stay off. |

### Calendar and timers

- **Calendar** brings the agenda and month view together. Browse dates, filter calendars, and create timed or all-day events in a writable calendar once connected. Event colors come from Calendar.
- **Timer** uses a horizontal minute ruler. Scroll to set the duration, then start, pause, resume, or reset. A running timer can stay visible in the compact notch. Named timers and completion feedback are available in Settings.
- **Stay Awake** keeps the Mac awake for a preset or custom duration, or until you stop it.

### Drop Box and everyday widgets

- **Drop Box** temporarily holds file and link references. Quick Look, Finder, sharing, and drag-out are available from the shelf. Removing a reference preserves its original file.
- **Weather** shows current conditions, feels-like temperature, highs and lows, and an hourly forecast for your selected city. Celsius and Fahrenheit are configurable.
- **Dynamic Weather** is an optional Home widget for desktop rain, snow, and autumn leaves. Rain collects along exposed edges and runs down the sides. Snow rides with a moving window and falls away when the window closes. Choose a manual effect or follow the forecast for your saved city. Add it through **Edit Home** or control it from the menu bar and **Settings → Dynamic Weather**. The effects use window geometry and run without Screen Recording or Accessibility access.
- **Clipboard and Notes** keep searchable clips and editable notes close at hand, with controls for clipboard capture and retention.
- **Reminders, Camera, and System Monitor** bring your lists, an on-demand camera mirror, and system readings into the same notch interface.

## How the island works

Dynamic Notch is a SwiftUI and AppKit menu-bar application. It reads the display’s camera cutout and safe area, then anchors a borderless panel at the cutout’s top center. That panel is the same window for compact playback, Home, Drop Box, and widget details. It keeps a black camera band even when the expanded surface shows material behind it.

One [navigation model](Sources/Dynamic-Notch/NotchNavigation.swift) describes Home, Drop Box, and nested widget routes. [Display geometry](Sources/Dynamic-Notch/NotchGeometry.swift) maps those routes and compact activities to frames. The [AppKit controller](Sources/Dynamic-Notch/Dynamic-NotchApp.swift) drives the frame spring with a display link and retargets it when a new interaction arrives. [SwiftUI](Sources/Dynamic-Notch/Dynamic-NotchViews.swift) coordinates the silhouette, dock, and content reveal as that frame moves.

On macOS 26 and later, the expanded surface, dock, and selected controls use native Liquid Glass. Earlier macOS versions use system materials. The interface honors Reduce Motion, Reduce Transparency, and Increased Contrast, and includes a Solid Black appearance option. [Apple’s Liquid Glass documentation](https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views)

## Build and run

The app targets **macOS 14 or later**. Building requires **Xcode 26 or later** and matching command line tools.

```sh
git clone https://github.com/pavnoorgrewal/Dynamic-Notch.git
cd Dynamic-Notch
swift test
Scripts/build.sh --universal
open "dist/Dynamic Notch.app"
```

The build also produces `dist/Dynamic-Notch-macOS.zip`. Run `Scripts/build.sh` without `--universal` for a build for the current architecture. On launch, look for the menu-bar icon or click the notch to open Home. Use the gear or `⌘,` to open Settings.

## Updating an existing installation

Quit Dynamic Notch and replace the application bundle at the same location. User preferences and saved widget data live outside the application bundle in the `local.cove.notch` domain. Launch at login and privacy access are managed by macOS.

Developer ID builds should continue using the same bundle identifier, Developer Team and distribution signing configuration. An ad hoc build has a code requirement specific to that build, so macOS may require authorization again even when saved settings carry across. Switching from an ad hoc build to Developer ID can also require new consent. [Apple’s code-signing requirements](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements/)

## Privacy and permissions

Clipboard history, notes, and Drop Box references are stored locally. Clipboard capture skips recognized concealed items and can exclude selected apps. Chrome, Edge, and Firefox use a user-owned local socket. Safari uses its native extension and a short-lived App Group mailbox. Browser sessions are excluded from Recent Tracks. Dynamic Notch uses inline artwork when the current track supplies it and otherwise shows a placeholder.

Calendar, Reminders, Camera, Automation, and other macOS permissions apply to the features that use them. Camera starts when you open its preview and stops when you leave. Weather uses Open-Meteo for forecasts. Location lookup starts when you choose **Use current location**. [Open-Meteo](https://open-meteo.com/)

## Project map

| Directory | Contents |
| --- | --- |
| [Sources/Dynamic-Notch](Sources/Dynamic-Notch) | Native panel, widget views, animation, settings, and app state |
| [BrowserExtension](BrowserExtension) | Shared browser media reader, native messaging and Chrome, Edge, and Firefox manifests |
| [SafariExtension](SafariExtension) | Safari Web Extension packaging and native handler |
| [Browser media setup](Docs/Browser%20Media%20Setup.md) | Browser authorization, signing and verification |
| [Tests/Dynamic-NotchTests](Tests/Dynamic-NotchTests) | Geometry, navigation, playback, Calendar, Weather, Settings, and other regression tests |
| [Scripts](Scripts) | Build, app icon, and optional Developer ID signing and notarization |
