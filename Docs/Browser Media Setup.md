# Browser media

Dynamic Notch can use a Safari Web Extension or the Chrome, Edge, and Firefox native messaging bridge to display YouTube and YouTube Music. Both mechanisms use the existing Now Playing player. Browser access is optional.

## Safari

1. In a signed build configured for Safari, open **Dynamic Notch → Settings → Now Playing** and turn on **Read YouTube playback in Safari**.
2. Click **Open Safari Extension Settings**. Enable **Dynamic Notch Browser Media** in Safari.
3. Visit YouTube or YouTube Music. Use Safari’s permission controls to allow the extension to access the website. For a persistent connection, confirm access for that site in Safari’s extension settings.

Safari’s **Allow JavaScript from Apple Events** can stay off. An earlier Dynamic Notch preference for Safari Apple Events does not enable the replacement. To disconnect, switch off Safari media in Dynamic Notch or revoke site access in Safari. The app checks its own opt-in and browser authorization separately. [Apple’s Safari permission documentation](https://developer.apple.com/documentation/safariservices/managing-safari-web-extension-permissions)

## Chrome, Edge, and Firefox

Install the extension through a supported browser channel. Then use its setup button in **Settings → Now Playing** to register the native host, allow only the YouTube sites you want to connect, and reload the media tab. Existing authorized extensions use the same host name and extension identity. Reload the installed add-on to pick up the updated browser reader.

The build can link to verified store listings when their identifiers are provided. If a build lacks a listing, it can continue to work with an already installed, authorized add-on. This implementation does not publish add-ons or require browser developer mode as a user setup step. [Chrome Native Messaging](https://developer.chrome.com/docs/extensions/develop/concepts/native-messaging), [Firefox Native Messaging](https://developer.mozilla.org/en-US/docs/Mozilla/Add-ons/WebExtensions/Native_messaging), [Edge Add-ons publishing](https://learn.microsoft.com/en-us/microsoft-edge/extensions/publish/publish-extension)

## Scope and behavior

- The manifests and reader scope collection to the top frame of `youtube.com`, `www.youtube.com`, and `music.youtube.com` over HTTPS. Private browsing is excluded. Messages carry media fields and opaque track identifiers.
- The reader checks the current track before applying a command. Play and Pause are acknowledged from the page, and seek validates the requested range. Previous and Next are shown only when a corresponding player control is available. The originating tab is opened through the authorized extension.
- Browser media is excluded from Recent Tracks. App diagnostics contain only status. Thumbnails use small inline image data attached to the verified track, so many videos show a neutral placeholder. The native browser integration makes no external artwork requests.
- Safari uses an App Group mailbox with an active four-second lease, profile-specific reports, and expiring commands. A clean exit removes the mailbox data. If the app terminates unexpectedly, stale files become unusable when the lease expires and are removed on the next exchange or bridge start. Chrome, Edge, and Firefox use the existing local user-restricted socket. An existing older installed add-on can connect while the user arranges its update, but the rejection acknowledgements and metadata fixes apply only after the updated add-on is installed or reloaded.

## Distribution build

`Scripts/build.sh --universal` packages the Safari extension and both supported Mac architectures. An ad hoc-signed build displays Safari as unavailable. A usable Safari build requires the project owner’s Developer ID Application certificate, configured notarization credentials, and App Group entitlements on the app and extension. You can distribute the resulting notarized app directly. [Apple’s Safari distribution documentation](https://developer.apple.com/documentation/safariservices/distributing-your-safari-web-extension), [App Group provisioning](https://developer.apple.com/documentation/xcode/accessing-app-group-containers)

The existing signing settings are `DYNAMIC_NOTCH_SIGN_IDENTITY` and `DYNAMIC_NOTCH_NOTARY_PROFILE`. Set `DYNAMIC_NOTCH_SAFARI_GROUP` to the group you use for Safari. For a provisioned `group.` identifier, also provide `DYNAMIC_NOTCH_APP_PROVISIONING_PROFILE` and `DYNAMIC_NOTCH_SAFARI_PROVISIONING_PROFILE`, with authorization for the same group on both targets. On macOS, a compatible developer-team-prefixed group can use the matching signing team without provisioning profiles.

For verified store listings, provide `DYNAMIC_NOTCH_CHROME_STORE_ID`, `DYNAMIC_NOTCH_EDGE_STORE_ID`, or `DYNAMIC_NOTCH_FIREFOX_LISTING` as applicable. Firefox retains the Gecko identifier `browser-media@dynamicnotch.local`. Chrome and Edge accept the current legacy extension identity and the separately configured store identity for that browser. The existing app bundle identifier is `local.cove.notch`.

## Verification

Run `swift test`, `node --test Tests/BrowserExtension/MediaBridgeTests.mjs`, then `Scripts/build.sh --universal`. Inspect the resulting app and archive for the signed `Safari Media.appex`, matching app and extension versions, declared deployment target, and supported architectures.

A signed Safari acceptance test should use both YouTube sites with the Apple Events JavaScript setting off. Verify denied and revoked site access, multiple tabs and profiles, disabled private browsing, play and pause, seek, exact-tab activation, app and browser restarts, and the return from sleep. Repeat across macOS 14 and the current release. Verify Chrome, Edge, and Firefox using their installed and authorized add-ons. Apple Music and Spotify retain their independent desktop adapters.
