# Dynamic Notch 2.3

Dynamic Notch expands from the Mac camera notch. On other displays it creates a virtual notch below the menu bar. The redesign uses one native panel for the dashboard, its widgets, media, Calendar, Clipboard and Shelf. Open it by hovering, clicking the cap or choosing **Open Dashboard** from the menu bar. Dragging files over the cap switches directly to Shelf.

## Notch states

- **Idle** uses a small black silhouette when there’s no active content. Set an idle mark or custom artwork in Settings if you prefer a visible indicator.
- **Compact activity** widens around the camera to show current playback artwork and a waveform, or an active timer, meeting, or battery notice.
- **Expanded player** opens from the playback activity with artwork, track details, scrubbing, and transport controls. The dock switches to the dashboard and other tools.
- **Dashboard** opens from the idle notch. Its default page groups Music, Calendar, Weather, Notes, Focus, Camera, Clipboard, Tools, Agents, and Files. Saved dashboard layouts carry forward.

The notch animates around the same top-center anchor across these states. Interrupted window animations carry their current size and velocity into the next destination, and the dock travels with the lower edge of the panel. The camera edge stays black while the lower body uses a clipped dark material. Reduce Motion and Reduce Transparency use the system preferences. Hovering over an idle notch opens Dashboard. Hovering over playback opens Music by default and can be changed in Settings.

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
| Dashboard | Launch a widget from the icon grid. The editor has three pages, drag-and-drop ordering and gallery placement, compact and wide tiles, presets, search, and Cancel and Done. |
| Media | Select Music or Spotify, connect when prompted, and control playback, seek, select a Core Audio output, view recents, or open the fullscreen player. Import a track-specific LRC file for timed lyrics. Music can expose shuffle, repeat and favorites through Automation. The local queue plays your audio files and supports drag reordering. Connect a Spotify developer app to view Spotify’s live queue. The queue and sound output open below the current track so transport controls stay available. |
| Clipboard | Capture text, images, rich text, links, colors, code and file references locally. Search, filter, star, tag, recopy or drag entries. Capture starts when enabled. Image entries use bounded thumbnails. |
| Shelf | Drop files or links onto the notch or Shelf and drag them back out. Use the item context menu for Quick Look, Finder, sharing, copying, or removal. Clearing Shelf removes references. Pin folders from the **Tools** widget. |
| Calendar | Connect Calendar to browse events with a calendar filter, month indicators and event details. Choose a writable calendar when creating an event. Recognized meeting links support Join and a compact countdown. Open **Reminders** from the menu bar to filter lists, add items with due dates and complete or reopen them. |
| Focus and Stay Awake | Run focus, break, long break and named timers. Save presets and see completed focus sessions and minutes. Keep the Mac from idle sleeping for a preset or custom time. Indefinite mode ends when stopped or when the app quits. |
| Notes and utilities | Create, search and pin local notes. The Scratchpad remains available. Use the hourly weather, camera with optional local snapshots, system stats, Apple Shortcuts and quick tools widgets. |
| Settings | Adjust hover and collapse delays, pinning, outside click behavior, idle artwork and appearance, per-display placement and size, fullscreen Space behavior, compact activity preferences and Clipboard privacy. Advanced adds a global shortcut, lower-frequency polling, animation speed, configuration import and export, and diagnostics. |

Calendar, Reminders, playback automation, camera, speech recognition, microphone and system notifications request access when their features call for it. The camera preview starts on demand and closes with its widget. Clipboard exclusions match the foreground app’s bundle identifier at capture time. The pasteboard does not expose a reliable original source for every item. Dynamic Notch skips recognized concealed pasteboard types. Weather uses [Open-Meteo](https://open-meteo.com/) for personal, non-commercial use.

### Playing Next

Open **Media → Playing Next → Local**. Use the plus button to queue audio files. Drag a handle to move a track, or use **Move Up** and **Move Down** from its menu. Reordering applies to upcoming tracks while the current track continues. The local queue resumes in a paused state after relaunch.

**Spotify** has a separate live view in **Playing Next → Music app**. Set up a Spotify developer app whose redirect URI is `dynamicnotch-spotify://callback`. Add your Spotify account to the developer app if its access tier requires it. Enter that app’s Client ID and select **Connect Spotify**. Authorization takes place in the Spotify sign-in window. Access and refresh tokens stay in memory and are cleared at disconnect or quit. The queue is read through Spotify’s documented playback-state API and shows the current track and upcoming items. Spotify supports reordering in its own app. The macOS Music app also handles its own Up Next queue. [Spotify queue API](https://developer.spotify.com/documentation/web-api/reference/get-queue) · [Spotify developer app setup](https://developer.spotify.com/documentation/web-api/concepts/apps)

### Reminders and Advanced settings

Choose **Open Reminders** from the Dynamic Notch menu bar or add the Reminders tile in the dashboard editor. Allow access when prompted. Use the list picker and **Completed** toggle to browse, the plus button to add an item, or the circle beside an item to complete or reopen it. Existing local Workspace to-dos are stored independently. [Apple EventKit access](https://developer.apple.com/documentation/EventKit/accessing-the-event-store)

Open **Settings → Advanced** for the dashboard shortcut, background polling, motion speed, configuration import and export, and diagnostics. Use **Settings → Displays** to edit the default profile or a specific display. The export covers advanced choices and display profiles. It contains no clipboard history, bookmarks, reminder data, or Spotify tokens. If you hide the menu bar item, opening the app again brings up Settings. Open **Activity & Privacy** to set an age limit for unstarred captured clipboard items.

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

### Release coverage

The immersive player opens as a regular fullscreen window. The build supports local queue reordering, a read-only live Spotify queue, and external playback controls through Music and Spotify. Native provider queue reordering inside Dynamic Notch, protected Lock Screen integration, approval actions and usage meters from agent hooks, app-owned cloud sync, hardware temperature, and additional system HUD and accessory integrations remain open.

The test suite covers hover and Escape transitions, spring continuity, rapid reversals, dock hit regions and scaled-display geometry, activity priority, dashboard and configuration persistence, clipboard classification and retention, file and link acceptance, Spotify response and callback validation, and Reminders flows against an in-memory backend. The local queue test plays generated audio and checks that automatic advancement follows the revised order. The packaged app and UI previews use local fixtures. Account-backed Spotify sign-in, real EventKit permission and writes, camera capture, and physical system changes require hands-on verification.

### Source map

- `CoveApp.swift`, `NotchGeometry.swift`, `CoveState.swift`, `CoveViews.swift`, `NotchPreferences.swift` and `AdvancedPreferences.swift` coordinate the panel, routes, appearance and settings.
- `Dashboard.swift` contains widget definitions, layout persistence, the launcher and editor.
- `ClipboardPanel.swift` and `WorkspaceTools.swift` contain the clipboard UI and local data.
- `MediaView.swift`, `ToolViews.swift`, `Utilities.swift`, `SystemTools.swift`, `CameraMirror.swift`, `LocalPlaybackQueue.swift`, `SpotifyQueue.swift` and `Reminders.swift` contain widget views and platform integrations.
- `NotchPreviews.swift` and `Tests/CoveTests` contain SwiftUI previews and state and persistence tests.

The screen recording guided the panel proportions and layout. Supporting references include [Apple’s Live Activities guidance](https://developer.apple.com/design/human-interface-guidelines/live-activities), [Designing for macOS](https://developer.apple.com/design/human-interface-guidelines/designing-for-macos) and [Raphael Journey’s Mac notch comparison](https://raphaeljourney.com/blogs/best-notch-apps-macbook#notchnook).
