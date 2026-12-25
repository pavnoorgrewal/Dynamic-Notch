# Dynamic Notch 5.5.0

- Widget details open in the notch. Back and Escape step out of contextual views. The dock keeps two destinations, Home and Drop Box.
- Native Liquid Glass now appears on the expanded shell, navigation and contextual controls on macOS 26 and later. Earlier systems use system materials, with solid surfaces for accessibility preferences.
- Sound Output integrates live device selection and inline volume with track context. The widget still opens the source player from Home artwork.
- Calendar event details and the event editor share Calendar’s geometry. Weather, Camera, Timer, Clipboard, Notes, System Monitor, Stay Awake, Reminders and Workspace all use the same panel.
- The frame spring keeps its top and center anchors across interrupted routes. The normal compact surface stays black and hardware-height.

# Dynamic Notch 5.4.0

- Removed the standalone **Agents**, **Shortcuts**, and **Tools** widgets (including `agent-status.py` and `ShortcutsView.swift`). Existing saved layouts migrate cleanly without resetting Home or removing keyboard shortcuts.
- Fixed the **Weather** double-conversion bug (`151°` vs `66°F`) by requesting and storing canonical Celsius internally and converting once via a shared `WeatherUnit` model (`Automatic`, `Fahrenheit`, `Celsius` in **Settings → Weather**).
- Redesigned the Home **Weather** tile and contextual detail panel after Apple Weather with filled condition SF Symbols, clear units, feels-like/H/L, optional current-location lookup, collapsible city search, hourly forecast with precipitation chance, humidity, wind, sunrise, and stale-response protection.
- Redesigned the **Camera** tile and live mirror preview with floating glass controls, aspect-ratio framing toggle, camera switcher, snapshot button, interruption/disconnect handling, and strict session teardown on close, dismiss, notch collapse, and app quit.
- Replaced legacy arrow popovers across Home widgets, Calendar event details, Sound Output, and Recent Tracks with a shared rounded glass contextual panel (`NotchContextGlassContainer`) supporting Liquid Glass on macOS 26+, `NSVisualEffectView` on older macOS, Reduce Transparency/Increased Contrast fallbacks, Escape, and outside-click dismissal.
- Raised the **Drop Box** heading into the upper band (clear of the camera housing and Settings gear) to expand the internal drop target by ~42 pt without changing outer Drop Box dimensions or dock position.
- Unified **Agenda** and **Month** into a single **Calendar** widget on Home and in Settings, with automatic migration for existing saved layouts and preferences.
- Removed week-number labels and the obsolete `Show week numbers` setting; simplified the selected-date header to `THU 24`.
- Fixed month navigation arrow shifting by using a consistent `DEC 26` / `JAN 27` month-year format inside a reserved width, and reserved a fixed slot for the contextual `Today` button.
- Centralized the notch animation system in `NotchMotion.TransitionKind` with tuned Dynamic Island-inspired springs for hover, artwork preview, expand, collapse, Home/Drop Box routing, and Calendar transitions while keeping input, Timer digits, and media updates immediate.
- Home is the single Now Playing surface. Click its metadata to open the active source. Control-click for Recent Tracks and supported playback options.
- Sound Output sits beside Next. Connected devices appear in rounded rows, with inline volume and mute on supported outputs.
- The compact artwork preview grows from the hover dimensions with its camera edge anchored. Long Home titles scroll when they overflow.
- Removed the lyrics and fullscreen views, audio importer, and local playback queue. The Drop Box still accepts audio files.

# Dynamic Notch 5.3.0

- The closed notch accepts its first click even before the next pointer update. Hover adds a small, separate black acknowledgment. Both opening modes keep the artwork metadata preview.
- Home and Drop Box are the two notch pages. Agenda and Calendar open from Home and return to the widget layout. Other controls are available in their Home tiles or in popovers anchored to those tiles.
- The upper-right gear opens the existing Settings window. The floating dock continues to show Home and Drop Box.
- The Agenda composer uses tighter internal spacing, scrollable fields, and a fixed action row. Its original outer geometry and dock position are preserved. A saved event appears only after the calendar provider reports success.
- Music and Spotify playback notifications wake the existing adapters. Providers without a reliable notification continue to use polling. Independent desktop probes publish as they finish, and artwork preparation runs off the main thread.
- The Timer reads continuous AppKit scroll offsets, updates the selected duration before saving preferences, and uses the tick under the marker when Start is pressed.

## Verification on macOS

All 56 automated tests passed. The UI fixture exercised first-click input, reopening during collapse, independent hover preferences, Settings window reuse, compact media gestures and metadata, an Agenda submission through the visible footer, and a contextual return to Home. On the 1512 × 982-point notched display, Agenda measured **468 × 274 points** in the review profile. The Timer started at the visible ten-minute selection while a scroll snap was pending.

| Controlled scenario | 5.2.0 | 5.3.0 |
| --- | ---: | ---: |
| Playback signal to accepted track state, median of four changes | 2,904 ms | 138 ms |
| Playback signal to first notch frame movement, median of four changes | 2,915 ms | 158 ms |
| Timer positions reflected in the displayed-duration model within the sampling window | 3 of 12 | 12 of 12 |

Successful Timer samples in 5.3.0 had a median delay of 2.4 ms from the AppKit scroll position to the duration model. The comparison used the same simulated playback adapters and scroll fixture in both builds. It measures application processing and frame initiation, with no claim about MacBook display refresh or physical trackpad latency.

The interaction recording uses rendered app windows and fixture media. Calendar submission used a test provider. Live EventKit writes, Safari playback, camera capture, and hardware trackpad feel still need verification with the corresponding macOS permissions. The two recordings named 11.36.46 AM and 11.39.31 AM were unavailable in the workspace. The visual comparison used the supplied screenshots and earlier reference frames.
