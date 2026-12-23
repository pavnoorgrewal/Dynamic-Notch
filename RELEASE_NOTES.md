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
