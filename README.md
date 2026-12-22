# Dynamic Notch 4.0

Dynamic Notch expands from the Mac camera notch. On other displays it creates a virtual notch below the menu bar. The redesign uses one native panel for Home, Widget Library, Now Playing, Calendar, Clipboard and Shelf. Open it by hovering, clicking the cap or choosing **Open Home** from the menu bar. Dragging files over the cap switches directly to Shelf.

## Notch states

- **Idle** uses a small black silhouette when there’s no active content. Set an idle mark or custom artwork in Settings if you prefer a visible indicator.
- **Compact activity** widens around the camera to show current playback artwork and a playback activity indicator, or an active timer, meeting, or battery notice.
- **Expanded player** opens from the playback activity with artwork, track details, scrubbing, and transport controls. The dock switches to Home or other tools.
- **Home** opens from the idle notch. It contains live widgets for the selected layout. The Widget Library provides the full catalog and opens each widget on its own.

The notch animates around the same top-center anchor across these states. Interrupted window animations carry their current size and velocity into the next destination, and the dock travels with the lower edge of the panel. The camera edge stays black while the lower body uses a clipped dark material. Reduce Motion and Reduce Transparency use the system preferences. Hovering over playback opens Home by default. Change this in Settings → Media to open Now Playing directly.

## Personalize Home

Use the layout menu at the right of Home to switch between your saved layouts or choose **Edit Home**. Edit Home is also available in Widget Library and under **Settings → Widgets**. The editor shows the real Home composition, including available playback and upcoming events. Preview controls are read-only while editing.

- **Compact** places media and the upcoming agenda next to stacked Camera and Focus tiles.
- **Productivity** places media, upcoming events, the current month and Focus on one row.
- **Minimal** starts with Focus. Remove it and pick any single widget from the gallery to make that widget your Home.
- **Custom** layouts can be named, duplicated and saved. Drag a gallery item or existing tile to the desired position. Tile menus provide size, stack, unstack, move and remove actions. Choosing **Use as Home** applies the selected layout and saves your edits. Cancel discards the draft.

On smaller screens Home first reduces column widths. Wide compositions scroll horizontally when they exceed the usable width. Removing a widget changes the selected layout only. It stays accessible in Widget Library, including through the library’s right-click actions. Existing custom dashboard placement remains available in the Library. At first launch 4.0 also copies the first populated page of a custom dashboard into a **Previous Layout** Home preset.

## Install and build

Unzip `dist/Dynamic-Notch-macOS.zip` in a local folder. Quit any running copy and open the extracted **Dynamic Notch.app**. The bundle identifier is still `local.cove.notch`, so the update can read existing preferences. The app bundle is signed locally for development. It is available for Apple silicon and Intel and requires macOS 14 or later. Native Liquid Glass requires macOS 26 or later.

Use Xcode 26 or later with its matching command line tools.

```sh
swift test
Scripts/build.sh --universal
```

Run `Scripts/build.sh` for a release build on the current architecture. Use the `dist` ZIP when moving the app between computers.

## Tools and settings

| Feature | Use |
| --- | --- |
| Widget Library | Launch a widget from the icon grid. Switch pages to find more widgets. Right-click to add or remove a widget on Home or open its settings. |
| Media | Automatically follows supported desktop playback. Use the same player for playback, seeking when supported, output routing, and recent tracks. Music can expose shuffle, repeat, favorites and lyrics through Automation. Import a track-specific LRC file when Lyrics is available. The local audio queue supports drag reordering. |
| Clipboard | Capture text, images, rich text, links, colors, code and file references locally. Search, filter, star, tag, recopy or drag entries. Capture starts when enabled. Image entries use bounded thumbnails. |
| Shelf | Drop files or links onto the notch or Shelf and drag them back out. Use the item context menu for Quick Look, Finder, sharing, copying, or removal. Clearing Shelf removes references. Pin folders from the **Tools** widget. |
| Calendar | Connect Calendar to browse events with a calendar filter, month indicators and event details. Choose a writable calendar when creating an event. Recognized meeting links support Join and a compact countdown. Open **Reminders** from the menu bar to filter lists, add items with due dates and complete or reopen them. |
| Focus and Stay Awake | Run focus, break, long break and named timers. Save presets and see completed focus sessions and minutes. Keep the Mac from idle sleeping for a preset or custom time. Indefinite mode ends when stopped or when the app quits. |
| Notes and utilities | Create, search and pin local notes. The Scratchpad remains available. Use the hourly weather, camera with optional local snapshots, system stats, Apple Shortcuts and quick tools widgets. |
| Settings | Adjust hover and collapse delays, pinning, outside click behavior, idle artwork and appearance, per-display placement and size, fullscreen Space behavior, compact activity preferences and Clipboard privacy. Advanced adds a global shortcut, lower-frequency polling, animation speed, configuration import and export, and diagnostics. |

The first automatic probe of a supported running desktop player can prompt for Automation. Calendar, Reminders, camera, speech recognition, microphone and system notifications request access when their features call for it. The camera preview starts on demand and closes with its widget. Clipboard exclusions match the foreground app’s bundle identifier at capture time. The pasteboard does not expose a reliable original source for every item. Dynamic Notch skips recognized concealed pasteboard types. Weather uses [Open-Meteo](https://open-meteo.com/) for personal, non-commercial use.

### Now Playing and local audio

Dynamic Notch polls the running desktop apps through their macOS scripting interfaces. It follows a currently playing session, keeps a paused session until playback elsewhere takes precedence, and removes a session when its app closes. Settings → Media controls detection, artwork, the compact playback indicator and expansion. Use Settings → Permissions to retry Automation after changing access.

| Media source | Capability | Verification |
| --- | --- | --- |
| Apple Music desktop | Metadata, artwork when exposed, play/pause, previous/next, seek with a duration, and playback options when exposed | AppleScript compiled against the installed Music dictionary. Discovery, pause, closure and artwork rendered with fixtures. Signed-in playback remains unverified. |
| Spotify desktop | Metadata, desktop-provided cover URL, play/pause, previous/next and seek with a duration | The existing desktop adapter is used by the automatic session selector. Switching passed with fixtures. Spotify desktop was unavailable for live testing. |
| VLC desktop | Current item name, play/pause, previous/next and seek with a duration | AppleScript compiled against the installed VLC dictionary. Live playback remains unverified. |
| Local audio | Artwork when found, playback, seek and editable upcoming queue | Tested with generated audio. Reordering preserved the active track and changed the next track that played. |
| Safari, Chrome, Firefox, YouTube in a browser, Podcasts, TV, IINA | Outside the supported sources in this build | Browser playback scenario unsupported. |

The public media interfaces used here do not provide a system-wide stream of other applications’ playback. Browser tabs and video sites need their own supported integration. The compact waveform indicates the playing state and does not sample the audio output. [How macOS notch apps read playback](https://www.notchstar.com/guides/how-notch-apps-read-now-playing/) · [Apple MediaPlayer](https://developer.apple.com/documentation/mediaplayer/)

Open **Now Playing → ⋯ → Local Audio Queue** to add files, drag a handle to reorder, or use the row’s **Move Up** and **Move Down** actions. Reordering changes the upcoming tracks while the current track continues. Your local queue resumes paused after relaunch. Music and Spotify keep their upcoming queues in their respective desktop apps.

### Reminders and Advanced settings

Choose **Open Reminders** from the Dynamic Notch menu bar or add Reminders from the Widget Gallery. Allow access when prompted. Use the list picker and **Completed** toggle to browse, the plus button to add an item, or the circle beside an item to complete or reopen it. Existing local Workspace to-dos are stored independently. [Apple EventKit access](https://developer.apple.com/documentation/EventKit/accessing-the-event-store)

Open **Settings → Advanced** for the dashboard shortcut, background polling, motion speed, configuration import and export, and diagnostics. Use **Settings → Displays** to edit the default profile or a specific display. The export covers advanced choices and display profiles. Clipboard history, bookmarks and reminder data stay on the Mac. If you hide the menu bar item, opening the app again brings up Settings. Open **Clipboard** to set an age limit for unstarred captured clipboard items.

### Optional agent feed

The **Agents** widget can read a local JSON file supplied by a hook or script that you configure. The file is read while the widget is visible. The app expects an array of entries with unique string IDs and optional ISO 8601 start times.

```json
[
  {
    "id": "build-42",
    "agent": "Codex",
    "task": "Run release checks",
    "status": "Working",
    "startedAt": "2026-12-21T19:30:00Z"
  }
]
```

The app includes `Contents/Resources/agent-status.py` for documented Codex CLI, Claude Code and Gemini CLI command hooks. Invoke it with Python 3 and the provider argument `codex`, `claude`, or `gemini`. For example, a Codex `UserPromptSubmit` command hook can run the following after you install the app in Applications.

```sh
python3 '/Applications/Dynamic Notch.app/Contents/Resources/agent-status.py' codex
```

Use **Use Hook Feed** in the Agents widget to read the default feed. The adapter records the session ID, a fixed status and a timestamp. It does not retain prompts, paths, tool inputs or transcripts, and it returns no approval or control action. Existing hook configuration is user-managed. [Codex hooks](https://learn.chatgpt.com/docs/hooks) · [Claude Code hooks](https://code.claude.com/docs/en/hooks) · [Gemini CLI hooks](https://github.com/google-gemini/gemini-cli/blob/main/docs/hooks/reference.md)

### 3.0 visual audit and verification

I reviewed the original 52-second recording in half-second samples and inspected the Dashboard, Clipboard, player, output and Agenda reference sections. The original build used a light gray lower surface, heavier card borders and a provider menu that took space from the player. The new build uses a black camera edge, a darker material body, a smaller dock and different heights for media, file drops and larger widgets. Following the first capture pass, the dashboard height and Focus layout were adjusted to keep their second row and timer controls visible.

The before-and-after capture set is in `dist/Visual Review`. It uses the actual SwiftUI views in AppKit windows with fixture playback, sample files and clipboard entries, and unconnected permission states. It includes the built-in notch, simulated 1024 × 640 notchless layouts, the widget editor and settings. The reference lock-screen sequence is outside this desktop panel implementation. NotchNook’s GitHub page provides product information. BoringNotch and Atoll served as architectural references under GPL-3.0. The implementation uses existing Dynamic Notch code and platform APIs. [Droppy notch guide](https://getdroppy.app/docs/notch) · [NotchNook](https://getnotchnook.com/) · [Alcove](https://tryalcove.com/) · [BoringNotch](https://github.com/TheBoredTeam/boring.notch) · [Atoll](https://github.com/Atoll-Labs/Atoll) · [Apple NSScreen](https://developer.apple.com/documentation/appkit/nsscreen)

- **Automated tests.** 19 tests passed. Coverage includes automatic session priority, pausing, loss of a source, local audio queue order, layout persistence, animation reversal, geometry on four display sizes, clipboard retention, Shelf batch ordering and Reminders using an in-memory backend.
- **AppKit interaction.** The live controller passed hover opening, dock traversal, transparent-corner dismissal, rapid destination switching and keeping Shelf open with a valid drag target. A separate capture run rendered 96 intermediate frames across 32 rapid changes and verified the top-center anchor and final frame.
- **Media scenarios.** Fixtures passed automatic discovery on manager startup, a change from paused Music to playing Spotify, retaining a paused session, switching when an app closes and returning to idle. The fallback artwork and no-seek state were exercised in a native fixture. YouTube is unsupported in this build. Real account-backed Apple Music and Spotify playback still need verification.
- **Packaging.** The macOS ZIP contains an ad hoc signed universal build with the existing bundle identifier. The extracted app passed signature verification and launched on Apple silicon.
- **Remaining checks.** A physical external display, Intel execution, live account playback, live Calendar and Reminders writes, camera preview and fullscreen Space changes were outside the verified matrix. Shelf acceptance and drag retention were exercised independently. An end-to-end Finder drag and Quick Look on a real file remain unverified. Apple's core MediaPlayer Markdown endpoint did not render through the browser tool.

### 3.0.1 visual and motion review

The eight-page visual brief and the supplied MOV guided the camera edge, compact activity, inline player, dashboard, editor, Clipboard, Shelf, Calendar and immersive view. The reference uses lower-edge transparency to carry desktop color into the notch. The 3.0.1 build keeps the camera band black and darkens the middle before opening into a translucent lower edge. The player and dock use smaller controls, and the transport stays centered with or without an adjacent queue. The existing camera notch and notchless island each retain their own outline. [Droppy notch guide](https://getdroppy.app/docs/notch) · [NotchNook](https://getnotchnook.com/) · [Alcove](https://tryalcove.com/) · [Apple motion guidance](https://developer.apple.com/design/human-interface-guidelines/motion)

| Surface | 3.0.0 | 3.0.1 |
| --- | ---: | ---: |
| Compact playback | 273 × 35 pt | 261 × 35 pt |
| Player with dock | 400 × 215 pt | 370 × 205 pt |
| Dashboard with dock | 470 × 290 pt | 448 × 267 pt |
| Calendar with dock | 490 × 284 pt | 468 × 274 pt |
| Clipboard with dock | 628 × 278 pt | 586 × 265 pt |
| Shelf with dock | 448 × 240 pt | 422 × 220 pt |

The final pass used actual SwiftUI views hosted in AppKit capture windows at the MacBook's built-in display scale, plus simulated 1024 × 640 layouts. Both capture sets use matching sample content and scale. The underlying media provider logic is the unified 3.0 implementation. The fixture sets avoid exposing account data and include screenshots of unconnected widgets. Colored desktop glass captures use an isolated test backdrop and simulated camera silhouette.

- **Verified.** All 19 tests passed. The running AppKit controller passed hover, dock traversal, transparent-corner dismissal, rapid routes, Escape suppression and Shelf drag retention. A separate capture run rendered 96 intermediate samples through 32 reversals and destination changes. It checked the anchor and final frame. The built ZIP extracted, its universal binary and ad hoc signature verified, and the app launched on Apple silicon.
- **Idle sample.** With hover and desktop-media detection disabled for an isolated launch, three samples showed 0.3–0.4% CPU and approximately 74 MiB RSS. This is a short local observation.
- **MacBook checks.** Inspect the physical camera seam directly under bright and dark menu bars. Check with Reduce Motion and Reduce Transparency enabled system-wide, then test native fullscreen Spaces, external displays and wake. Verify live Music/Spotify/VLC switching with Automation permission, real Finder drag-in and drag-out, Quick Look, connected Agenda and Reminders, and camera activation. The screenshots use fixture playback and the immersive screenshot shows the existing app view in a test window.

### 4.0 review

The references guided the wide live Home, taller icon library and centered navigation capsule. The notch reuses its existing black camera edge and glass surface. The Compact preset combines motion and agenda information with smaller secondary controls. Productivity expands to fit its month and timer, while a single tile fits the Minimal preset. [Droppy notch guide](https://getdroppy.app/docs/notch) · [NotchNook](https://getnotchnook.com/) · [Alcove](https://tryalcove.com/)

The capture set in `dist/Home Review` shows Compact, Productivity, Minimal, a saved Custom layout, both library pages, the editor and the dock. The captures use fixture playback and calendar data in actual AppKit windows. The first visual review caught clipped Focus controls and a cramped editor. The second pass refined the Focus rail, expanded the editor workspace and made medium-width layouts adapt before switching to horizontal scrolling.

- **Functional checks.** 23 tests passed, including layout persistence, migration, stacked widget sizing, reordering, removal and display geometry. The live AppKit controller checked resizing with layout changes and removal, camera-center anchoring, hover, dock traversal, Escape and Shelf drag retention.
- **Manual checks.** Account-backed playback and EventKit permissions, physical drag gestures in the editor, physical external displays, and fullscreen Spaces need end-to-end verification with the user's applications and hardware.

### Source map

- `CoveApp.swift`, `NotchGeometry.swift`, `CoveState.swift`, `CoveViews.swift`, `NotchPreferences.swift` and `AdvancedPreferences.swift` coordinate the panel, routes, appearance and settings.
- `HomeLayout.swift`, `HomeView.swift` and `HomeEditor.swift` contain the saved layouts, widget compositions and live editor.
- `Dashboard.swift` contains widget definitions, icons, the library and its arrangement editor.
- `ClipboardPanel.swift` and `WorkspaceTools.swift` contain the clipboard UI and local data.
- `MediaStore.swift` handles automatic desktop session arbitration, playback commands, artwork caching and recent tracks. `MediaView.swift` renders the unified player. `LocalPlaybackQueue.swift` handles local files.
- `ToolViews.swift`, `Utilities.swift`, `SystemTools.swift`, `CameraMirror.swift` and `Reminders.swift` contain widget views and platform integrations.
- `NotchPreviews.swift` and `Tests/CoveTests` contain SwiftUI previews and state and persistence tests.

The screen recording guided the panel proportions and layout. Supporting references include [Apple’s Live Activities guidance](https://developer.apple.com/design/human-interface-guidelines/live-activities), [Designing for macOS](https://developer.apple.com/design/human-interface-guidelines/designing-for-macos) and [Raphael Journey’s Mac notch comparison](https://raphaeljourney.com/blogs/best-notch-apps-macbook#notchnook).
