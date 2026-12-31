![Fakeflix: your Jellyfin library on iPhone, iPad, Mac and Samsung TV](docs/images/banner.png)

# Fakeflix

Fakeflix plays the films, shows, music and audiobooks on your own [Jellyfin](https://jellyfin.org) server. There are three apps, each on its own branch.

| App | Branch | Runs on | Plays |
| --- | --- | --- | --- |
| **iPhone and iPad** | [`iPhone`](https://github.com/aragans02/fakeflix/tree/iPhone) (this one) | iOS and iPadOS 26.1 or later | Films, shows, music, audiobooks |
| **Mac** | [`MacOS`](https://github.com/aragans02/fakeflix/tree/MacOS) | macOS 26.1 or later, Apple silicon | The same, plus live TV |
| **Samsung TV** | [`Tizen`](https://github.com/aragans02/fakeflix/tree/Tizen) | Tizen; used on Tizen 9 | Films and shows |

It's a personal project, so there's no App Store version and there are no ready-made downloads. You build the app you want from its branch, and you need a Jellyfin server to use it.

## What it does

### iPhone and iPad

- **Films and shows:** downloads for offline viewing, skipping of intros, and requests for missing titles through Seerr (needs the Jellyfin Enhanced plugin on your server).
- **Music:** mixes made from your own library, lyrics, an equaliser, crossfade, and playlists brought over from Spotify and Apple Music.
- **Jam:** guests scan a QR code and choose the music from their browser while it plays on your iPhone. It needs the small [Jam service](jam-server/README.md) beside your Jellyfin server.
- **Audiobooks:** chapters, bookmarks, a sleep timer, playback speeds and a listening history for each book.
- **Search** that copes with typos, and **Siri and Shortcuts** actions across the app.
- **Home and away:** give your server more than one address and Fakeflix uses the one that answers. It respects Low Data Mode.

### Mac

- Video plays with mpv, so files such as MKVs with image subtitles play as they are.
- Live TV with a 12-hour guide and recordings, and SyncPlay for watching together.
- A menu bar, keyboard shortcuts and pages laid out for a wide window.

The newest iPhone work, such as book bookmarks and the wider Siri actions, isn't in the Mac app yet.

### Samsung TV

- Made for the remote, in plain HTML, CSS and JavaScript.
- A profile picker, with Quick Connect so nobody has to type a password on the TV.
- Automatic skipping of intros and credits, preview pictures while seeking, and a next episode countdown.

## Build the iPhone app

You need a Mac with Xcode 26 or later and [Homebrew](https://brew.sh). Once per Mac:

```sh
git clone -b iPhone https://github.com/aragans02/fakeflix.git
cd fakeflix
brew install xcodegen
scripts/generate.sh
open Fakeflix.xcodeproj
```

In Xcode, choose your Apple ID team under Signing & Capabilities for the Fakeflix target, pick your iPhone and press Run. After that, `scripts/iphone.sh` builds and installs it from Terminal. With a free Apple ID the app stops opening after 7 days, and running the script again renews it.

For the other apps, follow the [Mac](https://github.com/aragans02/fakeflix/tree/MacOS#fakeflix-for-mac) or [Samsung TV](https://github.com/aragans02/fakeflix/tree/Tizen#setting-up) instructions.

<details>
<summary>Other scripts</summary>

| Command | What it does |
| --- | --- |
| `scripts/iphone.sh <branch>` | Moves this folder to a branch, then builds and installs it. |
| `scripts/update.sh [branch]` | Only moves the folder. Saves a backup branch first, and stops if a file holds edits that aren't on GitHub. |
| `scripts/build-ipa.sh` | Builds an unsigned `Fakeflix.ipa` for Sideloadly or AltStore. |
| `scripts/autobuild.sh` | Starts the watcher that compiles the app whenever `.build-request` is touched. Also `status`, `stop` and `once`. |

[AGENTS.md](AGENTS.md) covers the architecture, conventions and tests.

</details>

## Credits and licence

The iPhone and Mac apps are a fork of **[Serafin](https://github.com/timsullivan2019/serafin)** by Timothy Sullivan, and wouldn't exist without it. Their code is under the [MIT licence](LICENSE). The Serafin name and icon belong to its owner and aren't used here; see [TRADEMARK.md](TRADEMARK.md). The Mac app also uses mpv and FFmpeg through MPVKit (LGPL 3.0).

Fakeflix is an independent project. It isn't affiliated with or endorsed by Jellyfin, Serafin or Netflix.
