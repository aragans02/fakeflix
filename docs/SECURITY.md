# Fakeflix security

How Fakeflix protects the people who use it: what's worth protecting, who might try to get at it, where the lines of trust run, and where each control lives in the code. The file and type names point to where.

This began as the security page of [Serafin](https://github.com/timsullivan2019/serafin), which Fakeflix is a fork of. On 31 December 2026 the scope and the list of outside services below were checked against Fakeflix's code. The controls further down are Serafin's, and haven't all been checked again since the fork. Nobody independent has reviewed Fakeflix's security.

To report a vulnerability, use GitHub's private vulnerability reporting on this repository (Security › Report a vulnerability). Please don't put the details in a public issue, and don't report Fakeflix's problems to Serafin.

## Scope

Fakeflix is a client for a Jellyfin server the user runs or has an account on. It has no backend of its own, no analytics, ads or crash reporting, and sends its developer nothing about the user.

It does not talk only to the user's servers. Search, playlist imports and trailers also use the outside services below.

This page covers the iPhone, iPad and Mac apps. The [Samsung TV app](https://github.com/aragans02/fakeflix/tree/Tizen) shares no code with them, so only the list of outside services applies to it.

Out of scope: the security of the Jellyfin server itself, of the user's network, and of iOS, macOS and Tizen.

## Outside services

None of these gets the user's Jellyfin sign-in, server address or library. Like any website, each can see the internet address the request came from.

| Service | Apps | When | What it's sent |
| --- | --- | --- | --- |
| Apple's iTunes Search (`itunes.apple.com`) | iPhone, iPad, Mac | Every search in the Search and Music tabs, shortly after typing stops | What was typed, sometimes with its spelling corrected or an artist's name instead, and the device's region |
| Deezer (`api.deezer.com`) | iPhone, iPad, Mac | The same | What was typed, or an artist's name |
| Lidarr's catalogue (`api.lidarr.audio`) | iPhone, iPad, Mac | The same, and when an artist from outside the library is opened | What was typed, or the artist's public ID |
| Wikipedia, in the language typed | iPhone, iPad, Mac | A search in the Search tab that finds nothing in the library | What was typed |
| Spotify (`open.spotify.com`) and Apple Music (`music.apple.com`) | iPhone, iPad, Mac | Importing a playlist, or reading it again | The playlist's link |
| Picture hosts: TMDB (`image.tmdb.org`), the Cover Art Archive, and those Apple, Deezer and Lidarr point to | All; the TV app uses only TMDB | Showing titles, albums and artists that aren't in the library | Which picture is wanted |
| YouTube | Mac, Samsung TV | Playing a trailer. The Mac app also plays them on Home, which Settings › Home turns off | Which video is wanted. YouTube's own player runs on the Mac, and the TV opens its YouTube app |

Settings › Search › Search Outside Services (Settings › Privacy on the Mac) turns off the searches sent to Apple, Deezer, Lidarr's catalogue and Wikipedia. It's on to begin with, and while it's on they happen whether or not the server can fetch music. Every one of those requests goes through `OutsideSearch`, which refuses them while it's off. It doesn't affect playlist imports, trailers, or pictures of films, shows and music already requested.

Films and shows to request come from Seerr, through the user's own Jellyfin server.

## On the user's server

- **Display preferences.** Fakeflix keeps imported playlists, music requests and the last 28 days of songs played in the user's own display preferences in Jellyfin. The server's administrator can read them.
- **Jam.** Starting a Jam sends the host's Jellyfin sign-in to the Jam service at `/jam/` on the same server, which keeps it in memory until the Jam ends. Guests never get it, but anyone with the link can browse and control the music, and change music playlists, for as long as the Jam runs. See [the Jam service](https://github.com/aragans02/fakeflix/tree/main/jam-server).
- **The music request helper.** It holds API keys with full control of Jellyfin and Lidarr, so only the server's administrator should run it. It sends the names of missing songs to MusicBrainz and Lidarr. See [its page](https://github.com/aragans02/fakeflix/tree/main/music-requests).

## Assets

| Asset | Where it lives | Why it matters |
| --- | --- | --- |
| Access tokens, one per server and user | Keychain | A token is a signed-in session on the user's server, with everything their account can see and do. |
| The device ID | Keychain | Identifies this install to servers, so the user can see and revoke it in the Jellyfin dashboard. |
| Certificate pins for self-signed servers | Keychain | Decide which certificate Fakeflix accepts for a host that no public authority vouches for. |
| Passwords | Memory only, while signing in | The key to the user's account, and often reused elsewhere. |
| The server list: addresses, names, user IDs and names | Application Support, `servers.json` | Says where the user's server is and who signs in to it. |
| The saved Home: titles, artwork references and progress | Caches, one file per account | Shows what the user watches. |
| Artwork | Caches, Nuke's disk cache, up to 200 MB, shared by every account on the device | Shows what the user's library holds. |
| The library in Spotlight | The system's Spotlight index | Shows titles and posters outside the app. |
| What the user plays and skips, and when | Application Support, one file per account | Shows what they listen to and their habits. |
| Recent searches, the last ten for each account | `UserDefaults` | What the user typed, often titles; shows what they look for. |
| Preferences: current account IDs, quality caps, subtitle size, accent colour | `UserDefaults` | Low value; holds no secrets or titles. |

## Actors

- **The user**, who owns the device and the server, or has an account on someone else's server.
- **Someone else holding the device**, briefly or after it's lost or stolen.
- **Someone on the same network**, who can see and sometimes change unencrypted traffic: a shared Wi-Fi, a hotel, a coffee shop.
- **A malicious or compromised server**, or anything pretending to be the user's server, which can send any response it likes.
- **An outside service** from the list above, or anything pretending to be one.
- **Third-party code** in Fakeflix's dependencies.

## Trust boundaries

1. **The network**, between Fakeflix and every server or outside service. Nothing that crosses it is trusted.
2. **The server's responses.** Even the user's own server is treated as untrusted input: it may be compromised, misconfigured, or not the server the user meant.
3. **The device**, between Fakeflix's own storage and anyone who can unlock or take the device.
4. **The system**, where Fakeflix hands data to iOS: Spotlight, Siri and Shortcuts, the Lock Screen, AirPlay and Picture in Picture.

## Data flow

```mermaid
flowchart LR
    subgraph Device["The user's device"]
        UI["Fakeflix's screens"]
        Core["SerafinCore<br/>Accounts, LibraryRepository"]
        Player["SerafinPlayback<br/>AVPlayer"]
        KC[("Keychain<br/>tokens, device ID, pins")]
        Files[("Files<br/>servers.json, saved Home, artwork")]
        Sys["iOS<br/>Spotlight, Siri, Lock Screen"]
    end
    Server["Jellyfin server<br/>and the Jam service"]
    Outside["Outside services"]

    UI --> Core
    UI --> Player
    Core <--> KC
    Core <--> Files
    Core -- "API calls: token in the Authorization header" --> Server
    Core -- "Images: token in the Authorization header" --> Server
    Player -- "Streams: token in the URL, as AVPlayer can't send headers" --> Server
    Core -- "Searches, playlist links, pictures: no sign-in" --> Outside
    UI -- "Titles and posters, only while the app lock is off" --> Sys
```

Every arrow to the server is HTTPS, or plain HTTP to a private address the user has accepted after a warning. Every arrow to an outside service is HTTPS.

## Controls

The security requirements from `AGENTS.md`, and where each is met.

| Risk | Control | Where |
| --- | --- | --- |
| Password theft | On iPhone and iPad, password sign-in comes first, so iOS Password AutoFill can fill it from the user's own iCloud Keychain, with Quick Connect a button away. A password is sent once to the server's sign-in endpoint and kept nowhere: the sign-in model clears it as it's sent, and only the returned token is saved. | `SignInView`, `SignInModel`, `Accounts.signIn(to:username:password:)` |
| Token theft from the device | Tokens are Keychain items with `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` and `kSecAttrSynchronizable` false, so they never reach iCloud Keychain or backups. One item per server and user, keyed `token.<server>.<user>`. Never in `UserDefaults`, files or logs. | `KeychainSecretStore`, `SessionStore`; tested in `AppTests/KeychainSecretStoreTests` |
| Token leak in transit | HTTPS by default. Plain HTTP only to private addresses (10/8, 172.16/12, 192.168/16, `.local`, localhost, Tailscale's 100.64/10 and `.ts.net` names), after a warning that can't be swiped away, and refused for public hosts before any request is sent. A `.ts.net` name without a port tries HTTPS first. The ATS keys are `NSAllowsLocalNetworking` and plain-HTTP exceptions for `100.64.0.0/10` and `ts.net`, which iOS 17 and later need before they let plain HTTP reach Tailscale; every other address stays HTTPS-only. | `TransportPolicy`, `PrivateNetwork`, `ServerAddress`, `ConnectionSheets` (`interactiveDismissDisabled`), `App/Info.plist`; tested in `ServerAddressTests`, `ServerConnectorTests`, `AppTests/TransportSecurityTests` |
| Self-signed certificates | No global ATS exception. A certificate the system doesn't trust is refused unless the user has checked its SHA-256 fingerprint and pinned it; then only that public key is accepted for that host. Pins are Keychain items keyed by host, and go when no saved address of any server has the host any more. | `PinningDelegate`, `PinStore`, `CertificateFingerprint`; streams through `StreamLoader`; tested in `CertificatePinningTests` |
| Token sent to the wrong server | A server can have up to four addresses, such as one at home and one remote, and they share one sign-in because a server is known by the ID it reports, never by its address. An address is saved only once the same server answers there; Fakeflix moves between them only to one where the server answers as itself, so another Jellyfin server at a home address on someone else's network never gets the token. A plain-HTTP address gets the same warning as any other before it's saved, including the address a server gives for itself, which is offered, never added on its own. The check asks only for the public info, with no token or device ID. | `AddressResolver`, `Accounts.addAddress(_:toServer:)`, `Accounts.suggestedAddress(for:reportedBy:)`, `AddServerModel`; tested in `AddressSwitchingTests`, `AccountsTests` |
| Token in URLs | API calls and images carry the token in the `Authorization` header, in the `MediaBrowser … Token=` form that Jellyfin 12 still accepts with legacy authorization off. Stream URLs carry it as the `ApiKey` query parameter, since AVPlayer can't add headers to HLS segment requests, and they're never logged. Converted streams keep the server's own address, which uses `ApiKey` from 10.11 and `api_key` on 10.10. `docs/COMPATIBILITY.md` lists each request's form and the versions it was checked against. The stream loader, which rewrites the master and subtitle playlists to put subtitles in time, fetches them through the pinning delegate, and its copies point only at the hosts the server's own playlists name. | `DeviceIdentity.authorizationHeader`, `Artwork`, `PlaybackNegotiator`, `StreamLoader`, `SubtitlePlaylists` |
| Token leak in logs | Every URL, name and title is logged with `privacy: .private`, tokens are never logged, and nothing logs a whole request or response. Messages are either errors or debug notes, and iOS doesn't keep debug notes unless a developer is streaming logs. | `Logger(serafinCategory:)` |
| Stale sessions | Sign-out deletes the token, then asks the server to end the session, waiting at most 10 seconds; the device is signed out either way. Removing a server signs out every user on it. Each install has one device ID, made once and kept in the Keychain, and the client name `Fakeflix` with the app version. | `Accounts.signOut(_:)`, `Accounts.remove(serverID:)`, `DeviceIdentity`; tested in `AccountsTests`, `AppTests/SignOutKeychainTests` |
| Third-party exfiltration | No analytics, ad or crash-reporting code. Outside services get only what's listed under Outside services. Dependencies are pinned to exact versions in `Packages/SerafinKit/Package.resolved`, and none makes requests of its own; see Dependencies below. | `Package.swift`, `Package.resolved` |
| Device shared or lost | An optional Face ID or passcode lock covers the app, the player and the app switcher, with a grace period. While it's on, Spotlight holds nothing from the library and Siri waits for the lock. Settings › Clear Cache deletes artwork and saved Homes. | `AppLock`, `LockLayer`, `SpotlightIndexer`, `Accounts.clearCaches()` |
| Malicious server | Responses are untrusted input. Decoding is bounded: public info at 64 KB, images at 20 MB, a saved Home at 8 MB, an HLS playlist the player's stream loader rewrites at 4 MB, an answer from the Intro Skipper plugin's own endpoints at 64 KB, the address a server gives for itself at 512 characters, parsed as a typed address is. Overviews are reduced to plain text, never rendered as HTML. Item IDs from outside the app, such as from Spotlight or a shortcut, must look like IDs Jellyfin issues before they're sent anywhere. Servers found on the network are accepted only at `http` and `https` addresses. | `ServerConnector.maximumInfoSize`, `ImagePipeline.responseLimit`, `HomeSnapshotStore.maximumFileSize`, `StreamLoader.playlistLimit`, `IntroSkipper.responseLimit`, `PlainText`, `ItemID.isPlain`, `LocalDiscovery.accept` |

## Dependencies

Swift packages only, pinned to exact versions in `Packages/SerafinKit/Package.resolved`, with no analytics, ads or crash reporting among them. Each was read for network code and hard-coded hosts; none has a host of its own.

| Package | Licence | Network behaviour |
| --- | --- | --- |
| Jellyfin SDK for Swift | MPL-2.0 | Requests go only to the server address it's given. Its local discovery broadcasts on UDP port 7359 on the local network, and only while Add Server is open; on a device that needs Apple's multicast networking entitlement, in `App/Serafin.entitlements`, and the user's local network permission. Its websocket and code generator aren't used. |
| Get | MIT | The SDK's `URLSession` wrapper. Makes no requests of its own. |
| Nuke | MIT | Loads only the image URLs Fakeflix asks for, through the pinning delegate. Makes no requests of its own. |
| SwiftNIO Transport Services, SwiftNIO | Apache-2.0 | Networking primitives the SDK's discovery runs on. No requests of their own. |
| Swift Atomics, Swift Collections, Swift System | Apache-2.0 | No network code. |

The Mac app also plays video with mpv and FFmpeg through MPVKit (LGPL 3.0), which this review doesn't cover.

The Licences screen in Settings lists each package with its version and full licence, from `Licences.json`, which `scripts/licences.py` writes from `Package.resolved`. A test fails if the list and `Package.resolved` disagree.

## What Fakeflix keeps on the device

| What | Where | Protection | Removed by |
| --- | --- | --- | --- |
| Tokens, device ID, pins | Keychain | After first unlock, this device only, not synced or backed up | Sign-out and removing the server. iOS keeps Keychain items when an app is deleted, so they outlive a reinstall, though the server list that leads to a token doesn't |
| Server list, with each server's addresses | Application Support | Complete file protection: unreadable while the device is locked | Removing the address or the server |
| Saved Home | Caches | Complete file protection; never backed up | Sign-out, removing the server, Clear Cache, iOS when space runs low |
| Listening habits, up to 180 days | Application Support | Readable after the first unlock since restart | Settings, deleting the app |
| Artwork | Caches | iOS's default file protection; never backed up | Clear Cache, iOS when space runs low |
| Spotlight entries | Spotlight's index | Complete protection class | Turning on the lock, signing out, removing the server, another account signing in |
| Recent searches | `UserDefaults` | iOS's default file protection | Sign-out, removing the server, the Search tab's Clear button, deleting the app |
| Preferences | `UserDefaults` | iOS's default file protection | Removing the server (its quality caps), deleting the app |

## Known limits

- **Plain HTTP on a private network** sends the token, and a password if one is used, in the clear to anyone on that network. Fakeflix allows it only after a warning, because many home servers have no certificate. HTTPS, or a VPN such as Tailscale, avoids it.
- **A plain-HTTP address at home is used wherever the server seems to answer there.** Fakeflix checks the ID the server reports, which isn't a secret: anyone who can reach the server can read it. A network set up to answer at that address with that ID, such as a hostile Wi-Fi hotspot, would get the token. Before servers had several addresses, a server saved at a plain-HTTP address had its token sent there on every network, with no check at all. HTTPS on the home address, or Tailscale, avoids it.
- **Tailscale names count as private by name alone.** Fakeflix doesn't resolve a `.ts.net` name before allowing plain HTTP to it. Inside the user's tailnet, WireGuard encrypts the traffic. A name made public with Tailscale Funnel is reached across the internet instead, where plain HTTP would be readable, which is one reason Fakeflix tries HTTPS first on a `.ts.net` name.
- **Stream URLs carry the token.** A stream URL that leaked, for example from AirPlay to a shared receiver, would give its holder the session until the user signs out. That's a limit of AVPlayer, which can't send headers with HLS segment requests.
- **Artwork uses iOS's default file protection**, readable after the first unlock since restart, not the stricter class the server list and saved Home use.
- **Artwork is cached by its server's ID and its path on the server, and every account on the device shares the cache.** Jellyfin serves item images without a sign-in (`GetItemImage` has no `[Authorize]`), so an image's address shows the same picture to anyone who has it, and sharing the cache lets no account see anything it couldn't fetch itself. Keying by the server's ID rather than the address means a picture loaded at home is there away from home too. Cached artwork stays after sign-out until Clear Cache or iOS removes it.
- **Someone with the unlocked device** sees whatever the user can, unless the app lock is on.
- **A malicious server** can still show misleading titles and artwork, or refuse service. It can't run code in Fakeflix, open other apps through URLs, or make Fakeflix send the user's token to another host.
