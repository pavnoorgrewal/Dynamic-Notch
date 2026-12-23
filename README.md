# Dynamic Notch 5.3.0

Dynamic Notch expands from the Mac camera notch. On other displays it creates a virtual notch below the menu bar. Click the notch or choose **Open Home** from the menu bar. Enable **Hover or click** in **Settings → Behavior** to open it on hover. The floating dock contains **Home** and **Drop Box**. The gear in the upper-right opens the separate Settings window. See the [5.3 release notes](RELEASE_NOTES.md). Dragging a file over the notch opens Drop Box automatically.

## Notch states

- **Idle** uses a small black silhouette when there’s no active content. Set an idle mark or custom artwork in Settings if you prefer a visible indicator.
- **Compact activity** widens around the camera to show current playback artwork and a playback activity indicator, or an active timer, meeting, or battery notice.
- **Now Playing** follows the current supported session and provides artwork, track details, scrubbing and the transport controls available for that session.
- **Hover** gently extends the closed notch when the pointer enters. Adjust this separately from **Open Notch Using** in **Settings → Behavior**.
- **Home** opens at the active widget layout’s size. Use controls in the tiles or open their details from the tile. Agenda and Calendar open contextual Home views where you can manage events and return to the widget layout.

The notch animates around the same top-center anchor across these states. Interrupted window animations carry their current size and velocity into the next destination, and the dock travels with the lower edge of the panel. The camera edge stays black while the lower body uses a clipped dark material. Reduce Motion and Reduce Transparency use the system preferences. Hover over the compact album artwork for the title and artist. The preview works in either opening mode. Swipe left for the previous track or right for the next over the closed notch. These gestures use phased, precise scroll events from macOS and depend on the active player exposing that command. Adjust previews and gestures in **Settings → Now Playing**.

## Personalize Home

Open **Settings → Homepage** to select a layout or open the visual editor. You can also choose **Customize Home** from the notch’s contextual menu. The editor shows the Home composition with current playback and upcoming events. Preview controls are read-only while editing. **Settings → Widgets** controls whether a feature is enabled and whether it appears in the current layout. Removing a widget from Home preserves its saved data.

- **Compact** places media and the upcoming agenda next to stacked Camera and Timer tiles.
- **Productivity** places media, upcoming events, the current month and Timer on one row.
- **Minimal** starts with Timer. Remove it and pick any single widget from the gallery to make that widget your Home.
- **Custom** layouts can be named, duplicated and saved. Drag a gallery item or existing tile to the desired position. Tile menus provide size, stack, unstack, move and remove actions. Choosing **Use as Home** applies the selected layout and saves your edits. Cancel discards the draft.

On smaller screens Home first reduces column widths. Wide compositions scroll horizontally when they exceed the usable width. An inactive Now Playing widget uses a smaller footprint. **Settings → Now Playing → Hide inactive Now Playing on Home** removes that footprint until there is a media session. Manage widget placement and sizes in **Settings → Homepage**.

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
| Widget settings | Enable and place widgets in **Settings → Widgets**. Use **Edit Home** to arrange and resize tiles. |
| Media | Automatically follows supported desktop and authorized browser playback. Use the same player for playback, seeking when supported and output routing. Music can expose shuffle, repeat, favorites and lyrics through Automation. Import a track-specific LRC file when Lyrics is available. The local audio queue supports drag reordering. |
| Clipboard | Capture text, images, rich text, links, colors, code and file references locally. Search, filter, star, tag, recopy or drag entries. Capture starts when enabled. Image entries use bounded thumbnails. |
| Drop Box | Drop files or links onto the notch and drag them back out from the tray. Use the item context menu for Quick Look, Finder, sharing, copying, or removal. Clearing the tray removes references and preserves the original files. |
| Calendar | Connect Calendar to browse events with a calendar filter, month indicators and event details. Choose a writable calendar when creating an event. Recognized meeting links support Join and a compact countdown. Open **Reminders** from the menu bar to filter lists, add items with due dates and complete or reopen them. |
| Timer and Stay Awake | Set the timer with the minute ruler and press Start Timer. Use Timer Settings for optional presets, repeat behavior, named timers and completion feedback. Stay Awake offers preset, custom and indefinite durations. |
| Notes and utilities | Create, search and pin local notes. The Scratchpad remains available. Use the hourly weather, camera with optional local snapshots, system stats, Apple Shortcuts and quick tools widgets. |
| Settings | Adjust hover and collapse delays, pinning, outside click behavior, idle artwork and appearance, per-display placement and size, fullscreen Space behavior, compact activity preferences and Clipboard privacy. Advanced adds a global shortcut, lower-frequency polling, animation speed, configuration import and export, and diagnostics. |

The first automatic probe of a supported running desktop player can prompt for Automation. Calendar, Reminders, camera, speech recognition, microphone and system notifications request access when their features call for it. The camera preview starts on demand and closes with its widget. Clipboard exclusions match the foreground app’s bundle identifier at capture time. The pasteboard does not expose a reliable original source for every item. Dynamic Notch skips recognized concealed pasteboard types. Weather uses [Open-Meteo](https://open-meteo.com/) for personal, non-commercial use.

### Now Playing and local audio

Previous versions polled only Music, Spotify and VLC using AppleScript. A browser tab had no way to submit a session, so the last paused desktop session could stay visible while video was playing. Granting Automation to a desktop app could not add browser discovery. Version 4.1 feeds authorized browser playback into the same session model. The most recently activated playing session takes precedence. Position updates alone never change which session wins. Closing the tab or app clears the source, and expired browser reports are removed.

| Media source | Capability | Verification |
| --- | --- | --- |
| Apple Music desktop | Metadata, artwork when exposed, play/pause, previous/next, seek with a duration, and playback options when exposed | AppleScript compiled against the installed Music dictionary. Discovery, pause, closure and artwork rendered with fixtures. Signed-in playback remains unverified. |
| Spotify desktop | Metadata, desktop-provided cover URL, play/pause, previous/next and seek with a duration | The existing desktop adapter is used by the automatic session selector. Switching passed with fixtures. Spotify desktop was unavailable for live testing. |
| VLC desktop | Current item name, play/pause, previous/next and seek with a duration | AppleScript compiled against the installed VLC dictionary. Live playback remains unverified. |
| Local audio | Artwork when found, playback, seek and editable upcoming queue | Tested with generated audio. Reordering preserved the active track and changed the next track that played. |
| Chrome on macOS | YouTube and YouTube Music via the bundled extension. The player shows title, creator and artwork when available, plus play/pause and seek where supported. | Live YouTube transport and live YouTube Music detection, metadata and artwork verified. |
| Microsoft Edge on macOS | Same Chromium extension. Run Set Up Edge to register its native host. | Live playback unverified. |
| Firefox on macOS | Bundled Firefox extension loaded temporarily. Repeat installation after restarting Firefox. | Live YouTube detection, artwork, pause, seek and resume verified. |
| Safari on macOS | Optional YouTube and YouTube Music Automation adapter. Requires the Safari JavaScript from Apple Events developer setting and Safari Automation. | The compiled script, packaged reader, diagnostic states and session arbitration are covered by the 5.0 checks. See the 5.0 review for live results and limitations. |
| Other browser sites, Podcasts, TV and IINA | Unsupported | No adapter in this build. |

#### Browser setup

1. Put the extracted **Dynamic Notch.app** in Applications and open **Settings → Now Playing**. Choose **Set Up Chrome**, **Set Up Edge**, or **Set Up Firefox**. Setup registers the local host for your macOS user and reveals the bundled extension folder. Run setup again if you move the app.
2. In Chrome or Edge, open the Extensions page, enable **Developer mode**, choose **Load unpacked**, and select the revealed **Chromium** folder. In Firefox, open `about:debugging`, choose **This Firefox → Load Temporary Add-on**, and open `manifest.json` from the revealed **Firefox** folder. Firefox removes the temporary add-on on restart. [Chrome native messaging](https://developer.chrome.com/docs/extensions/develop/concepts/native-messaging) · [Edge native messaging](https://learn.microsoft.com/en-us/microsoft-edge/extensions/developer-guide/native-messaging) · [Firefox native messaging](https://developer.mozilla.org/en-US/docs/Mozilla/Add-ons/WebExtensions/Native_messaging) · [Firefox temporary add-ons](https://extensionworkshop.com/documentation/develop/temporary-installation-in-firefox/)
3. Reload your YouTube tab and play something. Dynamic Notch switches automatically. To revoke sharing, remove the extension in the browser, or turn off **Accept the browser extension** in Dynamic Notch to stop accepting browser reports.

**Safari setup**

1. In **Safari → Settings → Advanced**, turn on **Show features for web developers**. In Safari’s Developer settings, enable **Allow JavaScript from Apple Events**. This setting also applies to other apps you’ve authorized to control Safari. [Apple Safari developer settings](https://developer.apple.com/documentation/safari-developer-tools/developer-settings)
2. Open **Dynamic Notch → Settings → Now Playing**. Turn on **Read YouTube playback in Safari**, then click **Check Safari Connection**. This button requests macOS Automation consent. If you previously declined, open **System Settings → Privacy & Security → Automation** and allow Dynamic Notch to control Safari.
3. Play a video on YouTube or a track on YouTube Music. Dynamic Notch shows the supported playing session automatically. The Safari section reports whether the tab is idle, unsupported, or blocked by a permission or script error. To revoke access, turn the Dynamic Notch setting off or revoke Automation in System Settings.

Open **Settings → Now Playing → Media Diagnostics** to copy the Safari status, Apple Event code, and tab counts. macOS also records status changes under `local.cove.notch` in the `SafariMedia` log category. These diagnostics omit tab URLs, titles, account details and session IDs.

#### Platform and privacy choices

Apple’s public `MPNowPlayingInfoCenter` publishes the calling app’s playback details. It provides no documented, general-purpose feed of other apps’ playback. BoringNotch and the cited Atoll repository are GPLv3 projects that use private MediaRemote integration. The BSD-3-Clause `mediaremote-adapter` demonstrates access through an entitled system executable. That runtime dependency and macOS access restrictions make it unsuitable for this build. Dynamic Notch uses its own code with public browser integration and the apps’ existing Automation interfaces. A Safari Web Extension would require a signed, distributed containing app and explicit site consent. The local build uses Safari’s opt-in developer setting instead. [Apple MediaPlayer](https://developer.apple.com/documentation/mediaplayer/) · [BoringNotch](https://github.com/TheBoredTeam/boring.notch/) · [Atoll](https://github.com/Atoll-Labs/Atoll) · [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) · [Adapter license](https://raw.githubusercontent.com/ungive/mediaremote-adapter/master/LICENSE) · [Safari Web Extensions](https://developer.apple.com/documentation/safariservices/safari-web-extensions)

The extension reads playback on YouTube and YouTube Music using Web Media Session, HTML media elements and site metadata. YouTube markup changes may require reader updates. The extension ignores private tabs and uses native messaging identified by its extension ID. The app accepts bounded messages through a user-owned Unix socket and does not store browser playback in Recent Tracks. Thumbnail requests go to YouTube image hosts without cookies or saved credentials. The compact waveform follows the reported playing state. [Web Media Session API](https://developer.mozilla.org/en-US/docs/Web/API/Media_Session_API) · [MediaSession](https://developer.mozilla.org/en-US/docs/Web/API/MediaSession) · [MediaMetadata](https://developer.mozilla.org/en-US/docs/Web/API/MediaMetadata)

Open **Now Playing → ⋯ → Local Audio Queue** to add files, drag a handle to reorder, or use the row’s **Move Up** and **Move Down** actions. Reordering changes the upcoming tracks while the current track continues. Your local queue resumes paused after relaunch. Music and Spotify keep their upcoming queues in their respective desktop apps.

#### 4.1 playback verification

Browser tests ran on an Apple silicon Mac using isolated Chrome and Firefox profiles. They used the packaged extensions and native launchers with the production session model and a controlled desktop baseline. The live YouTube video supplied its real title, channel and artwork in both browsers. A live YouTube Music track in Chrome also supplied its real title, artist, artwork and seek capability. All 26 Swift tests passed. They covered the settings gate, capability flags, artwork URL restrictions, session arbitration and stale command handling. The extracted ZIP passed signature and architecture checks, and its notch window appeared on Apple silicon.

| # | Scenario | Result |
| --- | --- | --- |
| 1 | Start Apple Music | **Unverified** with real Music playback. Desktop state discovery passed with a fixture. |
| 2 | Pause Apple Music | **Unverified** with real Music playback. Paused desktop retention passed with a fixture. |
| 3 | Play a YouTube video in Safari | **Unverified.** The Safari script compiled. Live testing requires the Safari developer setting and Automation consent. |
| 4 | Video replaces paused Music | **Pass** in Chrome with live YouTube and a paused Music fixture. Safari remains unverified. |
| 5 | Pause and resume the video | **Pass** on a live YouTube video in Chrome. Safari remains unverified. |
| 6 | Seek within the video | **Pass** on live YouTube in Chrome. The paused player landed at 0:15. Safari remains unverified. |
| 7 | Open another YouTube video | **Pass** in Chrome with two separate fixture videos and distinct session identities. Safari remains unverified. |
| 8 | Close the browser tab | **Pass** in Chrome for live YouTube and for competing fixture tabs. Safari remains unverified. |
| 9 | Repeat in Chrome | **Pass.** Live detection, artwork, play, pause, seek and tab closure. |
| 10 | Repeat in Firefox | **Pass** for live detection, artwork, pause, seek and resume. A second-video switch and tab closure were unverified in Firefox. |
| 11 | Play Spotify with automatic source selection | **Unverified** with the real desktop app. Source arbitration passed with desktop fixtures. |
| 12 | Restart Dynamic Notch during playback | **Pass** for restarting the macOS media process while Chrome fixture playback continued. |
| 13 | Session with missing artwork | **Pass** for a Chrome fixture. The session stayed active with nil artwork and working transport. |
| 14 | Multiple simultaneous sessions | **Pass.** The second playing tab took focus once, and closing it restored the first. Tests also checked that competing reports did not steal focus. |
| 15 | Denied Automation or browser permissions | **Pass** with browser permission disabled inside Dynamic Notch. Real macOS Automation denial remains unverified. |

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


- **Functional checks.** 23 tests passed, including layout persistence, migration, stacked widget sizing, reordering, removal and display geometry. The live AppKit controller checked resizing with layout changes and removal, camera-center anchoring, hover, dock traversal, Escape and Shelf drag retention.
- **Manual checks.** Account-backed playback and EventKit permissions, physical drag gestures in the editor, physical external displays, and fullscreen Spaces need end-to-end verification with the user's applications and hardware.

### 4.2 Focus timer

Focus and Break use a horizontal minute ruler on Home and in the Focus widget. Scroll with a trackpad or wheel, drag the scale, click near a tick, or use the arrow keys. Ticks snap to one minute, with five-minute labels. The small Home tile keeps only the glance and start control. The Focus widget keeps the larger ruler beside Agenda and Shelf. A numeric duration field is available from the timer control when a session is stopped.

Focus, short-break and long-break presets are saved separately. Sessions use a persisted deadline, so sleep and restart follow the **Continue timer after quitting** choice. The Focus settings also control automatic short or long breaks, a completion sound, notifications, compact countdown visibility and optional ruler haptics. An active timer appears in the compact notch beside playback. Completion briefly replaces that timer activity and then returns to playback.

- **Automated verification.** `swift test` passes 32 tests. The ruler tests check minute snapping and marker alignment at four widths. Timer tests cover exact deadlines, pause, resume, reset, cancel, saved presets, restart and delayed wake. The existing suite also checks Home layout, media selection, compact activity priority and other state.
- **AppKit interaction review.** The built SwiftUI panel was hosted in a native review window. It checked opening at the 25-minute default, ruler drag to 30, arrow-key adjustment to 31, click selection to 32, long-break centering, compact playback coexistence, completion and return to playback.
- **Manual verification.** Physical trackpad inertia and wheel feel, haptic output, notification authorization and sound on the user's Mac still need a hands-on check. Synthetic event tests and the AppKit interaction review do not establish how those inputs feel on each device.

### 4.2.3 app icon

The app icon uses the supplied Dynamic Notch wordmark in `Assets/Dynamic Notch Icon.png`. `Scripts/MakeIcon.swift` renders it edge to edge at the macOS iconset sizes without adding a separate black frame.

### 4.3 Settings

Open Settings from the Dynamic Notch menu bar item, the notch contextual menu, or Command–Comma while Dynamic Notch has keyboard focus. One resizable window keeps its size and position. Homepage and Appearance show live previews, and changes apply to the notch as you edit.

Advanced Settings can export and import preferences, display profiles, and widget layouts. System permissions and personal content are outside the export. Earlier Advanced Settings JSON files still import.

### 4.4 Design and motion

The expanded notch now fades from black at the camera to a neutral translucent surface. The window, corners, content and navigation capsule move together. Reduce Transparency, Increased Contrast and Classic Black use an opaque surface. The widget library has original squircle artwork, and Home and Now Playing share playback controls.

The Focus ruler handles wheel events routed to a key notch window without an assigned event window. Timer work sleeps when there are no deadlines, desktop playback polling slows when the notch is collapsed, and YouTube pages without a media session stop their extension heartbeat.

### 5.0 Home, materials and Safari

Home measures its widgets and anchors to the actual display notch. The Compact and Productivity presets use smaller stacked utilities, divided columns and a two-button dock. The surface uses an opaque camera edge, a lighter lower material, and a solid-black mode. On macOS 26 and later, the floating dock uses native Liquid Glass. [Apple Liquid Glass documentation](https://developer.apple.com/documentation/SwiftUI/Applying-Liquid-Glass-to-custom-views)

The previous Safari bridge reused the Chromium resource path and treated failed JavaScript evaluation like a tab without playback. The packaged 4.4.0 app contained the shared reader, so a missing file in that build was not established. Version 5.0 packages a dedicated Safari reader, checks selected Safari tabs first, and distinguishes consent, disabled JavaScript, unsupported pages, idle playback, and execution failures. Safari remains opt-in. A Safari Web Extension would use native messaging and the distribution signing appropriate to its containing app. [Apple Safari native messaging](https://developer.apple.com/documentation/safariservices/messaging-between-the-app-and-javascript-in-a-safari-web-extension) · [Apple Safari extension distribution](https://developer.apple.com/documentation/safariservices/distributing-your-safari-web-extension)


### 5.1 Timer and compact activities

Use the Timer on Home. Scroll, drag or use arrow keys to select a duration, then press **Start Timer**. A fresh setup starts at five minutes. Timer Settings contains saved durations, the optional focus and break presets, named timers, repeat behavior, and completion and restart preferences. Existing Focus tiles, presets and timer state migrate when you open the app.

On a display with a hardware notch, compact activities keep its height and expand horizontally. Both the media scrubber and timer ruler use small keyboard indicators when operated from the keyboard. Pointer seeking previews the selected time and sends the seek when you release. The Drop Box tray measures its instructional and thumbnail areas before the window expands.

### Source map

- `CoveApp.swift`, `NotchGeometry.swift`, `CoveState.swift`, `CoveViews.swift`, `NotchPreferences.swift` and `AdvancedPreferences.swift` coordinate the panel, routes, appearance and settings.
- `Assets/Dynamic Notch Icon.png` is the app icon artwork. `Scripts/MakeIcon.swift` renders the iconset packaged by `Scripts/build.sh`.
- `HomeLayout.swift`, `HomeView.swift` and `HomeEditor.swift` contain the saved layouts, widget compositions and live editor.
- `FocusSession.swift`, `TimerBoard.swift`, `FocusRuler.swift` and `FocusTimerView.swift` implement the shared timer state, preserved presets, minute ruler and Timer window and Home controls.
- `Dashboard.swift` contains widget definitions, icons, the library and its arrangement editor.
- `ClipboardPanel.swift` and `WorkspaceTools.swift` contain the clipboard UI and local data.
- `MediaStore.swift` arbitrates desktop and browser sessions. `BrowserExtension`, `BrowserMedia.swift` and `SafariMedia.swift` handle browser discovery and transport. `MediaView.swift` renders the unified player. `LocalPlaybackQueue.swift` handles local files.
- `ToolViews.swift`, `Utilities.swift`, `SystemTools.swift`, `CameraMirror.swift` and `Reminders.swift` contain widget views and platform integrations.
- `NotchPreviews.swift` and `Tests/CoveTests` contain SwiftUI previews and state and persistence tests.

The screen recording guided the panel proportions and layout. Supporting references include [Apple’s Live Activities guidance](https://developer.apple.com/design/human-interface-guidelines/live-activities), [Designing for macOS](https://developer.apple.com/design/human-interface-guidelines/designing-for-macos) and [Raphael Journey’s Mac notch comparison](https://raphaeljourney.com/blogs/best-notch-apps-macbook#notchnook).
